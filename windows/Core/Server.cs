using System.Net;
using System.Net.Sockets;
using System.Net.WebSockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Threading.Channels;

namespace PhoneDeck;

public sealed record WebFile(string Type, byte[] Body);

/// <summary>
/// One port: pages over HTTP and a control channel over WebSocket, speaking the same protocol as the
/// Mac app. Used twice: for phones on the local network and for the settings window on this PC.
/// </summary>
public sealed class Server(IPAddress address, string token, IReadOnlyDictionary<string, WebFile> files, int maxMessage, string? version = null)
{
    public sealed class Client
    {
        public Guid Id { get; } = Guid.NewGuid();
        internal readonly Channel<(WebSocketMessageType type, byte[] data)> Out =
            Channel.CreateBounded<(WebSocketMessageType, byte[])>(new BoundedChannelOptions(512) { SingleReader = true });
        internal readonly CancellationTokenSource Stop = new();
        internal readonly string Nonce = Auth.RandomHex(16);
        internal bool Authed, Watching;
        /// <summary>Shared with a phone that is connecting with digits, until it proves that it knew them.</summary>
        internal (string key, string code)? PairKey;
        internal int InFlight;
        internal long SentFrame;
    }

    private const int MaxClients = 32, MaxInFlight = 2, MaxHeader = 16 * 1024;
    private readonly Lock _lock = new();
    private readonly Dictionary<Guid, Client> _clients = [];
    private readonly Dictionary<string, string> _greeting = [];
    private readonly SemaphoreSlim _slots = new(MaxClients);
    private string _token = token;
    private TcpListener? _listener;
    private string? _code;
    private int _tries;
    private byte[]? _frame;
    private long _frameNumber;

    public event Action<Client, JsonElement>? Message;
    public event Action<int, int>? ClientsChanged;
    public event Action<Client>? Joined;
    /// <summary>The digits to show and when they stop working. Null once they were used, ran out or were guessed at too often.</summary>
    public event Action<string?, DateTimeOffset>? CodeChanged;
    public int Port { get; private set; }

    /// <summary>Lets one phone connect with six new digits for two minutes. Earlier digits stop working.</summary>
    public void OfferCode()
    {
        var code = Pairing.NewCode();
        lock (_lock) { _code = code; _tries = Pairing.MaxTries; }
        CodeChanged?.Invoke(code, DateTimeOffset.UtcNow + Pairing.Lifetime);
        _ = Task.Delay(Pairing.Lifetime).ContinueWith(_ => EndCode(code), TaskScheduler.Default);
    }

    public void WithdrawCode() => EndCode(null);

    /// <param name="only">Ends the digits only when they are still these.</param>
    private void EndCode(string? only)
    {
        lock (_lock)
        {
            if (_code is null || only is not null && _code != only) return;
            _code = null;
        }
        CodeChanged?.Invoke(null, default);
    }

    /// <summary>Throws SocketException when the port is taken.</summary>
    public void Start(int port)
    {
        _listener?.Stop();
        var l = new TcpListener(address, port);
        if (OperatingSystem.IsWindows()) l.ExclusiveAddressUse = true;
        l.Start();
        _listener = l;
        Port = ((IPEndPoint)l.LocalEndpoint).Port;
        _ = AcceptLoop(l);
    }

    public void StopAll() { _listener?.Stop(); DropAll(); }

    public void SetToken(string value) { lock (_lock) _token = value; DropAll(); }

    /// <summary>Sends to everyone now and to every phone that connects later.</summary>
    public void Publish(string topic, string json)
    {
        lock (_lock)
        {
            _greeting[topic] = json;
            foreach (var c in _clients.Values) if (c.Authed) Text(c, json);
        }
    }

    public void Reply(Client c, object message) { lock (_lock) if (c.Authed) Text(c, Json.Write(message)); }

