using System.Drawing;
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
        if (args.Contains("--quit")) { if (!first) quit.Set(); return 0; }
        if (!first) { show.Set(); return 0; }

        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        Application.SetHighDpiMode(HighDpiMode.PerMonitorV2);
        using var ui = new Control();
        _ = ui.Handle; // created here, so that other threads can hand work to this one
        var platform = new WindowsPlatform(ui);
        Host host;
        try
        {
            var settings = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "PhoneDeck");
            host = new Host(platform, settings, Path.Combine(AppContext.BaseDirectory, "web"));
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            MessageBox.Show("설정을 읽거나 저장할 수 없어요.\n" + e.Message, "PhoneDeck", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }

        using var window = new SettingsWindow(host.SettingsUrl);
        using var menu = new ContextMenuStrip();
        var state = new ToolStripMenuItem("연결된 휴대폰 없음") { Enabled = false };
        menu.Items.AddRange([state, new ToolStripSeparator(), new ToolStripMenuItem("PhoneDeck 열기…", null, (_, _) => window.Open()),
            new ToolStripMenuItem("PhoneDeck 종료", null, (_, _) => Application.Exit())]);
        using var tray = new NotifyIcon { Icon = window.Icon, Text = "PhoneDeck", ContextMenuStrip = menu, Visible = true };
        tray.MouseClick += (_, e) => { if (e.Button == MouseButtons.Left) window.Open(); };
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
}
