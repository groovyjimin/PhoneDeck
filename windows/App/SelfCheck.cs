#if CHECK
using System.Diagnostics;
using System.Windows.Forms;

namespace PhoneDeck;

/// <summary>Tries each Windows call on a real PC. Only in builds made with -p:Check=true.</summary>
static class SelfCheck
{
    [System.Runtime.InteropServices.DllImport("user32.dll")] private static extern nint GetForegroundWindow();
    [System.Runtime.InteropServices.DllImport("user32.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode)] private static extern int GetClassNameW(nint window, System.Text.StringBuilder name, int size);
    [System.Runtime.InteropServices.DllImport("user32.dll")] private static extern int GetWindowThreadProcessId(nint window, out int process);

    private static void Pump(int ms) { var t = Stopwatch.StartNew(); while (t.ElapsedMilliseconds < ms) { Application.DoEvents(); Thread.Sleep(5); } }

    public static int Run(string report)
    {
        List<string> lines = [];
        var failed = 0;
        void Try(string what, Func<string?> job)
        {
            string line;
            try { line = job() is { } bad ? "FAIL  " + what + ": " + bad : "ok    " + what; } catch (Exception e) { line = $"FAIL  {what}: {e.GetType().Name} {e.Message}"; }
            if (line[0] == 'F') failed++;
            lines.Add(line);
        }
        using var ui = new Control();
        _ = ui.Handle;
        var p = new WindowsPlatform(ui);
        var notepad = Path.Combine(Environment.SystemDirectory, "notepad.exe");
        Try("apps", () => p.ListApps() is { Count: > 3 } a && a.All(x => x.Path.StartsWith(Shell.Apps)) ? null : "too few");
        Try("icon of a file", () => p.Describe(notepad) is { Icon.Length: > 500, Name.Length: > 0 } ? null : "none");
        Try("icon of an app", () => p.Describe(p.ListApps()[0].Path) is { Icon.Length: > 500 } ? null : "none");
        Try("screen", () =>
        {
            using var got = new ManualResetEventSlim();
            byte[] first = [];
            string? why = null;
            p.StartCapture(f => { first = f; got.Set(); }, e => { why = e; got.Set(); });
            var ok = got.Wait(5000);
            p.StopCapture();
            return why ?? (ok && first.Length > 1000 && first[0] == 0xFF ? null : "no picture");
        });
        // Test machines often have neither speakers nor a monitor; a message for the user is a right answer there.
        Try("volume", () => { try { p.SetVolume(0.3); return Math.Abs(p.GetVolume() - 0.3) < 0.02 ? null : "did not change"; } catch (DeckException e) { lines.Add("      " + e.Message); return null; } });
        Try("brightness", () => { try { p.SetBrightness(0.6); var v = p.GetBrightness(); p.SetBrightness(1); return Math.Abs(v - 0.6) < 0.03 ? null : "read " + v; } catch (DeckException e) { lines.Add("      " + e.Message); return null; } });
        Try("what is playing", () =>
        {
            // Two stand-ins that Windows lists in its media controls like any player; no sound is needed for that.
            (Windows.Media.Playback.MediaPlayer, string)[] players = [(new(), "One"), (new(), "Two")];
            foreach (var (player, name) in players)
            {
                player.CommandManager.IsEnabled = false;
                var c = player.SystemMediaTransportControls;
                c.IsEnabled = c.IsPlayEnabled = c.IsPauseEnabled = true;
                c.DisplayUpdater.Type = Windows.Media.MediaPlaybackType.Music;
                c.DisplayUpdater.MusicProperties.Title = name;
                c.DisplayUpdater.Update();
                c.ButtonPressed += (me, e) => me.PlaybackStatus = e.Button == Windows.Media.SystemMediaTransportControlsButton.Pause ? Windows.Media.MediaPlaybackStatus.Paused : Windows.Media.MediaPlaybackStatus.Playing;
                c.PlaybackStatus = Windows.Media.MediaPlaybackStatus.Playing;
            }
            Pump(2000);
            string State()
            {
                var job = Task.Run(p.ListPlaying);
                while (!job.IsCompleted) Pump(20);
                return string.Join(", ", job.Result.OrderBy(x => x.Title).Select(x => $"{x.Title} {(x.Paused ? "paused" : "plays")} {x.CanPause}"));
            }
            void Set(bool on)
            {
                var job = Task.Run(() => p.SetPlaying(p.ListPlaying().First(x => x.Title == "Two"), on));
                while (!job.IsCompleted) Pump(20);
                job.GetAwaiter().GetResult();
                Pump(1000);
            }
            var before = State(); lines.Add("      " + before);
            Set(false); var off = State(); lines.Add("      " + off);
            Set(true); var again = State(); lines.Add("      " + again);
            foreach (var (player, _) in players) player.Dispose();
            return before == "One plays True, Two plays True" && off == "One plays True, Two paused True" && again == before ? null : "see above";
        });
        Try("typing, click and field", () =>
        {
            using var form = new Form { Text = "check", TopMost = true, Left = 100, Top = 100, Width = 500, Height = 300, StartPosition = FormStartPosition.Manual };
            var box = new TextBox { Left = 20, Top = 20, Width = 400 };
            form.Controls.Add(box);
            form.Show();
            void Wait(int ms) { var t = Stopwatch.StartNew(); while (t.ElapsedMilliseconds < ms) { Application.DoEvents(); Thread.Sleep(5); } }
            Wait(500);
            var at = box.PointToScreen(new(200, box.Height / 2));
            var (w, h) = Input.ScreenSize();
            double x = (double)at.X / w, y = (double)at.Y / h;
            p.Click(x, y, false, 1);
            Wait(300);
            var ask = Task.Run(() => (p.IsFieldAt(x, y), p.FocusIsField(), p.IsFieldAt(0.99, 0.5)));
            while (!ask.IsCompleted) Wait(10);
            p.Type(0, "한글 abc!");
            Wait(200);
            p.Type(1, "?");
            Wait(200);
            var typed = box.Text;
            p.Hotkey(new() { Kind = "hotkey", Key = 'A', Ctrl = true });
            Wait(200);
            return typed != "한글 abc?" ? "typed " + typed : box.SelectedText != typed ? "Ctrl+A did nothing"
                : ask.Result is (true, true, false) ? null : "fields " + ask.Result;
        });
        Try("scroll", () =>
        {
            using var form = new Form { TopMost = true, Left = 100, Top = 100, Width = 500, Height = 300, StartPosition = FormStartPosition.Manual };
            var box = new ListBox { Dock = DockStyle.Fill };
            for (var i = 0; i < 300; i++) box.Items.Add(i);
            form.Controls.Add(box);
            form.Show();
            Pump(500);
            var (w, h) = Input.ScreenSize();
            double x = 300.0 / w, y = 250.0 / h;
            p.Click(x, y, false, 1);
            Pump(200);
            p.Scroll(x, y, 0, -0.4); // the finger moves up, so the list goes on
            Pump(500);
            var down = box.TopIndex;
            p.Scroll(x, y, 0, 0.4);
            Pump(500);
            lines.Add($"      list went to {down}, then {box.TopIndex}");
            return down > 0 && box.TopIndex < down ? null : "did not move";
        });
        // What is in front and what the screen shows, after each way of opening the task view.
        void Look(string name)
        {
            foreach (var ms in new[] { 700, 2500 })
            {
                Pump(ms);
                var c = new System.Text.StringBuilder(200);
                var front = GetForegroundWindow();
                GetClassNameW(front, c, 200);
                GetWindowThreadProcessId(front, out var id);
                string who; try { who = Process.GetProcessById(id).ProcessName; } catch (ArgumentException) { who = "?"; }
                lines.Add($"      {name} +{ms}: {c} ({who})");
                using var got = new ManualResetEventSlim();
                p.StartCapture(f => { if (got.IsSet) return; File.WriteAllBytes(Path.Combine(Path.GetDirectoryName(report)!, $"look-{name}-{ms}.jpg"), f); got.Set(); }, _ => got.Set());
                got.Wait(5000);
                p.StopCapture();
            }
        }
        using (var some = Process.Start(notepad))
        {
            Pump(2500);
            Look("before");
            p.Hotkey(new() { Kind = "hotkey", Key = 9, Win = true });
            Look("win-tab");
            Input.Tap(0x1B);
            Pump(800);
            p.Hotkey(new() { Kind = "hotkey", Key = 'D', Win = true });
            Look("win-d");
            p.Hotkey(new() { Kind = "hotkey", Key = 9, Win = true });
            Look("win-d-then-tab");
            Pump(3000);
            Look("and-later");
            Input.Tap(0x1B);
            Pump(800);
            p.Hotkey(new() { Kind = "hotkey", Key = 'E', Win = true });
            Look("win-e");
            some.Kill();
        }
        lines.Add(failed == 0 ? "all passed" : failed + " failed");
        File.WriteAllLines(report, lines);
        return failed;
    }
}
#endif
