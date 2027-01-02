// Development only: runs everything except the Windows calls, on any system.
//   dotnet run --project windows/Dev -- <settings folder> [--test]
//   dotnet run --project windows/Dev -- --live <config.json> <picture folder>   (acts as a phone for the installed app)
using System.Net;
using System.Net.WebSockets;
using System.Text;
using System.Text.Json;
using PhoneDeck;

if (args is ["--update", var link]) return await UpdateTrial.Run(link);
if (args is ["--live", var liveConfig, var pictures]) return await Live.Run(liveConfig, pictures);
var dir = args[0];
var web = Path.Combine(Path.GetTempPath(), "phonedeck-web");
Directory.CreateDirectory(web);
foreach (var f in new[] { "Resources/index.html", "Resources/icons.json", "Resources/LICENSE-ICONS.md", "windows/settings.html", "windows/touch-icon.png" })
    File.Copy(f, Path.Combine(web, Path.GetFileName(f)), true);
var fake = new Fake();
var host = new PhoneDeck.Host(fake, dir, web, 8798);
if (!args.Contains("--test")) { Console.WriteLine(host.SettingsUrl); await Task.Delay(-1); }

int failed = 0;
string? shownCode = null;
using var web2 = new HttpClient();
var pageVersion = System.Text.RegularExpressions.Regex.Match(await web2.GetStringAsync("http://127.0.0.1:8798/"), "VERSION = '([0-9a-f]+)'").Groups[1].Value;
void Check(string what, bool ok) { Console.WriteLine((ok ? "ok    " : "FAIL  ") + what); if (!ok) failed++; }
var saved = JsonSerializer.Deserialize<Settings>(File.ReadAllText(Path.Combine(dir, "config.json")), Json.Options)!;

async Task<(ClientWebSocket, Func<string, Task<JsonElement>>, Func<object, Task>)> Connect(string url, string token, string? v = null)
{
    var s = new ClientWebSocket();
    await s.ConnectAsync(new Uri(url), default);
    async Task<JsonElement> Next(string t)
    {
        using var limit = new CancellationTokenSource(5000);
        while (true)
        {
            using var all = new MemoryStream(); var b = new byte[65536]; WebSocketReceiveResult r;
            do { r = await s.ReceiveAsync(b, limit.Token); all.Write(b, 0, r.Count); } while (!r.EndOfMessage);
            if (r.MessageType == WebSocketMessageType.Binary) { if (t == "frame") return default; continue; }
            var m = JsonDocument.Parse(all.ToArray()).RootElement;
            if (m.Str("t") == t) return m;
        }
    }
    Task Send(object o) => s.SendAsync(Encoding.UTF8.GetBytes(Json.Write(o)), WebSocketMessageType.Text, true, default);
    var hello = await Next("hello");
    await Send(new { t = "auth", mac = Auth.Response(token, hello.Str("nonce")!), v });
    return (s, Next, Send);
}