    public void TellWatchers(object message)
    {
        var json = Json.Write(message);
        lock (_lock) foreach (var c in _clients.Values) if (c.Watching) Text(c, json);
    }

    public void SendFrame(byte[] jpeg)
    {
        lock (_lock)
        {
            _frame = jpeg;
            _frameNumber++;
            foreach (var c in _clients.Values) Pump(c);
        }
    }

    /// <summary>Newest frame only, and only when the phone has room. The acknowledgement brings the last one.</summary>
    private void Pump(Client c)
    {
        if (!c.Watching || c.InFlight >= MaxInFlight || c.SentFrame >= _frameNumber || _frame is null) return;
        c.InFlight++;
        c.SentFrame = _frameNumber;
        Send(c, WebSocketMessageType.Binary, _frame);
    }

    private static void Text(Client c, string json) => Send(c, WebSocketMessageType.Text, Encoding.UTF8.GetBytes(json));

    private static void Send(Client c, WebSocketMessageType type, byte[] data)
    {
        if (!c.Out.Writer.TryWrite((type, data))) c.Stop.Cancel(); // the phone stopped reading
    }

    private void DropAll() { lock (_lock) foreach (var c in _clients.Values) c.Stop.Cancel(); }

    private void Report()
    {
        int phones, watching;
        lock (_lock)
        {
            phones = _clients.Values.Count(c => c.Authed);
            watching = _clients.Values.Count(c => c.Watching);
            if (watching == 0) _frame = null;
        }
        ClientsChanged?.Invoke(phones, watching);
    }

    private async Task AcceptLoop(TcpListener l)
    {
        while (true)
        {
            TcpClient tcp;
            try { tcp = await l.AcceptTcpClientAsync(); }
            catch (Exception e) when (e is ObjectDisposedException or InvalidOperationException) { return; }
            catch (SocketException) { if (_listener != l) return; await Task.Delay(100); continue; }
            var remote = (tcp.Client.RemoteEndPoint as IPEndPoint)?.Address;
            if (remote is null || !LocalNetwork.IsPrivate(remote) || !_slots.Wait(0)) { tcp.Dispose(); continue; }
            _ = Task.Run(async () =>
            {
                try { await Serve(tcp); }
                catch (Exception e) when (e is IOException or SocketException or WebSocketException or OperationCanceledException or ObjectDisposedException) { }
                finally { tcp.Dispose(); _slots.Release(); }
            });
        }
    }

