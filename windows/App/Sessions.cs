using System.Runtime.InteropServices;
using Windows.Media.Control;

namespace PhoneDeck;

/// <summary>What Windows lists in its own media controls. Each app there can be paused and played by itself.</summary>
static class Sessions
{
    private static T Wait<T>(Windows.Foundation.IAsyncOperation<T> job)
    {
        var task = job.AsTask();
        return task.Wait(3000) ? task.Result : throw new TimeoutException();
    }

    private static bool Is(GlobalSystemMediaTransportControlsSession s, bool playing) => s.GetPlaybackInfo().PlaybackStatus ==
        (playing ? GlobalSystemMediaTransportControlsSessionPlaybackStatus.Playing : GlobalSystemMediaTransportControlsSessionPlaybackStatus.Paused);

    private static List<GlobalSystemMediaTransportControlsSession> Active() =>
        [.. Wait(GlobalSystemMediaTransportControlsSessionManager.RequestAsync()).GetSessions()
            .Where(s => Is(s, true) || Is(s, false))];

    public static IReadOnlyList<Playing> List()
    {
        try
        {
            var sessions = Active();
            if (sessions.Count == 0) return [];
            var apps = Shell.ListApps();
            return [.. sessions.Select(s =>
            {
                var id = s.SourceAppUserModelId;
                var title = "";
                try
                {
                    var about = Wait(s.TryGetMediaPropertiesAsync());
                    title = string.Join(" – ", new[] { about.Title, about.Artist }.Where(x => !string.IsNullOrWhiteSpace(x)));
                }
                catch (Exception e) when (e is COMException or AggregateException or TimeoutException) { } // the app's name is enough
                // Programs without a Start menu identity go by their file name.
                var name = apps.FirstOrDefault(a => a.Path.Equals(Shell.Apps + id, StringComparison.OrdinalIgnoreCase))?.Name
                    ?? (id.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) ? Path.GetFileNameWithoutExtension(id) : id.Split('!', '_')[0]);
                var paused = Is(s, false);
                var can = s.GetPlaybackInfo().Controls;
                return new Playing(id, name, title, paused ? can.IsPlayEnabled : can.IsPauseEnabled, paused);
            })];
        }
        catch (Exception e) when (e is COMException or AggregateException or TimeoutException or InvalidOperationException) { throw new DeckException("재생 중인 것을 확인하지 못했어요"); }
    }

    public static void Set(string app, string title, bool on)
    {
        try
        {
            var all = Active().Where(s => s.SourceAppUserModelId == app).ToList();
            foreach (var s in all.Where(s => Is(s, !on)))
            {
                // One app can have several; the title tells them apart when it is still the same.
                if (all.Count > 1)
                {
                    var about = Wait(s.TryGetMediaPropertiesAsync());
                    if (title != string.Join(" – ", new[] { about.Title, about.Artist }.Where(x => !string.IsNullOrWhiteSpace(x)))) continue;
                }
                if (Wait(on ? s.TryPlayAsync() : s.TryPauseAsync())) return;
            }
        }
        catch (Exception e) when (e is COMException or AggregateException or TimeoutException) { }
        throw new DeckException(on ? "다시 재생하지 못했어요. PC에서 직접 재생해 주세요" : "멈추지 못했어요. 이미 끝났을 수 있어요");
    }
}