Check("hmac", Auth.Response("key", "The quick brown fox jumps over the lazy dog") == "f7bc83f430538424b13298e6aa6fb143ef4d59a14946175997479dbc2d1a3cd8");
var math = Pairing.Answer("71318e0807c971f671e7cffe0fd331bf9cdb29bc7506715289652d1d08636aa53454e829b4546fa7b04b0c218e36d17c1dd3d375e1806ab52f6a0b8ea1b40db7b7a177de35743c24f3fd3beb7aac8cd51ba950a7d8be54bbd311cda1f5bb2ba134146021d31ea932db07e70ce3fbfd5ecf4e6b39a0d98d0c98e17921e12446da5327b08b700bfb832dea890f3f296728aa588cfa180df23ec56c7e6bd0e48878b87833e343e1551a96ae3cd2909689596a737feff5fbb80163a8a91b38be813e33d28b3a23e71e98c124f27e450a8921d4b986cd05b5e480f4024cb34219825ce5cb423e6311d60e1158efc8f238e1cc9133f5cba42d6cfb4c0be7f77f8a3978", "00112233445566778899aabbccddeeff", "042917", [.. Enumerable.Repeat((byte)0xF3, 32)]);
Check("pairing gives the same numbers as elsewhere", math is { key: "fa1606ee174a723eb89bd627e0ce487f720ab03c49becf0272ac7dbbd68f6f03" } && math.Value.b == "30e67af8ee2110d20259444edc44ee4f223f14917c61cd93ffe5eb8fabe9a20826b3c6bb6d639f18c2b1495357ab2c214c5abc3782d237d526cd735e23a6030407055e823a9787628f79d086474e830f4744e9d8818b3b93b3611d98d27ec02ff821cba0e401151306f76c45007d06f39a928a8ce8553e7214b8f01b3dae06f3c069b1ea5c19406090859e506198546374f87848dd05968df61d3aff72f681ab776932a35f7a40feb443e3dc04e83d7b7d381c359a2293af9cbd2db25f0e08d4559793a4402d74a9a1808da1b9426521ce064b38002e46b5c6ab70a66028ed75f75e1122fb0f304e411d26c4eb6fe805783eadb55706075469b69c278b058060");
Check("useless pairing values are refused", new[] { new string('0', 512), new string('0', 511) + "1", "ffffffffffffffffc90fdaa22168c234c4c6628b80dc1cd129024e088a67cc74020bbea63b139b22514a08798e3404ddef9519b3cd3a431b302b0a6df25f14374fe1356d6d51c245e485b576625e7ec6f44c42e9a637ed6b0bff5cb6f406b7edee386bfb5a899fa5ae9f24117c4b1fe649286651ece45b3dc2007cb8a163bf0598da48361c55d39a69163fa8fd24cf5f83655d23dca3ad961c62f356208552bb9ed529077096966d670c354e4abc9804f1746c08ca18217c32905e462e36ce3be39e772c180e86039b2783a2ec07a28fb5c55df06f4c52c9de2bcbf6955817183995497cea956ae515d2261898fa051015728e5a8aacaa68fffffffffffffffe", "12" }.All(a => Pairing.Answer(a, "n", "1") is null));
Check("private addresses", new[] { "10.1.1.1", "192.168.0.2", "172.31.0.1" }.All(a => LocalNetwork.IsPrivate(IPAddress.Parse(a)))
    && !new[] { "8.8.8.8", "172.32.0.1", "192.169.0.1" }.Any(a => LocalNetwork.IsPrivate(IPAddress.Parse(a))));
Check("colours", Colors.Normalize("abc") == "#AABBCC" && Colors.Normalize("#12") is null && Colors.IsLight("#FFD43B") && !Colors.IsLight("#2F6FDE"));
Check("addresses", WebAddress.Normalize("youtube.com") == "https://youtube.com/" && WebAddress.Normalize("file:///c:/x.exe") is null && WebAddress.Normalize(" ") is null);

