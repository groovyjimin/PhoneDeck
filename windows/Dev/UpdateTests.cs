using System.Net;
using System.Security.Cryptography;
using System.Security.Cryptography.Pkcs;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using PhoneDeck;

static class UpdateTests
{
    // Made by codesign with the real certificate for the text below, as version 9.9.9.
    private const string Sample = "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";
    private static readonly byte[] File999 = Encoding.ASCII.GetBytes("PhoneDeck update test");

    public static async Task Run(Action<string, bool> check)
    {
        byte[] good = Convert.FromBase64String(Sample), hash = SHA256.HashData(File999);
        check("a genuine update is accepted", Updates.IsGenuine(good, hash, "9.9.9"));
        check("a changed file is refused", !Updates.IsGenuine(good, SHA256.HashData([.. File999, 0]), "9.9.9"));
        check("an old file under a new version is refused", !Updates.IsGenuine(good, hash, "9.9.10"));
        // The two parts that count: the code directory and the signature. Damage anywhere may only ever refuse.
        var directory = Enumerable.Range(44, 174).All(i => { var b = (byte[])good.Clone(); b[i] ^= 1; return !Updates.IsGenuine(b, hash, "9.9.9"); });
        check("every changed byte of what is signed is refused", directory);
        check("cut off or empty signatures are refused", Enumerable.Range(0, good.Length / 7).All(i => !Updates.IsGenuine(good[..(i * 7)], hash, "9.9.9")));
        check("someone else's certificate is refused", !Updates.IsGenuine(Forge(good), hash, "9.9.9"));
        check("release pages", Updates.VersionOf(new("https://github.com/a/b/releases/tag/v1.10.0")) == "1.10.0"
            && new[] { "https://github.com/a/b/releases", "https://github.com/a/b/releases/tag/v1.4", "https://github.com/a/b/releases/tag/v1.4.0/x", "https://github.com/login" }.All(u => Updates.VersionOf(new(u)) is null));

        // A small stand-in for GitHub.
        var latest = "9.9.9";
        var file = File999;
        using var site = new HttpListener();
        site.Prefixes.Add("http://127.0.0.1:8796/");
        site.Start();
        _ = Task.Run(async () =>
        {
            while (site.IsListening)
            {
                HttpListenerContext c;
                try { c = await site.GetContextAsync(); } catch (Exception) { return; }
                var path = c.Request.Url!.AbsolutePath;
                if (path == "/p/releases/latest") c.Response.Redirect($"http://127.0.0.1:8796/p/releases/tag/v{latest}");
                else if (path == $"/p/releases/download/v9.9.9/PhoneDeck-9.9.9-windows.exe") c.Response.OutputStream.Write(file);
                else if (path == $"/p/releases/download/v9.9.9/PhoneDeck-9.9.9-windows.exe.sig") c.Response.OutputStream.Write(good);
                else if (!path.StartsWith("/p/releases/tag/")) c.Response.StatusCode = 404;
                c.Response.Close();
            }
        });
        var folder = Path.Combine(Path.GetTempPath(), "phonedeck-update-test");
        List<byte[]> ran = [];
        Updates Make(string current) => new(new("http://127.0.0.1:8796/p"), current, folder, p => ran.Add(System.IO.File.ReadAllBytes(p)));
        var same = Make("9.9.9");
        await same.Check(true);
        check("nothing newer", same.Status is { State: "latest", Newest: null });
        var old = Make("9.8.10");
        await old.Check(true);
        check("something newer", old.Status is { State: "available", Newest: "9.9.9" });
        file = [.. File999, 1];
        await old.Install();
        check("a swapped download is not started", ran.Count == 0 && old.Status is { State: "available", Problem: "PhoneDeck이 만든 파일이 아니라서 설치하지 않았어요" });
        file = File999;
        await old.Install();
        check("the real download is started", ran.Count == 1 && ran[0].SequenceEqual(File999));
        latest = "9.9.11";
        await old.Check(true);
        await old.Install();
        check("a release without a Windows file", ran.Count == 1 && old.Status.Problem!.StartsWith("새 버전 파일을"));
        site.Stop();
        await old.Check(false);
        check("no internet, quietly", old.Status is { State: "available", Problem: null });
        await old.Check(true);
        check("no internet, when asked", old.Status.Problem!.StartsWith("GitHub"));
        Directory.Delete(folder, true);
    }

    /// <summary>The same contents, properly signed by a certificate with the same name but another key.</summary>
    private static byte[] Forge(byte[] good)
    {
        using var key = RSA.Create(2048);
        var ask = new CertificateRequest("CN=PhoneDeck Local Signing", key, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
        using var cert = ask.CreateSelfSigned(DateTimeOffset.UtcNow.AddDays(-1), DateTimeOffset.UtcNow.AddDays(9));
        var directory = good[44..218];
        var cms = new SignedCms(new ContentInfo(directory), true);
        cms.ComputeSignature(new CmsSigner(cert) { IncludeOption = X509IncludeOption.EndCertOnly });
        var signed = cms.Encode();
        List<byte> all = [];
        void Put(uint n) => all.AddRange([(byte)(n >> 24), (byte)(n >> 16), (byte)(n >> 8), (byte)n]);
        Put(0xFADE0CC0); Put((uint)(28 + directory.Length + 8 + signed.Length)); Put(2);
        Put(0); Put(28); Put(0x10000); Put((uint)(28 + directory.Length));
        all.AddRange(directory);
        Put(0xFADE0B01); Put((uint)(8 + signed.Length));
        all.AddRange(signed);
        return [.. all];
    }
}
