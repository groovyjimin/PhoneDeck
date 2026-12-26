using System.Diagnostics;
using System.Drawing;
using System.Windows.Forms;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;

namespace PhoneDeck;

/// <summary>Shows the settings page, which only this PC can open. Closing hides it; the deck keeps working from the tray.</summary>
sealed class SettingsWindow : Form
{
    private readonly string _url;
    private WebView2? _web;
    private bool _browser;

    public SettingsWindow(string url)
    {
        _url = url;
        Text = "PhoneDeck";
        Icon = Icon.ExtractAssociatedIcon(Environment.ProcessPath!)!;
        AutoScaleMode = AutoScaleMode.Dpi;
        AutoScaleDimensions = new SizeF(96, 96);
        ClientSize = new Size(1020, 700);
        MinimumSize = new Size(820, 540);
        StartPosition = FormStartPosition.CenterScreen;
    }

    public async void Open()
    {
        if (_browser) { InBrowser(); return; }
        Show();
        if (WindowState == FormWindowState.Minimized) WindowState = FormWindowState.Normal;
        Activate();
        if (_web is not null) return;
        _web = new WebView2 { Dock = DockStyle.Fill };
        Controls.Add(_web);
        try
        {
            var data = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "PhoneDeck", "WebView2");
            await _web.EnsureCoreWebView2Async(await CoreWebView2Environment.CreateAsync(null, data));
            var core = _web.CoreWebView2;
            core.Settings.AreDevToolsEnabled = false;
            core.Settings.AreBrowserAcceleratorKeysEnabled = false; // so that Ctrl+P and the like can be recorded
            core.Settings.IsStatusBarEnabled = false;
            var home = new Uri(_url).GetLeftPart(UriPartial.Authority) + "/";
            core.NavigationStarting += (_, e) => e.Cancel = !e.Uri.StartsWith(home, StringComparison.Ordinal);
            core.NewWindowRequested += (_, e) => e.Handled = true;
            core.Navigate(_url);
        }
        catch (Exception e)
        {
            // Older Windows 10 may lack the WebView2 runtime; the page works in any browser too.
            Console.Error.WriteLine(e);
            _browser = true;
            Hide();
            InBrowser();
        }
    }

    private void InBrowser() => Process.Start(new ProcessStartInfo(_url) { UseShellExecute = true })?.Dispose();

    protected override void OnFormClosing(FormClosingEventArgs e)
    {
        if (e.CloseReason == CloseReason.UserClosing) { e.Cancel = true; Hide(); }
        base.OnFormClosing(e);
    }
}