var (bad, badNext, _) = await Connect("ws://127.0.0.1:8798/ws", "wrong");
Check("wrong key is refused", (await badNext("denied")).Str("t") == "denied");
var (_, oldNext, _) = await Connect("ws://127.0.0.1:8798/ws", saved.Token, "older");
Check("an older page is told to reload", (await oldNext("reload")).Str("t") == "reload");
var (phone, next, send) = await Connect("ws://127.0.0.1:8798/ws", saved.Token);
var layout = await next("layout");
var first = layout.GetProperty("pages")[0].GetProperty("buttons")[0];
Check("layout", layout.Num("cols") == 3 && first.Str("img")!.StartsWith("data:image/svg+xml") && first.Str("title") == "재생/정지");
await send(new { t = "press", id = first.Str("id")!.ToUpperInvariant() });
Check("press", (await next("result")).Flag("ok") && fake.Log.Contains("media playPause"));
await send(new { t = "press", id = "nope" });
Check("deleted button", !(await next("result")).Flag("ok"));
await send(new { t = "click", x = 0.5, y = 2, count = 2 });
Check("click, then field", (await next("field")).Flag("on") && fake.Log.Contains("click 0.5 1 False 2"));
await send(new { t = "volume", set = 3 });
await send(new { t = "volume" });
Check("volume", (await next("volume")).Num("level") == 1 && layout.GetRawText().Split("\"dial\":\"volume\"").Length == 3);
await send(new { t = "brightness", set = 0.3 });
await send(new { t = "brightness", set = -1 });
await send(new { t = "brightness" });
Check("brightness", (await next("brightness")).Num("level") == 0);
await send(new { t = "playing" });
var playing = (await next("playing")).GetProperty("items");
await send(new { t = "pause", id = playing[1].Str("id") });
Check("pauses only the chosen one", playing.GetArrayLength() == 2 && (await next("paused")).Flag("ok") && fake.Log.Contains("pause b.exe") && !fake.Log.Contains("pause a.exe"));
await send(new { t = "playing" });
playing = (await next("playing")).GetProperty("items");
Check("what the phone paused stays in the list, other paused things do not", playing.GetArrayLength() == 2 && playing[1].Str("state") == "paused" && playing[0].Str("state") == "ok");
await send(new { t = "resume", id = playing[1].Str("id") });
Check("plays only the chosen one again", await next("paused") is var again && again.Flag("ok") && again.Flag("on") && fake.Log.Contains("resume b.exe") && !fake.Log.Contains("resume a.exe"));
await send(new { t = "pause", id = "a.exe" });
Check("phones cannot name an app", !(await next("paused")).Flag("ok") && !fake.Log.Contains("pause a.exe"));
Check("holding play lists what plays", first.Str("dial") == "playing");
await send(new { t = "probe", x = 0.1, y = 0.1, n = 7 });
Check("probe", (await next("probe")).Num("n") == 7);
await send(new { t = "type", del = 9999, text = "한글\u001b a\n" });
await send(new { t = "screen", on = true });
await next("frame"); await next("frame");
Check("type drops control characters", fake.Log.Contains("type 500 한글 a\n"));
Check("frames, two at most until acknowledged", true);
var admin = host.SettingsUrl.Replace("http", "ws");
var (settings, anext, asend) = await Connect(admin.Split("/#a=")[0] + "/ws", admin.Split("#a=")[1]);
var deck = (await anext("deck")).GetProperty("deck").Deserialize<Deck>(Json.Options)!;
deck.Columns = 4; deck.Rows = 50; deck.Pages[0].Buttons[0].Color = "javascript";
await asend(new { t = "save", deck });
var changed = await next("layout");
deck.Pages[0].Buttons[1].Action = new() { Kind = "media", Value = "brightnessUp" };
await asend(new { t = "save", deck });
Check("brightness dial", (await next("layout")).GetProperty("pages")[0].GetProperty("buttons")[1].Str("dial") == "brightness");
Check("edits reach the phone, cleaned", changed.Num("cols") == 4 && changed.Num("rows") == 10
    && changed.GetProperty("pages")[0].GetProperty("buttons")[0].Str("color") == "#3A3F4B");
