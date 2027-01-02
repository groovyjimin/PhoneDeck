using System.Collections.Concurrent;
using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using QRCoder;

namespace PhoneDeck;

public sealed record AppEntry(string Name, string Path);
public sealed record PickedApp(string Name, string Path, string? Icon);

/// <summary>A failure whose message is shown to the user.</summary>
public sealed class DeckException(string message) : Exception(message);

/// <summary>What only Windows can do. Positions are fractions of the main screen.</summary>
/// <summary>Something that is playing or paused. CanPause: whether the app lets it be switched to the other. Source is how Windows names the app.</summary>
public sealed record Playing(string Source, string App, string Title, bool CanPause, bool Paused = false);

public interface IPlatform
{
    void Launch(string path);
    void OpenUrl(string url);
    void Hotkey(DeckAction keys);
    void Media(string key);
    /// <summary>0 to 1. Setting it above zero also unmutes.</summary>
    double GetVolume();
    void SetVolume(double level);
    /// <summary>0 to 1.</summary>
    double GetBrightness();
    void SetBrightness(double level);
    /// <summary>Everything that is playing now, and what is paused.</summary>
    IReadOnlyList<Playing> ListPlaying();
    void SetPlaying(Playing what, bool on);
    void Click(double x, double y, bool right, int count);
    void Scroll(double x, double y, double dx, double dy);
    void Type(int delete, string text);
    bool IsFieldAt(double x, double y);
    bool FocusIsField();
    IReadOnlyList<AppEntry> ListApps();
    /// <summary>Shows a file dialog; null when cancelled.</summary>
    string? BrowseApp();
    PickedApp Describe(string path);
    void StartCapture(Action<byte[]> frame, Action<string> error);
    void StopCapture();
}

/// <summary>Connects phones, the settings window, the saved settings and Windows.</summary>
public sealed class Host
{
    private readonly IPlatform _platform;
    private readonly SettingsFile _file;
    private readonly Settings _settings;
    private readonly string _wallpaperPath;
    private readonly Server _phones, _admin;
    private readonly Updates? _updates;
    private readonly string _adminToken = Auth.RandomHex(32);
    private readonly Lock _lock = new();
    private readonly BlockingCollection<Action> _input = [], _fields = [], _light = [];
    private readonly ConcurrentDictionary<string, Playing> _playing = new();
    /// <summary>What the phone paused; only that stays in the list while it is paused.</summary>
    private readonly ConcurrentDictionary<(string, string), bool> _stopped = new();
    private double _wantedLight;
    private int _lightJobs;
    private string? _code;
    private long _codeUntil;
    private string? _wallpaper, _portError, _notice;
    private int _phoneCount, _watching;
    private bool _capturing;

    public event Action<int>? PhonesChanged;
    public string SettingsUrl => $"http://127.0.0.1:{_admin.Port}/#a={_adminToken}";

