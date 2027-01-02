using System.Diagnostics;
using System.Windows.Automation;
using System.Windows.Forms;

namespace PhoneDeck;

/// <summary>Everything the shared code asks of Windows.</summary>
sealed class WindowsPlatform(Control ui) : IPlatform
{
    private readonly ScreenCapture _capture = new();
    private readonly ScreenBrightness _light = new();

    public void Restore() => _light.Restore();

    public void Launch(string path)
    {
        if (path.Length == 0) throw new DeckException("실행할 앱을 골라 주세요");
        if (path.StartsWith(Shell.Apps, StringComparison.OrdinalIgnoreCase))
        {
            Process.Start(new ProcessStartInfo("explorer.exe", path) { UseShellExecute = false })?.Dispose();
            return;
        }
        if (!File.Exists(path)) throw new DeckException("앱을 찾을 수 없어요");
        try { Process.Start(new ProcessStartInfo(path) { UseShellExecute = true, WorkingDirectory = Path.GetDirectoryName(path) })?.Dispose(); }
        catch (System.ComponentModel.Win32Exception) { throw new DeckException("앱을 열지 못했어요"); }
    }

    public void OpenUrl(string url)
    {
        try { Process.Start(new ProcessStartInfo(url) { UseShellExecute = true })?.Dispose(); }
        catch (System.ComponentModel.Win32Exception) { throw new DeckException("주소를 열 수 없어요"); }
    }

    public void Hotkey(DeckAction keys) => Input.Press(keys);

    public void Media(string key)
    {
        switch (key)
        {
            case "brightnessUp": _light.Step(1); break;
            case "brightnessDown": _light.Step(-1); break;
            default:
                Input.Tap(key switch
                {
                    "mute" => 0xAD, "volumeDown" => 0xAE, "volumeUp" => 0xAF, "next" => 0xB0, "previous" => 0xB1, "playPause" => 0xB3,
                    _ => throw new DeckException("모르는 기능이에요"),
                });
                break;
        }
    }

    public double GetVolume() => Volume.Get();
    public void SetVolume(double level) => Volume.Set(level);
    public double GetBrightness() => _light.Get();
    public void SetBrightness(double level) => _light.Set(level);
    public IReadOnlyList<Playing> ListPlaying() => Sessions.List();
    public void SetPlaying(Playing what, bool on) => Sessions.Set(what.Source, what.Title, on);
    public void Click(double x, double y, bool right, int count) => Input.Click(x, y, right, count);
    public void Scroll(double x, double y, double dx, double dy) => Input.Scroll(x, y, dx, dy);
    public void Type(int delete, string text) => Input.Type(delete, text);

    public bool IsFieldAt(double x, double y)
    {
        var (w, h) = Input.ScreenSize();
        return Ask(() => AutomationElement.FromPoint(new System.Windows.Point(Math.Min(x * w, w - 1), Math.Min(y * h, h - 1))), 4);
    }

    public bool FocusIsField() => Ask(() => AutomationElement.FocusedElement, 1);

    /// <summary>A tap can land on the text or an icon inside the field, so its parents are looked at too.</summary>
    private static bool Ask(Func<AutomationElement?> find, int depth)
    {
        try
        {
            var e = find();
            for (var i = 0; i < depth && e is not null; i++, e = TreeWalker.ControlViewWalker.GetParent(e))
            {
                var type = e.Current.ControlType;
                if (type != ControlType.Edit && type != ControlType.Document && type != ControlType.ComboBox) continue;
                if (!e.Current.IsEnabled) return false;
                if (e.TryGetCurrentPattern(ValuePattern.Pattern, out var p)) return !((ValuePattern)p).Current.IsReadOnly;
                // Web pages are documents without a value; editors are documents that take the keyboard.
                return type == ControlType.Edit || type == ControlType.Document && e.Current.IsKeyboardFocusable && e.Current.ClassName.Contains("Edit");
            }
        }
        catch (Exception e) when (e is ElementNotAvailableException or System.Runtime.InteropServices.COMException or InvalidOperationException or TimeoutException or UnauthorizedAccessException) { }
        return false;
    }

    public IReadOnlyList<AppEntry> ListApps() => Shell.ListApps();

    public string? BrowseApp() => ui.Invoke(() =>
    {
        using var d = new OpenFileDialog { Title = "실행할 앱", Filter = "앱|*.exe;*.lnk|모든 파일|*.*", DereferenceLinks = false };
        return d.ShowDialog(Form.ActiveForm) == DialogResult.OK ? d.FileName : null;
    });

    public PickedApp Describe(string path) => Shell.Describe(path);
    public void StartCapture(Action<byte[]> frame, Action<string> error) => _capture.Start(frame, error);
    public void StopCapture() => _capture.Stop();
}
