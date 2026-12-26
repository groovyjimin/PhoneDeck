using System.Net.WebSockets;
using System.Text;
using System.Text.Json;
using PhoneDeck;

/// <summary>Presses "update" in the settings page of the installed app, whose link the trial passes in.</summary>
static class UpdateTrial
{
    public static async Task<int> Run(string link)
    {
        var parts = link.Replace("http", "ws").Split("/#a=");
        var s = new ClientWebSocket();
        await s.ConnectAsync(new Uri(parts[0] + "/ws"), default);
        Task Send(object o) => s.SendAsync(Encoding.UTF8.GetBytes(Json.Write(o)), WebSocketMessageType.Text, true, default);
        var asked = false;
        var shown = "";
        using var limit = new CancellationTokenSource(90_000);
        try
        {
            while (true)
            {
                using var all = new MemoryStream(); var b = new byte[65536]; WebSocketReceiveResult r;
                do { r = await s.ReceiveAsync(b, limit.Token); all.Write(b, 0, r.Count); if (r.CloseStatus is not null) throw new WebSocketException(); } while (!r.EndOfMessage);
                var m = JsonDocument.Parse(all.ToArray()).RootElement;
                if (m.Str("t") == "hello") await Send(new { t = "auth", mac = Auth.Response(parts[1], m.Str("nonce")!) });
                if (m.Str("t") != "update") continue;
                var now = $"{m.Str("current")} -> {m.Str("newest")} {m.Str("state")} {m.Str("problem")}";
                if (now != shown) Console.WriteLine("      " + (shown = now));
                if (m.Str("state") == "available" && !asked) { asked = true; await Send(new { t = "installUpdate" }); }
                else if (m.Str("state") == "available" && m.Str("problem") is not null) return 3;
            }
        }
        catch (WebSocketException) { Console.WriteLine("      the app closed"); return 0; }
        catch (OperationCanceledException) { Console.WriteLine("      nothing happened"); return 1; }
    }
}