    /// <param name="web">Folder with index.html, settings.html, icons.json, touch-icon.png and LICENSE-ICONS.md.</param>
    public Host(IPlatform platform, string directory, string web, int? port = null, Updates? updates = null)
    {
        _platform = platform;
        _updates = updates;
        byte[] Read(string name) => File.ReadAllBytes(Path.Combine(web, name));
        var icons = Read("icons.json");
        _file = new SettingsFile(directory);
        (_settings, var backup) = _file.Load(new IconNames(icons).Body);
        if (backup is not null) _notice = $"설정 파일을 읽을 수 없어 새로 만들었어요. 이전 파일은 {backup}에 남겨 뒀어요.";
        if (port is { } p) _settings.Port = p;
        _wallpaperPath = Path.Combine(directory, "wallpaper.jpg");
        if (File.Exists(_wallpaperPath)) _wallpaper = DataUrl(File.ReadAllBytes(_wallpaperPath));

        // The page is shared with the Mac app; only the word for the computer differs.
        var page = Encoding.UTF8.GetString(Read("index.html")).Replace("맥이", "PC가").Replace("맥", "PC");
        var version = Convert.ToHexStringLower(SHA256.HashData(Encoding.UTF8.GetBytes(page)))[..12];
        page = page.Replace("__VERSION__", version);
        var touch = new WebFile("image/png", Read("touch-icon.png"));
        _phones = new Server(IPAddress.Any, _settings.Token, new Dictionary<string, WebFile>
        {
            ["/"] = new("text/html; charset=utf-8", Encoding.UTF8.GetBytes(page)), ["/icon.png"] = touch,
        }, 64 * 1024, version);
        _admin = new Server(IPAddress.Loopback, _adminToken, new Dictionary<string, WebFile>
        {
            ["/"] = new("text/html; charset=utf-8", Read("settings.html")), ["/icon.png"] = touch,
            ["/icons.json"] = new("application/json", icons), ["/license"] = new("text/plain; charset=utf-8", Read("LICENSE-ICONS.md")),
        }, 32 * 1024 * 1024);

        Work(_input, "input");
        Work(_fields, "fields");
        Work(_light, "brightness");
        _phones.Message += FromPhone;
        _phones.CodeChanged += (code, until) => { lock (_lock) { _code = code; _codeUntil = until.ToUnixTimeMilliseconds(); } PublishStatus(); };
        _phones.ClientsChanged += (phones, watching) =>
        {
            lock (_lock)
            {
                _phoneCount = phones;
                _watching = watching;
                if (watching > 0 && !_capturing)
                {
                    _capturing = true;
                    _platform.StartCapture(_phones.SendFrame, e =>
                    {
                        lock (_lock) _capturing = false;
                        _phones.TellWatchers(new { t = "screenError", message = e });
                    });
                }
                else if (watching == 0 && _capturing) { _capturing = false; _platform.StopCapture(); }
            }
            PhonesChanged?.Invoke(phones);
            PublishStatus();
        };
        _admin.Message += FromSettings;
        _admin.Joined += c => { lock (_lock) if (_notice is { } n) { _admin.Reply(c, new { t = "notice", message = n }); _notice = null; } };
        PublishLayout();
        PublishWallpaper();
        _admin.Start(0);
        StartPhones();
        lock (_lock) _admin.Publish("deck", Json.Write(new { t = "deck", deck = _settings.Deck }));
        System.Net.NetworkInformation.NetworkChange.NetworkAddressChanged += (_, _) => PublishStatus();
        if (updates is null) return;
        updates.Changed += PublishUpdate;
        PublishUpdate();
        updates.Start(() => { lock (_lock) return _settings.CheckUpdates; });
    }

    private void PublishUpdate()
    {
        var s = _updates!.Status;
        bool auto;
        lock (_lock) auto = _settings.CheckUpdates;
        _admin.Publish("update", Json.Write(new { t = "update", current = s.Current, newest = s.Newest, state = s.State, percent = s.Percent, problem = s.Problem, auto }));
    }

    public void Close() { _platform.StopCapture(); _phones.StopAll(); _admin.StopAll(); }

    private static void Work(BlockingCollection<Action> queue, string name) => new Thread(() =>
    {
        foreach (var job in queue.GetConsumingEnumerable())
            try { job(); } catch (Exception e) { Console.Error.WriteLine($"{name}: {e.Message}"); }
    }) { IsBackground = true, Name = name }.Start();

    private static string DataUrl(byte[] jpeg) => "data:image/jpeg;base64," + Convert.ToBase64String(jpeg);

    private void StartPhones()
    {
        try { _phones.Start(_settings.Port); _portError = null; }
        catch (SocketException e)
        {
            _portError = e.SocketErrorCode is SocketError.AddressAlreadyInUse or SocketError.AccessDenied
                ? $"포트 {_settings.Port}을 다른 앱이 쓰고 있어요." : e.Message;
        }
        PublishStatus();
    }

    // Phones

