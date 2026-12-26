using System.Security.Cryptography;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;

namespace PhoneDeck;

/// <summary>Kind: svg (24x24 drawing body using currentColor), emoji, image (data URL).</summary>
public sealed class DeckIcon
{
    public string Kind { get; set; } = "emoji";
    public string Value { get; set; } = "⭐️";
    public bool Multicolor { get; set; }
}

/// <summary>Kind: none, app, hotkey, url, media. Key is a Windows virtual-key code.</summary>
public sealed class DeckAction
{
    public string Kind { get; set; } = "none";
    public string Value { get; set; } = "";
    public string Label { get; set; } = "";
    public int Key { get; set; }
    public bool Ctrl { get; set; }
    public bool Shift { get; set; }
    public bool Alt { get; set; }
    public bool Win { get; set; }
}

public sealed class DeckButton
{
    public string Id { get; set; } = Guid.NewGuid().ToString();
    public string Title { get; set; } = "";
    public string Color { get; set; } = "#3A3F4B";
    public DeckIcon Icon { get; set; } = new();
    public DeckAction Action { get; set; } = new();
}

public sealed class DeckPage
{
    public string Id { get; set; } = Guid.NewGuid().ToString();
    public string Name { get; set; } = "";
    public List<DeckButton> Buttons { get; set; } = [];
}

/// <summary>The part the settings window edits.</summary>
public sealed class Deck
{
    public int Columns { get; set; } = 3;
    public int Rows { get; set; } = 3;
    public bool ShowTitles { get; set; } = true;
    public List<DeckPage> Pages { get; set; } = [];

    public void Clean()
    {
        Columns = Math.Clamp(Columns, 1, 10);
        Rows = Math.Clamp(Rows, 1, 10);
        foreach (var b in Pages.SelectMany(p => p.Buttons)) b.Color = Colors.Normalize(b.Color) ?? "#3A3F4B";
    }

    public DeckButton? Find(string id) =>
        Pages.SelectMany(p => p.Buttons).FirstOrDefault(b => string.Equals(b.Id, id, StringComparison.OrdinalIgnoreCase));

    public static Deck Starter(Func<string, string> icon)
    {
        DeckButton B(string title, string name, string color, DeckAction action) =>
            new() { Title = title, Color = color, Icon = new() { Kind = "svg", Value = icon(name) }, Action = action };
        static DeckAction Media(string v) => new() { Kind = "media", Value = v };
        static DeckAction Keys(int key, bool ctrl = false, bool shift = false, bool win = false) =>
            new() { Kind = "hotkey", Key = key, Ctrl = ctrl, Shift = shift, Win = win };
        return new Deck
        {
            Pages = [new DeckPage { Name = "기본", Buttons = [
                B("재생/정지", "play", "#D6456B", Media("playPause")),
                B("이전 곡", "rewind-back", "#3A3F4B", Media("previous")),
                B("다음 곡", "rewind-forward", "#3A3F4B", Media("next")),
                B("소리 줄이기", "volume-small", "#2F6FDE", Media("volumeDown")),
                B("소리 키우기", "volume-loud", "#2F6FDE", Media("volumeUp")),
                B("음소거", "volume-cross", "#2F6FDE", Media("mute")),
                B("바탕화면", "monitor", "#3A3F4B", Keys(0x44, win: true)),
                B("YouTube", "videocamera-record", "#C93A32", new() { Kind = "url", Value = "https://www.youtube.com" }),
                B("화면 캡처", "camera", "#1F8A70", Keys(0x53, shift: true, win: true)),
                B("복사", "copy", "#6A4FC4", Keys(0x43, ctrl: true)),
                B("붙여넣기", "clipboard", "#6A4FC4", Keys(0x56, ctrl: true)),
                B("작업 보기", "widget", "#B7791F", Keys(0x09, win: true)),
            ] }],
        };
    }
}

public sealed class Settings
{
    public int Port { get; set; } = 8787;
    public string Token { get; set; } = Auth.RandomHex(32);
    public Deck Deck { get; set; } = new();
    public bool CheckUpdates { get; set; } = true;
}

public static partial class Colors
{
    [GeneratedRegex("^#?([0-9A-Fa-f]{6}|[0-9A-Fa-f]{3})$")] private static partial Regex Hex();

    public static string? Normalize(string? text)
    {
        var m = Hex().Match(text?.Trim() ?? "");
        if (!m.Success) return null;
        var t = m.Groups[1].Value.ToUpperInvariant();
        return "#" + (t.Length == 3 ? string.Concat(t.Select(c => $"{c}{c}")) : t);
    }

    /// <summary>Light keys get black text and icons, as on the Mac.</summary>
    public static bool IsLight(string hex)
    {
        if (Normalize(hex) is not { } n) return false;
        var v = Convert.ToInt32(n[1..], 16);
        static double L(int b) => Math.Pow((b & 255) / 255.0, 2.2);
        return 0.2126 * L(v >> 16) + 0.7152 * L(v >> 8) + 0.0722 * L(v) > 0.45;
    }
}

public static class Json
{
    public static readonly JsonSerializerOptions Options = new(JsonSerializerDefaults.Web)
    {
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
        Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping,
    };
    public static string Write(object o) => JsonSerializer.Serialize(o, Options);
}

public sealed class SettingsFile(string directory)
{
    public string Path { get; } = System.IO.Path.Combine(directory, "config.json");
    private readonly Lock _lock = new();

    /// <summary>An unreadable file is moved aside, never overwritten. The name of the copy is returned.</summary>
    public (Settings, string? backup) Load(Func<string, string> icon)
    {
        Directory.CreateDirectory(directory);
        string? backup = null;
        if (File.Exists(Path))
        {
            try
            {
                var s = JsonSerializer.Deserialize<Settings>(File.ReadAllText(Path), Json.Options);
                if (s is { Token.Length: >= 32 }) { s.Deck.Clean(); return (s, null); }
            }
            catch (JsonException) { }
            backup = $"config-broken-{DateTimeOffset.UtcNow.ToUnixTimeSeconds()}.json";
            File.Move(Path, System.IO.Path.Combine(directory, backup));
        }
        var fresh = new Settings { Deck = Deck.Starter(icon) };
        Save(fresh);
        return (fresh, backup);
    }

    public void Save(Settings s)
    {
        lock (_lock)
        {
            var temp = Path + ".tmp";
            File.WriteAllText(temp, JsonSerializer.Serialize(s, new JsonSerializerOptions(Json.Options) { WriteIndented = true }));
            File.Move(temp, Path, overwrite: true);
        }
    }
}

public static class Auth
{
    public static string RandomHex(int bytes) => Convert.ToHexStringLower(RandomNumberGenerator.GetBytes(bytes));

    public static string Response(string token, string nonce) =>
        Convert.ToHexStringLower(HMACSHA256.HashData(System.Text.Encoding.UTF8.GetBytes(token), System.Text.Encoding.UTF8.GetBytes(nonce)));

    public static bool Verify(string? mac, string token, string nonce) => mac is not null &&
        CryptographicOperations.FixedTimeEquals(System.Text.Encoding.UTF8.GetBytes(mac), System.Text.Encoding.UTF8.GetBytes(Response(token, nonce)));
}
