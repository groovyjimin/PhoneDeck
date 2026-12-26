using System.Buffers.Binary;
using System.Net;
using System.Security.Cryptography;
using System.Security.Cryptography.Pkcs;
using System.Text;
using System.Text.RegularExpressions;

namespace PhoneDeck;

public sealed record UpdateStatus(string Current, string? Newest, string State, int Percent, string? Problem);

/// <summary>
/// Looks for a newer release and, when asked, downloads its installer. The installer is started only if it was
/// signed with PhoneDeck's certificate for exactly that version, so a file that someone else put there is never run.
/// </summary>
/// <param name="source">The project's page, such as https://github.com/name/project.</param>
/// <param name="install">Runs the installer and returns when it has ended. It replaces this app, so it seldom returns.</param>
public sealed partial class Updates(Uri source, string current, string folder, Action<string> install)
{
    private const long Limit = 300 << 20;
    private readonly HttpClient _web = new() { Timeout = TimeSpan.FromMinutes(30) };
    private readonly Lock _lock = new();
    private string? _newest, _problem;
    private string _state = "unknown";
    private int _percent;
    private long _lastCheck = long.MinValue;
    private Timer? _timer;

    public event Action? Changed;
    public UpdateStatus Status { get { lock (_lock) return new(current, _newest, _state, _percent, _problem); } }
    private bool Busy => _state is "checking" or "downloading" or "installing";

    [GeneratedRegex(@"/releases/tag/v(\d{1,6}\.\d{1,6}\.\d{1,6})$", RegexOptions.ECMAScript)] private static partial Regex ReleasePage();

    /// <summary>GitHub answers ".../releases/latest" by leading to ".../releases/tag/v1.4.0".</summary>
    public static string? VersionOf(Uri page) => ReleasePage().Match(page.AbsolutePath) is { Success: true } m ? m.Groups[1].Value : null;

    /// <summary>Checks now and once a day for as long as <paramref name="wanted"/> says so.</summary>
    public void Start(Func<bool> wanted)
    {
        try { if (Directory.Exists(folder)) Directory.Delete(folder, true); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        // Asked every hour, because a sleeping PC does not count the hours of a longer timer.
        _timer = new(_ => { if (wanted() && (_lastCheck == long.MinValue || Environment.TickCount64 - _lastCheck > 23.5 * 3600_000)) _ = Check(false); },
            null, TimeSpan.Zero, TimeSpan.FromHours(1));
    }

    private void Set(string state, string? problem = null, int percent = 0)
    {
        lock (_lock) { _state = state; _problem = problem; _percent = percent; }
        Changed?.Invoke();
    }

    /// <summary>A check nobody asked for says nothing when it fails, for example without internet.</summary>
    public async Task Check(bool asked)
    {
        string before;
        lock (_lock) { if (Busy) return; before = _state; _state = "checking"; _problem = null; }
        Changed?.Invoke();
        try
        {
            using var limit = new CancellationTokenSource(TimeSpan.FromSeconds(20));
            using var ask = new HttpRequestMessage(HttpMethod.Head, source + "/releases/latest");
            using var answer = await _web.SendAsync(ask, limit.Token);
            if (!answer.IsSuccessStatusCode || VersionOf(answer.RequestMessage!.RequestUri!) is not { } found) throw new DeckException("새 버전 정보를 읽지 못했어요");
            var newer = Version.Parse(found) > Version.Parse(current);
            lock (_lock) { _lastCheck = Environment.TickCount64; _newest = newer ? found : null; }
            Set(newer ? "available" : "latest");
        }
        catch (DeckException e) { Set(before, asked ? e.Message : null); }
        catch (Exception e) when (e is HttpRequestException or OperationCanceledException)
        {
            Set(before, asked ? "GitHub에 연결하지 못했어요. 인터넷을 확인하고 다시 해 주세요" : null);
        }
    }

    public async Task Install()
    {
        string version;
        lock (_lock) { if (_state != "available" || _newest is null) return; version = _newest; _state = "downloading"; _problem = null; _percent = 0; }
        Changed?.Invoke();
        try
        {
            var name = $"PhoneDeck-{version}-windows.exe";
            var from = $"{source}/releases/download/v{version}/{name}";
            Directory.CreateDirectory(folder);
            var path = Path.Combine(folder, name);
            using (var signed = await _web.GetAsync(from + ".sig", HttpCompletionOption.ResponseHeadersRead))
            using (var file = await _web.GetAsync(from, HttpCompletionOption.ResponseHeadersRead))
            {
                if (!signed.IsSuccessStatusCode || !file.IsSuccessStatusCode) throw new DeckException("새 버전 파일을 찾지 못했어요. 나중에 다시 해 주세요");
                var signature = new MemoryStream();
                await Copy(signed, signature, 64 * 1024, null);
                await using (var to = File.Create(path)) await Copy(file, to, Limit, p => Set("downloading", null, p));
                // Kept open from here on, so that nothing can change the file between the check and its start.
                using var held = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read);
                if (!IsGenuine(signature.ToArray(), await SHA256.HashDataAsync(held), version)) throw new DeckException("PhoneDeck이 만든 파일이 아니라서 설치하지 않았어요");
                Set("installing");
                await Task.Run(() => install(path));
            }
            // The installer closes this app. Getting here means that it did not.
            throw new DeckException("설치를 마치지 못했어요. 다시 해 주세요");
        }
        catch (DeckException e) { Set("available", e.Message); }
        catch (Exception e) when (e is HttpRequestException or OperationCanceledException or IOException or UnauthorizedAccessException)
        {
            Console.Error.WriteLine(e);
            Set("available", "내려받지 못했어요. 인터넷을 확인하고 다시 해 주세요");
        }
    }

