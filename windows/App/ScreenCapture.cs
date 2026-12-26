using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;

namespace PhoneDeck;

/// <summary>Captures the main screen as JPEG while a phone is watching. Unchanged pictures are not sent again.</summary>
sealed partial class ScreenCapture
{
    [LibraryImport("user32.dll")] private static partial nint GetDC(nint window);
    [LibraryImport("user32.dll")] private static partial int ReleaseDC(nint window, nint dc);
    [LibraryImport("gdi32.dll")] private static partial int SetStretchBltMode(nint dc, int mode);
    [LibraryImport("gdi32.dll")] [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool StretchBlt(nint to, int x, int y, int w, int h, nint from, int fx, int fy, int fw, int fh, int how);
    [StructLayout(LayoutKind.Sequential)] private struct Cursor { public int Size, Flags; public nint Handle; public int X, Y; }
    [StructLayout(LayoutKind.Sequential)] private struct IconParts { public int IsIcon, X, Y; public nint Mask, Color; }
    [LibraryImport("user32.dll")] [return: MarshalAs(UnmanagedType.Bool)] private static partial bool GetCursorInfo(ref Cursor c);
    [LibraryImport("user32.dll")] [return: MarshalAs(UnmanagedType.Bool)] private static partial bool GetIconInfo(nint icon, out IconParts parts);
    [LibraryImport("user32.dll")] [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool DrawIconEx(nint dc, int x, int y, nint icon, int w, int h, uint step, nint brush, uint flags);
    [LibraryImport("gdi32.dll")] [return: MarshalAs(UnmanagedType.Bool)] private static partial bool DeleteObject(nint handle);

    private static readonly ImageCodecInfo Jpeg = ImageCodecInfo.GetImageEncoders().First(c => c.MimeType == "image/jpeg");
    private CancellationTokenSource? _stop;

    public void Start(Action<byte[]> frame, Action<string> error)
    {
        Stop();
        var stop = _stop = new CancellationTokenSource();
        new Thread(() =>
        {
            try { Run(frame, stop.Token); }
            catch (Exception e) { Console.Error.WriteLine(e); if (!stop.IsCancellationRequested) error("화면을 가져오지 못했어요. 눌러서 다시 시작하세요"); }
        }) { IsBackground = true, Name = "capture" }.Start();
    }

    public void Stop() { _stop?.Cancel(); _stop = null; }

    private static void Run(Action<byte[]> frame, CancellationToken stop)
    {
        byte[] last = [], now = [];
        Bitmap? picture = null;
        using var quality = new EncoderParameters(1);
        quality.Param[0] = new EncoderParameter(Encoder.Quality, 60L);
        try
        {
            while (!stop.IsCancellationRequested)
            {
                var began = Environment.TickCount64;
                var (w, h) = Input.ScreenSize();
                var width = Math.Min(1920, w);
                var height = (int)Math.Round((double)width * h / w);
                if (picture?.Width != width || picture.Height != height)
                {
                    picture?.Dispose();
                    picture = new Bitmap(width, height, PixelFormat.Format32bppRgb);
                    last = [];
                    now = new byte[width * height * 4];
                }
                if (Copy(picture, w, h))
                {
                    var bits = picture.LockBits(new Rectangle(0, 0, width, height), ImageLockMode.ReadOnly, PixelFormat.Format32bppRgb);
                    try { Marshal.Copy(bits.Scan0, now, 0, now.Length); } finally { picture.UnlockBits(bits); }
                    if (!now.AsSpan().SequenceEqual(last))
                    {
                        using var jpeg = new MemoryStream();
                        picture.Save(jpeg, Jpeg, quality);
                        if (stop.IsCancellationRequested) return;
                        frame(jpeg.ToArray());
                        (last, now) = (now, last.Length == now.Length ? last : new byte[now.Length]);
                    }
                }
                // 20 pictures a second at most.
                stop.WaitHandle.WaitOne((int)Math.Max(5, 50 - (Environment.TickCount64 - began)));
            }
        }
        finally { picture?.Dispose(); }
    }

    /// <summary>False while Windows shows a screen that programs may not see, such as the lock screen.</summary>
    private static bool Copy(Bitmap to, int w, int h)
    {
        var screen = GetDC(0);
        if (screen == 0) return false;
        try
        {
            using var g = Graphics.FromImage(to);
            var dc = g.GetHdc();
            try
            {
                SetStretchBltMode(dc, 4); // smooth
                if (!StretchBlt(dc, 0, 0, to.Width, to.Height, screen, 0, 0, w, h, 0x00CC0020)) return false;
                var c = new Cursor { Size = Marshal.SizeOf<Cursor>() };
                if (GetCursorInfo(ref c) && c.Flags == 1 && GetIconInfo(c.Handle, out var parts))
                {
                    DeleteObject(parts.Mask);
                    if (parts.Color != 0) DeleteObject(parts.Color);
                    DrawIconEx(dc, (c.X - parts.X) * to.Width / w, (c.Y - parts.Y) * to.Height / h, c.Handle, 0, 0, 0, 0, 3);
                }
                return true;
            }
            finally { g.ReleaseHdc(dc); }
        }
        finally { ReleaseDC(0, screen); }
    }
}
