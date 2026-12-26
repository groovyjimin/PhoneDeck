using System.Management;
using System.Runtime.InteropServices;

namespace PhoneDeck;

/// <summary>
/// Brightness of all screens, 0 to 1. Laptop screens and most monitors change their backlight.
/// Where neither works, the picture is darkened instead; 1 is then the monitor's own setting.
/// </summary>
sealed partial class ScreenBrightness
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct Physical { public nint Handle; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Name; }
    private delegate bool Each(nint monitor, nint dc, nint rect, nint data);
    [DllImport("user32.dll")] private static extern bool EnumDisplayMonitors(nint dc, nint clip, Each each, nint data);
    [DllImport("user32.dll")] private static extern nint MonitorFromPoint(long point, uint flags);
    [DllImport("dxva2.dll")] private static extern bool GetNumberOfPhysicalMonitorsFromHMONITOR(nint monitor, out uint count);
    [DllImport("dxva2.dll", CharSet = CharSet.Unicode)] private static extern bool GetPhysicalMonitorsFromHMONITOR(nint monitor, uint count, [Out] Physical[] list);
    [DllImport("dxva2.dll")] private static extern bool DestroyPhysicalMonitor(nint handle);
    [DllImport("dxva2.dll")] private static extern bool GetMonitorBrightness(nint handle, out uint min, out uint now, out uint max);
    [DllImport("dxva2.dll")] private static extern bool SetMonitorBrightness(nint handle, uint level);
    [DllImport("user32.dll")] private static extern nint GetDC(nint window);
    [DllImport("user32.dll")] private static extern int ReleaseDC(nint window, nint dc);
    [DllImport("gdi32.dll")] private static extern bool GetDeviceGammaRamp(nint dc, [Out] ushort[] ramp);
    [DllImport("gdi32.dll")] private static extern bool SetDeviceGammaRamp(nint dc, ushort[] ramp);

    private readonly Lock _lock = new();
    private ushort[]? _original;
    private double _dimmed = 1;

    /// <summary>Runs the job for each monitor that answers with a sensible range. True when there was one.</summary>
    private static bool Monitors(bool mainOnly, Func<nint, uint, uint, uint, bool> job)
    {
        List<nint> all = [];
        if (mainOnly) all.Add(MonitorFromPoint(0, 1)); else EnumDisplayMonitors(0, 0, (m, _, _, _) => { all.Add(m); return true; }, 0);
        var any = false;
        foreach (var m in all)
        {
            if (!GetNumberOfPhysicalMonitorsFromHMONITOR(m, out var n) || n == 0) continue;
            var list = new Physical[n];
            if (!GetPhysicalMonitorsFromHMONITOR(m, n, list)) continue;
            foreach (var p in list)
            {
                try { if (GetMonitorBrightness(p.Handle, out var min, out var now, out var max) && max > min && now >= min && now <= max) any |= job(p.Handle, min, now, max); }
                finally { DestroyPhysicalMonitor(p.Handle); }
            }
        }
        return any;
    }

    private static bool Laptop(string type, Action<ManagementObject> job)
    {
        try
        {
            using var search = new ManagementObjectSearcher(@"root\WMI", $"SELECT * FROM {type} WHERE Active=TRUE");
            using var found = search.Get();
            var any = false;
            foreach (ManagementObject o in found) using (o) { job(o); any = true; }
            return any;
        }
        catch (Exception e) when (e is ManagementException or COMException or UnauthorizedAccessException) { return false; }
    }

    public double Get()
    {
        lock (_lock)
        {
            var level = _dimmed;
            // The main screen's, since that is the one the phone shows.
            if (Monitors(true, (_, min, now, max) => { level = (double)(now - min) / (max - min); return true; })) return level;
            Laptop("WmiMonitorBrightness", o => level = Convert.ToDouble(o["CurrentBrightness"]) / 100);
            return level;
        }
    }

    public void Set(double level)
    {
        lock (_lock)
        {
            var done = Monitors(false, (h, min, _, max) => SetMonitorBrightness(h, min + (uint)Math.Round(level * (max - min))));
            done |= Laptop("WmiMonitorBrightnessMethods", o => o.InvokeMethod("WmiSetBrightness", [1u, (byte)Math.Round(level * 100)]));
            if (!done) Darken(level);
        }
    }

    /// <summary>The same sixteenth as on the Mac.</summary>
    public void Step(int direction) => Set(Math.Clamp((Math.Round(Get() * 16) + direction) / 16, 0, 1));

    private void Darken(double level)
    {
        var dc = GetDC(0);
        try
        {
            if (_original is null)
            {
                var ramp = new ushort[768];
                if (!GetDeviceGammaRamp(dc, ramp)) throw new DeckException("이 모니터는 밝기를 조절할 수 없어요");
                _original = ramp;
            }
            // Windows refuses pictures darker than about half.
            var scale = 0.55 + 0.45 * level;
            if (!SetDeviceGammaRamp(dc, [.. _original.Select(v => (ushort)(v * scale))])) throw new DeckException("이 모니터는 밝기를 조절할 수 없어요");
            _dimmed = level;
        }
        finally { ReleaseDC(0, dc); }
    }

    /// <summary>Windows keeps a darkened picture after the app has quit, so it is put back.</summary>
    public void Restore() { lock (_lock) if (_original is not null && _dimmed < 1) try { Darken(1); } catch (DeckException) { } }
}