    private static async Task Copy(HttpResponseMessage from, Stream to, long limit, Action<int>? percent)
    {
        var all = from.Content.Headers.ContentLength ?? 0;
        await using var stream = await from.Content.ReadAsStreamAsync();
        var part = new byte[128 * 1024];
        long done = 0;
        var told = 0;
        while (true)
        {
            using var stalled = new CancellationTokenSource(TimeSpan.FromSeconds(60));
            var n = await stream.ReadAsync(part, stalled.Token);
            if (n == 0) break;
            if ((done += n) > limit) throw new IOException("too large");
            await to.WriteAsync(part.AsMemory(0, n));
            if (all > 0 && (int)(done * 100 / all) is var p && p != told) percent?.Invoke(told = p);
        }
        if (all > 0 && done != all) throw new IOException("incomplete");
    }

    /// <summary>SHA-256 of the certificate "PhoneDeck Local Signing", which also signs the Mac app.</summary>
    private const string Certificate = "DBBE14DB96801BAAB5FC67C9F4C8A0553E3C44EFAEF72A93F01AA0DB593BD886";

    /// <summary>
    /// Reads a signature that Apple's codesign made for a single file (scripts/build-windows.sh). A "code directory"
    /// holds the name, which includes the version, and the file's hash; a standard CMS signature covers the directory.
    /// </summary>
    public static bool IsGenuine(byte[] signature, byte[] sha256, string version)
    {
        try
        {
            uint At(ReadOnlySpan<byte> b, int i) => BinaryPrimitives.ReadUInt32BigEndian(b[i..]);
            ReadOnlySpan<byte> Blob(int i, uint magic, ReadOnlySpan<byte> all) =>
                At(all, i) == magic ? all.Slice(i, checked((int)At(all, i + 4))) : throw new CryptographicException();
            var all = Blob(0, 0xFADE0CC0, signature);
            ReadOnlySpan<byte> directory = default, cms = default;
            var count = At(all, 8);
            if (count > 16) return false;
            for (var i = 0; i < count; i++)
            {
                var at = checked((int)At(all, 16 + 8 * i));
                switch (At(all, 12 + 8 * i))
                {
                    case 0: directory = Blob(at, 0xFADE0C02, all); break;
                    case 0x10000: cms = Blob(at, 0xFADE0B01, all)[8..]; break;
                }
            }
            if (directory.IsEmpty || cms.IsEmpty) return false;

            var signed = new SignedCms(new ContentInfo(directory.ToArray()), detached: true);
            signed.Decode(cms);
            if (signed.SignerInfos.Count != 1 || signed.SignerInfos[0].Certificate is not { } by
                || by.GetCertHashString(HashAlgorithmName.SHA256) != Certificate) return false;
            signed.CheckSignature(verifySignatureOnly: true); // throws when it does not match

            // One SHA-256 hash (kind 2, 32 bytes) over the whole file (page size 0).
            if (At(directory, 28) != 1 || directory[36] != 32 || directory[37] != 2 || directory[39] != 0) return false;
            var name = directory[checked((int)At(directory, 20))..];
            name = name[..name.IndexOf((byte)0)];
            return Encoding.ASCII.GetString(name) == "local.phonedeck.windows." + version
                && CryptographicOperations.FixedTimeEquals(directory.Slice(checked((int)At(directory, 16)), 32), sha256);
        }
        catch (Exception e) when (e is CryptographicException or ArgumentException or OverflowException or IndexOutOfRangeException) { return false; }
    }
}