    private async Task Serve(TcpClient tcp)
    {
        tcp.NoDelay = true;
        tcp.Client.SetSocketOption(SocketOptionLevel.Socket, SocketOptionName.KeepAlive, true);
        var stream = tcp.GetStream();
        using var slow = new CancellationTokenSource(TimeSpan.FromSeconds(10));
        var (method, path, headers) = await ReadHead(stream, slow.Token);
        if (method is null) { await Respond(stream, "400 Bad Request", null, slow.Token); return; }
        if (method != "GET") { await Respond(stream, "405 Method Not Allowed", null, slow.Token); return; }
        if (path != "/ws")
        {
            files.TryGetValue(path, out var file);
            using var send = new CancellationTokenSource(TimeSpan.FromSeconds(60));
            await Respond(stream, file is null ? "404 Not Found" : "200 OK", file, send.Token);
            tcp.Client.Shutdown(SocketShutdown.Send);
            return;
        }
        if (!headers.TryGetValue("upgrade", out var up) || !up.Equals("websocket", StringComparison.OrdinalIgnoreCase)
            || !headers.TryGetValue("sec-websocket-key", out var key)) { await Respond(stream, "400 Bad Request", null, slow.Token); return; }
        var accept = Convert.ToBase64String(SHA1.HashData(Encoding.ASCII.GetBytes(key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11")));
        await stream.WriteAsync(Encoding.ASCII.GetBytes("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n" +
            $"Connection: Upgrade\r\nSec-WebSocket-Accept: {accept}\r\n\r\n"), slow.Token);
        using var socket = WebSocket.CreateFromStream(stream, new WebSocketCreationOptions { IsServer = true, KeepAliveInterval = TimeSpan.FromSeconds(15) });
        await Talk(socket);
    }

    private async Task Talk(WebSocket socket)
    {
        var c = new Client();
        lock (_lock) _clients[c.Id] = c;
        Text(c, Json.Write(new { t = "hello", nonce = c.Nonce }));
        var writer = Task.Run(async () =>
        {
            try
            {
                await foreach (var (type, data) in c.Out.Reader.ReadAllAsync(c.Stop.Token))
                    await socket.SendAsync(data, type, true, c.Stop.Token);
            }
            catch (Exception e) when (e is WebSocketException or OperationCanceledException or IOException or ObjectDisposedException) { c.Stop.Cancel(); }
        });
        // A phone has ten seconds to prove it knows the key.
        _ = Task.Delay(TimeSpan.FromSeconds(10), c.Stop.Token).ContinueWith(t => { if (!t.IsCanceled && !c.Authed) c.Stop.Cancel(); }, TaskScheduler.Default);
        try
        {
            var buffer = new byte[16 * 1024];
            using var whole = new MemoryStream();
            while (true)
            {
                var r = await socket.ReceiveAsync(buffer.AsMemory(), c.Stop.Token);
                if (r.MessageType == WebSocketMessageType.Close) break;
                whole.Write(buffer, 0, r.Count);
                if (whole.Length > (c.Authed ? maxMessage : 4096)) break;
                if (!r.EndOfMessage) continue;
                var ok = r.MessageType != WebSocketMessageType.Text || Handle(c, whole.ToArray());
                whole.SetLength(0);
                if (ok) continue;
                c.Out.Writer.Complete(); // lets "denied" go out first
                await writer.WaitAsync(TimeSpan.FromSeconds(2));
                break;
            }
        }
        finally
        {
            lock (_lock) _clients.Remove(c.Id);
            c.Stop.Cancel();
            await writer;
            if (c.Authed) Report();
        }
    }

    private bool Handle(Client c, byte[] data)
    {
        JsonElement m;
        try { m = JsonDocument.Parse(data).RootElement; } catch (JsonException) { return true; }
        if (m.ValueKind != JsonValueKind.Object) return true;
        var t = m.Str("t");
        if (!c.Authed && (t is "pair" or "pairCheck")) return t == "pair" ? Pair(c, m) : FinishPairing(c, m);
        if (!c.Authed)
        {
            lock (_lock)
            {
                if (t != "auth" || !Auth.Verify(m.Str("mac"), _token, c.Nonce)) { Text(c, """{"t":"denied"}"""); return false; }
                // A phone keeps its page open while the app is updated; a page of another version loads itself again.
                if (version is not null && m.Str("v") is { } opened && opened != version) { Text(c, """{"t":"reload"}"""); return true; }
                c.Authed = true;
                Text(c, """{"t":"ok"}""");
                foreach (var json in _greeting.Values) Text(c, json);
            }
            Joined?.Invoke(c);
            Report();
            return true;
        }
        switch (t)
        {
            case "ack": lock (_lock) { c.InFlight = Math.Max(0, c.InFlight - 1); Pump(c); } break;
            case "screen":
                lock (_lock)
                {
                    var on = m.Flag("on");
                    if (c.Watching == on) break;
                    c.Watching = on; c.InFlight = 0; c.SentFrame = 0;
                    Pump(c);
                }
                Report();
                break;
            default: Message?.Invoke(c, m); break;
        }
        return true;
    }

    private const string Gone = "이 숫자는 이제 쓸 수 없어요. PC에서 새 숫자를 받아 주세요.";

    private void Refuse(Client c, string why) { lock (_lock) Text(c, Json.Write(new { t = "pairNo", message = why })); }

    /// <summary>False closes the connection.</summary>
    private bool Pair(Client c, JsonElement m)
    {
        if (version is not null && m.Str("v") != version) { lock (_lock) Text(c, """{"t":"reload"}"""); return true; }
        if (c.PairKey is not null || m.Str("a") is not { } a) return false; // one guess for each connection
        string? code;
        lock (_lock) { code = _tries > 0 ? _code : null; if (code is not null) _tries--; }
        if (code is null) { EndCode(null); Refuse(c, Gone); return true; }
        if (Pairing.Answer(a, c.Nonce, code) is not { } answer) return false;
        c.PairKey = (answer.key, code);
        lock (_lock) Text(c, Json.Write(new { t = "pair", answer.b }));
        return true;
    }

    private bool FinishPairing(Client c, JsonElement m)
    {
        if (c.PairKey is not { } shared) return false;
        bool alive, right, spent;
        string token;
        lock (_lock)
        {
            alive = _code == shared.code;
            right = alive && Auth.Verify(m.Str("mac"), shared.key, "phone");
            spent = _tries == 0;
            token = _token;
            if (right) _code = null; // so that a second phone cannot use them at the same moment
        }
        if (right)
        {
            var (box, mac) = Pairing.Seal(token, shared.key);
            lock (_lock) Text(c, Json.Write(new { t = "paired", box, mac }));
            CodeChanged?.Invoke(null, default);
            return true;
        }
        if (spent) EndCode(shared.code);
        Refuse(c, alive && !spent ? "숫자가 맞지 않아요. PC에 보이는 숫자를 확인해 주세요." : Gone);
        return true;
    }

    private static async Task<(string?, string, Dictionary<string, string>)> ReadHead(Stream stream, CancellationToken stop)
    {
        var bytes = new byte[MaxHeader];
        int n = 0, end = -1;
        while (end < 0 && n < bytes.Length)
        {
            var got = await stream.ReadAsync(bytes.AsMemory(n), stop);
            if (got == 0) throw new IOException("closed");
            n += got;
            end = bytes.AsSpan(0, n).IndexOf("\r\n\r\n"u8);
        }
        Dictionary<string, string> headers = [];
        if (end < 0) return (null, "", headers);
        var lines = Encoding.UTF8.GetString(bytes, 0, end).Split("\r\n");
        var first = lines[0].Split(' ');
        if (first.Length != 3 || !first[2].StartsWith("HTTP/1.")) return (null, "", headers);
        foreach (var line in lines.Skip(1))
        {
            var colon = line.IndexOf(':');
            if (colon < 1) return (null, "", headers);
            headers[line[..colon].ToLowerInvariant()] = line[(colon + 1)..].Trim();
        }
        return (first[0], first[1].Split('?')[0], headers);
    }

    private static async Task Respond(Stream stream, string status, WebFile? file, CancellationToken stop)
    {
        var body = file?.Body ?? [];
        var head = $"HTTP/1.1 {status}\r\nContent-Type: {file?.Type ?? "text/plain"}\r\nContent-Length: {body.Length}\r\n" +
            "Cache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nReferrer-Policy: no-referrer\r\n" +
            "Content-Security-Policy: default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src 'self' data: blob:; " +
            "connect-src 'self' ws:; base-uri 'none'; frame-ancestors 'none'\r\nConnection: close\r\n\r\n";
        await stream.WriteAsync(Encoding.ASCII.GetBytes(head), stop);
        await stream.WriteAsync(body, stop);
        await stream.FlushAsync(stop);
    }
}

public static class JsonExtensions
{
    public static string? Str(this JsonElement e, string name) =>
        e.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;
    public static bool Flag(this JsonElement e, string name) => e.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.True;
    public static double? Num(this JsonElement e, string name) =>
        e.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.Number && v.TryGetDouble(out var d) && double.IsFinite(d) ? d : null;
}