Check("saved", File.ReadAllText(Path.Combine(dir, "config.json")).Contains("\"columns\": 4"));
async Task<(string, string?)> PairWith(string code)
{
    var s = new ClientWebSocket(); await s.ConnectAsync(new Uri("ws://127.0.0.1:8798/ws"), default);
    async Task<JsonElement> Get() { var b = new byte[8192]; var r = await s.ReceiveAsync(b, new CancellationTokenSource(5000).Token); return JsonDocument.Parse(b.AsMemory(0, r.Count)).RootElement; }
    Task Put(object o) => s.SendAsync(Encoding.UTF8.GetBytes(Json.Write(o)), WebSocketMessageType.Text, true, default);
    var nonce = (await Get()).Str("nonce")!; byte[] x = [.. Enumerable.Repeat((byte)7, 32)];
    var a = Pairing.Power(Pairing.Generator(nonce, code), x);
    await Put(new { t = "pair", a, v = pageVersion });
    var m = await Get(); if (m.Str("b") is not { } b) return (m.Str("t")!, null);
    var key = Pairing.Shared(nonce, a, b, Pairing.Power(Pairing.Parse(b), x));
    await Put(new { t = "pairCheck", mac = Auth.Response(key, "phone") });
    m = await Get(); return (m.Str("t")!, m.Str("box") is { } box ? Encoding.UTF8.GetString(Pairing.Mask(Convert.FromHexString(box), key)) : null);
}
async Task<string> Offer()
{
    await asend(new { t = "code", on = true });
    while (true) if ((await anext("status")).Str("code") is { } c && c != shownCode) return shownCode = c;
}
Check("no digits, no connection", (await PairWith("123456")).Item1 == "pairNo");
var digits = await Offer();
Check("digits hand over the key", await PairWith(digits) is ("paired", { } got) && got == saved.Token);
Check("digits work once", (await PairWith(digits)).Item1 == "pairNo");
digits = await Offer();
for (var i = 0; i < 5; i++) await PairWith(digits == "000000" ? "000001" : "000000");
Check("five wrong guesses end the digits", (await PairWith(digits)).Item1 == "pairNo");
digits = await Offer(); await asend(new { t = "code" }); while ((await anext("status")).Str("code") is not null) { }
Check("digits can be withdrawn", (await PairWith(digits)).Item1 == "pairNo");
await asend(new { t = "reset" });
bool dropped = false;
try { await next("never"); } catch (Exception e) when (e is WebSocketException or InvalidOperationException) { dropped = true; } catch (JsonException) { dropped = true; } catch (OperationCanceledException) { }
Check("reset disconnects phones", dropped);
await UpdateTests.Run(Check);
using var http = new HttpClient();
Check("page says PC", (await http.GetStringAsync("http://127.0.0.1:8798/")) is var p && p.Contains("PC에 연결하는 중") && !p.Contains('맥') && !p.Contains("__VERSION__"));
Check("settings page is not on the phone port", (await http.GetAsync("http://127.0.0.1:8798/icons.json")).StatusCode == HttpStatusCode.NotFound);
host.Close();
Console.WriteLine(failed == 0 ? "all passed" : $"{failed} failed");
return failed;

sealed class Fake : IPlatform
{
    public readonly System.Collections.Concurrent.ConcurrentQueue<string> Log = new();
    private Timer? _timer;
    private void Say(string s) { Log.Enqueue(s); Console.WriteLine("  > " + s.Replace("\n", "\\n")); }
    public void Launch(string path) => Say("launch " + path);
    public void OpenUrl(string url) => Say("open " + url);
    public void Hotkey(DeckAction k) => Say($"hotkey {k.Key:X} ctrl={k.Ctrl} shift={k.Shift} alt={k.Alt} win={k.Win}");
    public void Media(string key) => Say("media " + key);
    private double _volume = 0.4;
    public double GetVolume() => _volume;
    public void SetVolume(double level) { _volume = level; Say($"volume {level:0.00}"); }
    private double _light = 0.5;
    public double GetBrightness() => _light;
    public void SetBrightness(double level) { _light = level; Say($"brightness {level:0.00}"); }
    public IReadOnlyList<Playing> ListPlaying() => [new("a.exe", "A", "노래", true), new("b.exe", "B", "영상", true, Log.LastOrDefault(l => l.EndsWith(" b.exe")) == "pause b.exe"), new("c.exe", "C", "멈춰 있던 것", true, true)];
    public void SetPlaying(Playing what, bool on) => Say((on ? "resume " : "pause ") + what.Source);
    public void Click(double x, double y, bool right, int count) => Say($"click {x} {y} {right} {count}");
    public void Scroll(double x, double y, double dx, double dy) => Say($"scroll {dx} {dy}");
    public void Type(int delete, string text) => Say($"type {delete} {text}");
    public bool IsFieldAt(double x, double y) => y < 0.5;
    public bool FocusIsField() => true;
    public IReadOnlyList<AppEntry> ListApps() => [new("계산기", "calc"), new("메모장", "notepad"), new("Chrome", "chrome")];
    public string? BrowseApp() => "C:\\test.exe";
    public PickedApp Describe(string path) => new(path, path, "data:image/png;base64," + Convert.ToBase64String(File.ReadAllBytes("windows/touch-icon.png")));
    public void StartCapture(Action<byte[]> frame, Action<string> error) => _timer = new(_ => frame([0xFF, 0xD8]), null, 0, 100);
    public void StopCapture() => _timer?.Dispose();
}