    private void FromPhone(Server.Client c, JsonElement m)
    {
        double X() => Math.Clamp(m.Num("x") ?? 0, 0, 1);
        double Y() => Math.Clamp(m.Num("y") ?? 0, 0, 1);
        double Delta(string n) => Math.Clamp(m.Num(n) ?? 0, -1, 1);
        // One queue keeps clicks, scrolls and typing in the order they were made.
        void Input(Action job) => _input.Add(() =>
        {
            try { job(); }
            catch (DeckException e) { _phones.Reply(c, new { t = "error", message = e.Message }); }
        });
        switch (m.Str("t"))
        {
            case "press" when m.Str("id") is { } id:
                DeckAction? action;
                lock (_lock) action = _settings.Deck.Find(id)?.Action;
                Run(action, error => _phones.Reply(c, error is null ? new { t = "result", id, ok = true }
                    : new { t = "result", id, ok = false, message = error }));
                break;
            case "volume":
                _input.Add(() =>
                {
                    try
                    {
                        if (m.Num("set") is { } level) _platform.SetVolume(Math.Clamp(level, 0, 1));
                        else _phones.Reply(c, new { t = "volume", level = _platform.GetVolume() });
                    }
                    catch (DeckException e) { _phones.Reply(c, new { t = "volume", message = e.Message }); }
                });
                break;
            case "brightness" when m.Num("set") is { } light:
                // Monitors answer slowly, so only the newest of the waiting levels is sent to them.
                Volatile.Write(ref _wantedLight, Math.Clamp(light, 0, 1));
                Interlocked.Increment(ref _lightJobs);
                _light.Add(() => { if (Interlocked.Decrement(ref _lightJobs) == 0) _platform.SetBrightness(Volatile.Read(ref _wantedLight)); });
                break;
            case "brightness":
                _light.Add(() =>
                {
                    try { _phones.Reply(c, new { t = "brightness", level = _platform.GetBrightness() }); }
                    catch (DeckException e) { _phones.Reply(c, new { t = "brightness", message = e.Message }); }
                });
                break;
            case "playing":
                _ = Task.Run(() =>
                {
                    try
                    {
                        // Phones can only name things from the last lists, never an app of their own choosing.
                        if (_playing.Count > 200) _playing.Clear();
                        var items = _platform.ListPlaying().Where(p => !p.Paused || _stopped.ContainsKey((p.Source, p.Title))).Select(p =>
                        {
                            var key = Guid.NewGuid().ToString();
                            _playing[key] = p;
                            return new { id = key, app = p.App, title = p.Title.Length > 200 ? p.Title[..200] : p.Title, state = !p.CanPause ? "no" : p.Paused ? "paused" : "ok" };
                        }).ToArray();
                        _phones.Reply(c, new { t = "playing", items });
                    }
                    catch (DeckException e) { _phones.Reply(c, new { t = "error", message = e.Message }); }
                });
                break;
            case "pause" or "resume" when m.Str("id") is { } chosen:
                var on = m.Str("t") == "resume";
                _ = Task.Run(() =>
                {
                    try
                    {
                        if (!_playing.TryGetValue(chosen, out var what)) throw new DeckException("목록이 바뀌었어요. 다시 열어 주세요");
                        _platform.SetPlaying(what, on);
                        if (on) _stopped.TryRemove((what.Source, what.Title), out _); else _stopped[(what.Source, what.Title)] = true;
                        _phones.Reply(c, new { t = "paused", id = chosen, ok = true, on });
                    }
                    catch (DeckException e) { _phones.Reply(c, new { t = "paused", id = chosen, ok = false, message = e.Message }); }
                });
                break;
            case "click":
                double cx = X(), cy = Y();
                Input(() => _platform.Click(cx, cy, m.Flag("right"), (int)Math.Clamp(m.Num("count") ?? 1, 1, 3)));
                _ = Task.Delay(350).ContinueWith(_ => _fields.Add(() => _phones.Reply(c, new { t = "field", on = _platform.FocusIsField() })), TaskScheduler.Default);
                break;
            case "scroll": Input(() => _platform.Scroll(X(), Y(), Delta("dx"), Delta("dy"))); break;
            case "probe" when m.Num("n") is { } n:
                _fields.Add(() => _phones.Reply(c, new { t = "probe", n, text = _platform.IsFieldAt(X(), Y()) }));
                break;
            case "type":
                var text = m.Str("text") ?? "";
                if (text.Length > 4000) text = text[..4000];
                // Control characters would act as keys the phone never offered.
                text = string.Concat(text.Where(ch => ch is '\n' or '\t' || !char.IsControl(ch)));
                var delete = (int)Math.Clamp(m.Num("del") ?? 0, 0, 500);
                Input(() => _platform.Type(delete, text));
                break;
        }
    }

