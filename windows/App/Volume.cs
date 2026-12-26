using System.Runtime.InteropServices;

namespace PhoneDeck;

/// <summary>Volume of the default output device.</summary>
static class Volume
{
    [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] private class Enumerator;

    [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IDevices
    {
        void EnumAudioEndpoints(int flow, int mask, out nint list);
        [PreserveSig] int GetDefaultAudioEndpoint(int flow, int role, out IDevice device);
    }

    [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IDevice { void Activate(in Guid id, int context, nint options, [MarshalAs(UnmanagedType.IUnknown)] out object made); }

    [ComImport, Guid("5CDF2C82-841E-4546-9722-0CF74078229A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface ILevel
    {
        void RegisterControlChangeNotify(nint n);
        void UnregisterControlChangeNotify(nint n);
        void GetChannelCount(out uint n);
        void SetMasterVolumeLevel(float db, nint context);
        void SetMasterVolumeLevelScalar(float level, nint context);
        void GetMasterVolumeLevel(out float db);
        void GetMasterVolumeLevelScalar(out float level);
        void SetChannelVolumeLevel(uint channel, float db, nint context);
        void SetChannelVolumeLevelScalar(uint channel, float level, nint context);
        void GetChannelVolumeLevel(uint channel, out float db);
        void GetChannelVolumeLevelScalar(uint channel, out float level);
        [PreserveSig] int SetMute([MarshalAs(UnmanagedType.Bool)] bool mute, nint context);
        void GetMute([MarshalAs(UnmanagedType.Bool)] out bool mute);
    }

    private static T Use<T>(Func<ILevel, T> job)
    {
        try
        {
            if (((IDevices)new Enumerator()).GetDefaultAudioEndpoint(0, 1, out var device) != 0) throw new DeckException("소리를 내는 장치가 없어요");
            device.Activate(typeof(ILevel).GUID, 23, 0, out var level);
            return job((ILevel)level);
        }
        catch (COMException) { throw new DeckException("음량을 조절하지 못했어요"); }
    }

    public static double Get() => Use(v =>
    {
        v.GetMute(out var mute);
        v.GetMasterVolumeLevelScalar(out var level);
        return mute ? 0.0 : level;
    });

    public static void Set(double to) => Use(v =>
    {
        v.SetMasterVolumeLevelScalar((float)to, 0);
        if (to > 0) v.SetMute(false, 0);
        return true;
    });
}
