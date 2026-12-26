using System.Runtime.InteropServices;

namespace PhoneDeck;

/// <summary>Keyboard and pointer. Windows drops input for programs that run as administrator.</summary>
static partial class Input
{
    [StructLayout(LayoutKind.Sequential)] private struct Mouse { public int X, Y, Data; public uint Flags, Time; public nint Extra; }
    [StructLayout(LayoutKind.Sequential)] private struct Key { public ushort Code, Scan; public uint Flags, Time; public nint Extra; }
    [StructLayout(LayoutKind.Explicit)] private struct Either { [FieldOffset(0)] public Mouse Mouse; [FieldOffset(0)] public Key Key; }
    [StructLayout(LayoutKind.Sequential)] private struct Item { public uint Type; public Either Data; }

    [LibraryImport("user32.dll", SetLastError = true)] private static partial uint SendInput(uint count, Item[] items, int size);
    [LibraryImport("user32.dll", EntryPoint = "MapVirtualKeyW")] private static partial uint MapVirtualKey(uint code, uint kind);
    [LibraryImport("user32.dll")] private static partial int GetSystemMetrics(int index);
    [LibraryImport("user32.dll")] private static partial uint GetDpiForSystem();
    [LibraryImport("user32.dll")] [return: MarshalAs(UnmanagedType.Bool)] private static partial bool LockWorkStation();

    private const uint Extended = 1, Up = 2, Unicode = 4;
    // Keys that share a scan code with the number pad, and the Windows, media and Print Screen keys.
    private static bool IsExtended(int k) => k is >= 0x21 and <= 0x28 or 0x2C or 0x2D or 0x2E or 0x5B or >= 0xAD and <= 0xB3;

    public static (int width, int height) ScreenSize() => (GetSystemMetrics(0), GetSystemMetrics(1));

    private static Item Make(int key, bool up) => new()
    {
        Type = 1,
        Data = new() { Key = new() { Code = (ushort)key, Scan = (ushort)MapVirtualKey((uint)key, 0), Flags = (IsExtended(key) ? Extended : 0) | (up ? Up : 0) } },
    };

    private static void Send(List<Item> items)
    {
        // Long text goes in pieces, because the queue of the receiving program is limited.
        foreach (var part in items.Chunk(200))
        {
            if (SendInput((uint)part.Length, part, Marshal.SizeOf<Item>()) != part.Length) throw new DeckException("지금은 입력할 수 없는 화면이에요");
            if (items.Count > part.Length) Thread.Sleep(10);
        }
    }

    public static void Tap(int key) => Send([Make(key, false), Make(key, true)]);

    public static void Press(DeckAction a)
    {
        if (a.Key is <= 0 or > 254) throw new DeckException("단축키를 정해 주세요");
        // Windows does not accept this one from programs.
        if (a is { Win: true, Key: 0x4C, Ctrl: false, Alt: false, Shift: false }) { LockWorkStation(); return; }
        List<int> held = [];
        if (a.Ctrl) held.Add(0x11);
        if (a.Alt) held.Add(0x12);
        if (a.Shift) held.Add(0x10);
        if (a.Win) held.Add(0x5B);
        List<Item> items = [.. held.Select(k => Make(k, false)), Make(a.Key, false), Make(a.Key, true)];
        held.Reverse();
        items.AddRange(held.Select(k => Make(k, true)));
        Send(items);
    }

    /// <summary>Types characters directly, so the result does not depend on the Korean/English state.</summary>
    public static void Type(int delete, string text)
    {
        List<Item> items = [];
        for (var i = 0; i < delete; i++) { items.Add(Make(8, false)); items.Add(Make(8, true)); }
        foreach (var c in text)
        {
            if (c is '\n' or '\t') { var k = c == '\n' ? 13 : 9; items.Add(Make(k, false)); items.Add(Make(k, true)); continue; }
            foreach (var up in new[] { false, true })
                items.Add(new() { Type = 1, Data = new() { Key = new() { Scan = c, Flags = Unicode | (up ? Up : 0) } } });
        }
        if (items.Count > 0) Send(items);
    }

    private static Item Point(uint flags, int data = 0) => new() { Data = new() { Mouse = new() { Flags = flags, Data = data } } };

    private static Item Move(double x, double y)
    {
        // 0 to 65535 covers the main screen; half a pixel in, so that rounding hits the intended one.
        var (w, h) = ScreenSize();
        static int At(double v, int size) => (int)((Math.Min(Math.Floor(v * size), size - 1) + 0.5) * 65536 / size);
        return new() { Data = new() { Mouse = new() { X = At(x, w), Y = At(y, h), Flags = 0x8001 } } };
    }

    public static void Click(double x, double y, bool right, int count)
    {
        // Windows counts clicks itself; the phone sends one message for each tap.
        List<Item> items = [Move(x, y), Point(right ? 8u : 2u), Point(right ? 16u : 4u)];
        Send(items);
    }

    private static double _restX, _restY;

    public static void Scroll(double x, double y, double dx, double dy)
    {
        // One notch (120) moves about 100 pixels at normal scaling. What is left over counts next time.
        var (w, h) = ScreenSize();
        var notch = 120 / (100 * GetDpiForSystem() / 96.0);
        _restY += dy * h * notch;
        _restX -= dx * w * notch;
        int ny = (int)_restY, nx = (int)_restX;
        _restY -= ny;
        _restX -= nx;
        List<Item> items = [Move(x, y)];
        if (ny != 0) items.Add(Point(0x800, ny));
        if (nx != 0) items.Add(Point(0x1000, nx));
        Send(items);
    }
}