    private void Run(DeckAction? a, Action<string?> done)
    {
        void Go()
        {
            try
            {
                switch (a?.Kind)
                {
                    case null: throw new DeckException("PC에서 삭제된 버튼이에요");
                    case "app": _platform.Launch(a.Value); break;
                    case "url": _platform.OpenUrl(WebAddress.Normalize(a.Value) ?? throw new DeckException("주소를 열 수 없어요")); break;
                    case "hotkey": _platform.Hotkey(a); break;
                    case "media": _platform.Media(a.Value); break;
                    default: throw new DeckException("아직 동작을 정하지 않은 버튼이에요");
                }
                done(null);
            }
            catch (DeckException e) { done(e.Message); }
            catch (Exception e) { Console.Error.WriteLine(e); done("실행하지 못했어요"); }
        }
        // Starting a program can take a while and must not hold up clicks.
        if (a?.Kind is "app" or "url") _ = Task.Run(Go);
        else if (a is { Kind: "media", Value: "brightnessUp" or "brightnessDown" }) _light.Add(Go);
        else _input.Add(Go);
    }

    private void PublishLayout()
    {
        string json;
        lock (_lock)
        {
            var d = _settings.Deck;
            json = Json.Write(new
            {
                t = "layout", names = d.ShowTitles, cols = d.Columns, rows = d.Rows,
                pages = d.Pages.Select(p => new { id = p.Id, name = p.Name, buttons = p.Buttons.Select(Face) }),
            });
        }
        _phones.Publish("layout", json);
    }

    private static object Face(DeckButton b)
    {
        var dark = Colors.IsLight(b.Color);
        var img = b.Icon.Kind switch
        {
            "image" when b.Icon.Value.StartsWith("data:image/png;base64,") => b.Icon.Value,
            "svg" => "data:image/svg+xml;base64," + Convert.ToBase64String(Encoding.UTF8.GetBytes(
                """<svg xmlns="http://www.w3.org/2000/svg" width="256" height="256" viewBox="0 0 24 24">""" +
                b.Icon.Value.Replace("currentColor", dark ? "#000" : "#fff") + "</svg>")),
            _ => null,
        };
        return new { id = b.Id, title = b.Title, color = b.Color, dark = dark ? true : (bool?)null, img,
            dial = b.Action.Kind != "media" ? null : b.Action.Value switch
            {
                "volumeUp" or "volumeDown" => "volume", "brightnessUp" or "brightnessDown" => "brightness", "playPause" => "playing", _ => null,
            },
            emoji = b.Icon.Kind == "emoji" ? b.Icon.Value : null };
    }

    private void PublishWallpaper()
    {
        // "img" has to be there even when it is null.
        var json = _wallpaper is null ? """{"t":"background","img":null}""" : Json.Write(new { t = "background", img = _wallpaper });
        _phones.Publish("background", json);
        _admin.Publish("background", json);
    }

    // Settings window

    private void PublishStatus()
    {
        string json;
        lock (_lock)
        {
            object? Link(string? host) => host is null || _portError is not null ? null : Qr($"http://{host}:{_phones.Port}/#k={_settings.Token}");
            var ip = LocalNetwork.Address();
            json = Json.Write(new
            {
                t = "status", code = _code, until = _codeUntil, address = ip is null || _portError is not null ? null : $"http://{ip}:{_phones.Port}", phones = _phoneCount, watching = _watching, error = _portError,
                ip = Link(ip), name = Link(Dns.GetHostName().Split('.')[0].ToLowerInvariant() + ".local"),
            });
        }
        _admin.Publish("status", json);
    }

    private static object Qr(string text)
    {
        using var generator = new QRCodeGenerator();
        using var data = generator.CreateQrCode(text, QRCodeGenerator.ECCLevel.M);
        var path = new StringBuilder();
        for (var y = 0; y < data.ModuleMatrix.Count; y++)
            for (var x = 0; x < data.ModuleMatrix[y].Count; x++)
                if (data.ModuleMatrix[y][x]) path.Append($"M{x} {y}h1v1h-1z");
        return new { size = data.ModuleMatrix.Count, path = path.ToString() };
    }

