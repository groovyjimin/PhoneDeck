using System.Diagnostics;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;

namespace PhoneDeck;

/// <summary>The programs in the Start menu, and icons.</summary>
static class Shell
{
    public const string Apps = @"shell:AppsFolder\";

    [ComImport, Guid("BCC18B79-BA16-442F-80C4-8A59C30C463B"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IImages { [PreserveSig] int GetImage(Size size, int flags, out nint bitmap); }
    [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
    private static extern void SHCreateItemFromParsingName(string path, nint context, in Guid id, [MarshalAs(UnmanagedType.Interface)] out IImages item);
    [DllImport("gdi32.dll")] private static extern bool DeleteObject(nint handle);
    [DllImport("gdi32.dll")] private static extern int GetObjectW(nint handle, int size, out Info info);
    [StructLayout(LayoutKind.Sequential)] private struct Info { public int Type, Width, Height, Stride; public ushort Planes, Bits; public nint Data; }
    [StructLayout(LayoutKind.Sequential)] private struct Header { public int Size, Width, Height; public ushort Planes, Bits; public int Compression, ImageSize, X, Y, Used, Important; }
    [DllImport("gdi32.dll")] private static extern int GetDIBits(nint dc, nint bitmap, uint start, uint lines, byte[] bits, ref Header header, uint usage);
    [DllImport("user32.dll")] private static extern nint GetDC(nint window);
    [DllImport("user32.dll")] private static extern int ReleaseDC(nint window, nint dc);

    /// <summary>The shell's objects expect a thread of this kind.</summary>
    private static T Sta<T>(Func<T> job)
    {
        T? result = default;
        Exception? failure = null;
        var t = new Thread(() => { try { result = job(); } catch (Exception e) { failure = e; } }) { IsBackground = true };
        t.SetApartmentState(ApartmentState.STA);
        t.Start();
        t.Join();
        return failure is null ? result! : throw new InvalidOperationException(failure.Message, failure);
    }

    public static IReadOnlyList<AppEntry> ListApps() => Sta(() =>
    {
        dynamic shell = Activator.CreateInstance(Type.GetTypeFromProgID("Shell.Application")!)!;
        List<AppEntry> apps = [];
        foreach (dynamic item in shell.NameSpace("shell:AppsFolder").Items())
            if ((string)item.Name is { Length: > 0 } name && (string)item.Path is { Length: > 0 } path) apps.Add(new(name, Apps + path));
        return (IReadOnlyList<AppEntry>)[.. apps.DistinctBy(a => a.Path).OrderBy(a => a.Name, StringComparer.CurrentCultureIgnoreCase)];
    });

    public static PickedApp Describe(string path)
    {
        var name = Path.GetFileNameWithoutExtension(path);
        if (path.StartsWith(Apps, StringComparison.OrdinalIgnoreCase)) name = ListApps().FirstOrDefault(a => a.Path == path)?.Name ?? name;
        else if (path.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) && File.Exists(path)
            && FileVersionInfo.GetVersionInfo(path).FileDescription is { } title && title.Trim().Length > 0) name = title.Trim();
        string? icon = null;
        try { icon = Sta(() => "data:image/png;base64," + Convert.ToBase64String(Icon(path))); }
        catch (InvalidOperationException e) { Console.Error.WriteLine(e.Message); } // the button keeps its icon
        return new(name, path, icon);
    }

    private static byte[] Icon(string path)
    {
        SHCreateItemFromParsingName(path, 0, typeof(IImages).GUID, out var item);
        Marshal.ThrowExceptionForHR(item.GetImage(new Size(256, 256), 4, out var handle)); // icon only, no preview
        try
        {
            GetObjectW(handle, Marshal.SizeOf<Info>(), out var info);
            var head = new Header { Size = Marshal.SizeOf<Header>(), Width = info.Width, Height = -info.Height, Planes = 1, Bits = 32 };
            var bits = new byte[info.Width * info.Height * 4];
            var dc = GetDC(0);
            try { if (GetDIBits(dc, handle, 0, (uint)info.Height, bits, ref head, 0) == 0) throw new InvalidOperationException("no pixels"); }
            finally { ReleaseDC(0, dc); }
            // Old icons have no transparency at all, which would make them invisible.
            var solid = true;
            for (var i = 3; i < bits.Length && solid; i += 4) solid = bits[i] == 0;
            using var picture = new Bitmap(info.Width, info.Height, solid ? PixelFormat.Format32bppRgb : PixelFormat.Format32bppPArgb);
            var to = picture.LockBits(new Rectangle(0, 0, info.Width, info.Height), ImageLockMode.WriteOnly, picture.PixelFormat);
            Marshal.Copy(bits, 0, to.Scan0, bits.Length);
            picture.UnlockBits(to);
            using var png = new MemoryStream();
            picture.Save(png, ImageFormat.Png);
            return png.ToArray();
        }
        finally { DeleteObject(handle); }
    }
}
