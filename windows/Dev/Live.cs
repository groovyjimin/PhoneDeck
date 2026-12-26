using System.Net.WebSockets;
using System.Text;
using System.Text.Json;
using PhoneDeck;

/// <summary>Uses the installed app the way a phone does, over the address of this PC on its network.</summary>
static class Live
{
    public static async Task<int> Run(string config, string pictures)
    {
        var failed = 0;
        void Check(string what, bool ok, string? more = null) { Console.WriteLine((ok ? "ok    " : "FAIL  ") + what + (more is null ? "" : "  " + more)); if (!ok) failed++; }
        var saved = JsonSerializer.Deserialize<Settings>(File.ReadAllText(config), Json.Options)!;
        var host = LocalNetwork.Address() ?? "127.0.0.1";
        Check("this PC has an address on its network", host != "127.0.0.1");
        using var web = new HttpClient();
        var page = await web.GetStringAsync($"http://{host}:{saved.Port}/");
        Check("phone page", page.Contains("PC에 연결하는 중"));
        var s = new ClientWebSocket();
        await s.ConnectAsync(new Uri($"ws://{host}:{saved.Port}/ws"), default);
        byte[] picture = [];
        async Task<JsonElement> Next(string t)
        {
            using var limit = new CancellationTokenSource(8000);
            while (true)
            {
                using var all = new MemoryStream(); var b = new byte[65536]; WebSocketReceiveResult r;
                do { r = await s.ReceiveAsync(b, limit.Token); all.Write(b, 0, r.Count); } while (!r.EndOfMessage);
                if (r.MessageType == WebSocketMessageType.Binary) { picture = all.ToArray(); await Send(new { t = "ack" }); if (t == "frame") return default; continue; }
                var m = JsonDocument.Parse(all.ToArray()).RootElement;
                if (m.Str("t") == "screenError") throw new Exception(m.Str("message"));
                if (m.Str("t") == t) return m;
            }
        }
        Task Send(object o) => s.SendAsync(Encoding.UTF8.GetBytes(Json.Write(o)), WebSocketMessageType.Text, true, default);
        async Task Picture(string name)
        {
            // Off and on again brings the newest picture even when nothing moves.
            await Send(new { t = "screen", on = false }); await Task.Delay(400); picture = [];
            await Send(new { t = "screen", on = true }); await Next("frame");
            File.WriteAllBytes(Path.Combine(pictures, name + ".jpg"), picture);
            Check("picture " + name, picture.Length > 2000 && picture[0] == 0xFF, picture.Length + " bytes");
        }
        var hello = await Next("hello");
        await Send(new { t = "auth", mac = Auth.Response(saved.Token, hello.Str("nonce")!) });
        var buttons = (await Next("layout")).GetProperty("pages")[0].GetProperty("buttons");
        Check("buttons", buttons.GetArrayLength() == 12);
        async Task Press(string title)
        {
            var id = buttons.EnumerateArray().First(b => b.Str("title") == title).Str("id");
            await Send(new { t = "press", id });
            var r = await Next("result");
            Check("press " + title, r.Flag("ok"), r.Str("message"));
        }
        await Picture("1-start");
        await Send(new { t = "volume" });
        var v = await Next("volume"); Console.WriteLine("      volume: " + v);
        await Send(new { t = "brightness" });
        var l = await Next("brightness"); Console.WriteLine("      brightness: " + l);
        await Press("바탕화면"); await Task.Delay(1500); await Picture("2-desktop");
        await Press("작업 보기"); await Task.Delay(1500); await Picture("3-tasks");
        await Press("작업 보기"); await Press("바탕화면"); await Task.Delay(1500);
        await Press("소리 키우기"); await Press("음소거");
        await Send(new { t = "click", x = 0.5, y = 0.5, count = 1 });
        Console.WriteLine("      field after click: " + await Next("field"));
        await Send(new { t = "scroll", x = 0.5, y = 0.5, dx = 0, dy = -0.3 }); await Task.Delay(800);
        await Picture("4-back");
        Console.WriteLine(failed == 0 ? "all passed" : failed + " failed");
        return failed;
    }
}