    private void FromSettings(Server.Client c, JsonElement m)
    {
        void Notice(string text) => _admin.Reply(c, new { t = "notice", message = text });
        // File dialogs and app lists are slow; the connection keeps being read meanwhile.
        void Later(Action job) => _ = Task.Run(() =>
        {
            try { job(); }
            catch (DeckException e) { Notice(e.Message); }
            catch (Exception e) { Console.Error.WriteLine(e); Notice("작업을 마치지 못했어요."); }
        });
        try
        {
            switch (m.Str("t"))
            {
                case "save" when m.TryGetProperty("deck", out var raw):
                    var deck = raw.Deserialize<Deck>(Json.Options) ?? throw new JsonException();
                    deck.Clean();
                    lock (_lock) { _settings.Deck = deck; _file.Save(_settings); }
                    _admin.Publish("deck", Json.Write(new { t = "deck", deck }));
                    PublishLayout();
                    break;
                case "test" when m.TryGetProperty("action", out var a):
                    Run(a.Deserialize<DeckAction>(Json.Options), e => { if (e is not null) Notice(e); });
                    break;
                case "apps": Later(() => _admin.Reply(c, new { t = "apps", apps = _platform.ListApps() })); break;
                case "pick" when m.Str("path") is { } path: Later(() => _admin.Reply(c, new { t = "picked", app = _platform.Describe(path) })); break;
                case "browse": Later(() => { if (_platform.BrowseApp() is { } p) _admin.Reply(c, new { t = "picked", app = _platform.Describe(p) }); }); break;
                case "wallpaper":
                    if (m.Str("img") is { } img)
                    {
                        const string head = "data:image/jpeg;base64,";
                        if (!img.StartsWith(head)) throw new JsonException();
                        var jpeg = Convert.FromBase64String(img[head.Length..]);
                        File.WriteAllBytes(_wallpaperPath, jpeg);
                        _wallpaper = DataUrl(jpeg);
                    }
                    else { File.Delete(_wallpaperPath); _wallpaper = null; }
                    PublishWallpaper();
                    break;
                case "reset":
                    lock (_lock) { _settings.Token = Auth.RandomHex(32); _file.Save(_settings); }
                    _phones.WithdrawCode();
                    _phones.SetToken(_settings.Token);
                    PublishStatus();
                    break;
                case "retry": StartPhones(); break;
                case "checkUpdate" when _updates is { } u: _ = u.Check(true); break;
                case "installUpdate" when _updates is { } u: _ = u.Install(); break;
                case "autoUpdate" when _updates is { } u:
                    lock (_lock) { _settings.CheckUpdates = m.Flag("on"); _file.Save(_settings); }
                    PublishUpdate();
                    if (m.Flag("on")) _ = u.Check(false);
                    break;
                case "code": if (m.Flag("on")) _phones.OfferCode(); else _phones.WithdrawCode(); break;
            }
        }
        catch (Exception e) when (e is JsonException or FormatException) { Notice("설정을 이해하지 못했어요."); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Notice("저장하지 못했어요: " + e.Message); }
    }
}

public static class WebAddress
{
    public static string? Normalize(string text)
    {
        var t = text.Trim();
        if (t.Length == 0) return null;
        if (!t.Contains("://") && !t.StartsWith("mailto:", StringComparison.OrdinalIgnoreCase))
            t = (t.StartsWith("localhost") || t.StartsWith("127.0.0.1") ? "http://" : "https://") + t;
        return Uri.TryCreate(t, UriKind.Absolute, out var u) && !u.IsFile ? u.AbsoluteUri : null;
    }
}

/// <summary>Finds the filled Solar drawings that the first set of buttons uses.</summary>
public sealed class IconNames(byte[] json)
{
    private readonly JsonDocument _all = JsonDocument.Parse(json);

    public string Body(string name)
    {
        foreach (var set in _all.RootElement.GetProperty("sets").EnumerateArray())
            if (set.Str("id") == "solar")
                foreach (var i in set.GetProperty("icons").EnumerateArray())
                    if (i[0].GetString() == name && i[1].GetString() == "bold") return i[4].GetString()!;
        throw new InvalidDataException("missing icon " + name);
    }
}
