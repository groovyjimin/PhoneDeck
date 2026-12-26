using System.ComponentModel;
using System.Diagnostics;
using System.Drawing;
using System.Reflection;
using System.Windows.Forms;

namespace PhoneDeck;

static class Program
{
    [STAThread]
    static int Main(string[] args)
    {
#if CHECK
        if (args is ["--check", var report]) return SelfCheck.Run(report);
#endif
        using var show = new EventWaitHandle(false, EventResetMode.AutoReset, @"Local\PhoneDeck.Show");
        using var quit = new EventWaitHandle(false, EventResetMode.AutoReset, @"Local\PhoneDeck.Quit");
        using var single = new Mutex(true, @"Local\PhoneDeck", out var first);
        // The installer uses --quit before it replaces files; starting the app twice opens its window.
        if (args.Contains("--quit")) { 
            if (first) return 0;
            quit.Set();
            // Files can be replaced once the other copy is gone.
            try { single.WaitOne(10_000); } catch (AbandonedMutexException) { }
            return 0;
        }
        if (!first) { show.Set(); return 0; }

        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        Application.SetHighDpiMode(HighDpiMode.PerMonitorV2);
        using var ui = new Control();
        _ = ui.Handle; // created here, so that other threads can hand work to this one
        var platform = new WindowsPlatform(ui);
        Host host;
        Updates updates;
        try
        {
            var settings = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "PhoneDeck");
            var me = typeof(Program).Assembly;
            var source = me.GetCustomAttributes<AssemblyMetadataAttribute>().First(a => a.Key == "UpdateSource").Value!;
            var downloads = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "PhoneDeck", "update");
            updates = new Updates(new Uri(source), me.GetName().Version!.ToString(3), downloads, RunInstaller);
            host = new Host(platform, settings, Path.Combine(AppContext.BaseDirectory, "web"), updates: updates);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            MessageBox.Show("설정을 읽거나 저장할 수 없어요.\n" + e.Message, "PhoneDeck", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }

        using var window = new SettingsWindow(host.SettingsUrl);
        using var menu = new ContextMenuStrip();
        var state = new ToolStripMenuItem("연결된 휴대폰 없음") { Enabled = false };
        var update = new ToolStripMenuItem("", null, (_, _) => { window.Open(); _ = updates.Install(); }) { Visible = false };
        menu.Items.AddRange([state, new ToolStripSeparator(), update, new ToolStripMenuItem("PhoneDeck 열기…", null, (_, _) => window.Open()),
            new ToolStripMenuItem("PhoneDeck 종료", null, (_, _) => Application.Exit())]);
        using var tray = new NotifyIcon { Icon = window.Icon, Text = "PhoneDeck", ContextMenuStrip = menu, Visible = true };
        tray.MouseClick += (_, e) => { if (e.Button == MouseButtons.Left) window.Open(); };
        void ShowUpdate()
        {
            var s = updates.Status;
            update.Visible = s.Newest is not null;
            update.Enabled = s.State == "available";
            update.Text = $"새 버전으로 업데이트 ({s.Newest})";
        }
        updates.Changed += () => ui.BeginInvoke(ShowUpdate);
        ShowUpdate();
        host.PhonesChanged += n => ui.BeginInvoke(() =>
        {
            state.Text = n > 0 ? $"휴대폰 {n}대 연결됨" : "연결된 휴대폰 없음";
            tray.Text = n > 0 ? $"PhoneDeck: 휴대폰 {n}대 연결됨" : "PhoneDeck";
        });
        new Thread(() =>
        {
            while (WaitHandle.WaitAny([show, quit]) == 0) ui.BeginInvoke(window.Open);
            ui.BeginInvoke(Application.Exit);
        }) { IsBackground = true }.Start();
        window.Open();
        Application.Run();
        tray.Visible = false;
        host.Close();
        platform.Restore();
        return 0;
    }

    /// <summary>Windows asks for permission here. The installer closes this app, replaces it and starts it again.</summary>
    private static void RunInstaller(string path)
    {
        try
        {
            using var p = Process.Start(new ProcessStartInfo(path, "/S /RESTART") { UseShellExecute = true, Verb = "runas" });
            p?.WaitForExit(180_000);
        }
        catch (Win32Exception e) when (e.NativeErrorCode == 1223) { throw new DeckException("설치를 취소했어요"); }
        catch (Win32Exception) { throw new DeckException("설치 파일을 열지 못했어요"); }
    }
}
