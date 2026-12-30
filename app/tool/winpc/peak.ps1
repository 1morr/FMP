# Prints the loudest sample one process sends to Windows during -Ms, and the volumes Windows
# itself applies: "peak=<0-1> session=<0-1> system=<0-1>". Reads only, changes nothing.
# Used by integration_test/real_run/volume_run.dart. ASCII only.
param([int]$AppPid, [int]$Ms = 1000)
Add-Type -TypeDefinition @"
using System; using System.Runtime.InteropServices; using System.Threading;
[ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] class DeviceEnumerator { }
[Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IMMDeviceEnumerator { int EnumAudioEndpoints(int f, int m, out IntPtr d); int GetDefaultAudioEndpoint(int f, int r, out IMMDevice d); }
[Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IMMDevice { int Activate(ref Guid id, int c, IntPtr p, [MarshalAs(UnmanagedType.IUnknown)] out object o); }
[Guid("77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAudioSessionManager2 { int A(); int B(); int GetSessionEnumerator(out IAudioSessionEnumerator e); }
[Guid("E2F5BB11-0570-40CA-ACDD-3AA01277DEE8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAudioSessionEnumerator { int GetCount(out int n); int GetSession(int i, [MarshalAs(UnmanagedType.IUnknown)] out object s); }
[Guid("bfb7ff88-7239-4fc9-8fa2-07c950be9c6d"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAudioSessionControl2 { int A(); int B(); int C(); int D(); int E(); int F(); int G(); int H(); int I(); int J(); int K(); int GetProcessId(out uint p); }
[Guid("C02216F6-8C67-4B5B-9D00-D008E73E0064"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAudioMeterInformation { int GetPeakValue(out float p); }
[Guid("87CE5498-68D6-44E5-9215-6DA47EF883D8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface ISimpleAudioVolume { int SetMasterVolume(float v, ref Guid g); int GetMasterVolume(out float v); }
[Guid("5CDF2C82-841E-4546-9722-0CF74078229A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAudioEndpointVolume { int A(); int B(); int C(); int D(); int E(); int F(); int GetMasterVolumeLevelScalar(out float v); }
public static class Peak {
  public static string Read(int pid, int ms) {
    IMMDevice device; object o; IAudioSessionEnumerator all; int n;
    ((IMMDeviceEnumerator)(object)new DeviceEnumerator()).GetDefaultAudioEndpoint(0, 1, out device);
    Guid id = typeof(IAudioEndpointVolume).GUID; device.Activate(ref id, 23, IntPtr.Zero, out o);
    float system; ((IAudioEndpointVolume)o).GetMasterVolumeLevelScalar(out system);
    id = typeof(IAudioSessionManager2).GUID; device.Activate(ref id, 23, IntPtr.Zero, out o);
    ((IAudioSessionManager2)o).GetSessionEnumerator(out all); all.GetCount(out n);
    float peak = -1, session = -1; int end = Environment.TickCount + ms;
    var mine = new System.Collections.Generic.List<object>();
    for (int i = 0; i < n; i++) { object s; uint p; all.GetSession(i, out s); ((IAudioSessionControl2)s).GetProcessId(out p); if (p == pid) mine.Add(s); }
    do { foreach (object s in mine) { float v; ((IAudioMeterInformation)s).GetPeakValue(out v); peak = Math.Max(peak, v); ((ISimpleAudioVolume)s).GetMasterVolume(out v); session = v; } Thread.Sleep(10); } while (Environment.TickCount < end);
    return String.Format(System.Globalization.CultureInfo.InvariantCulture, "peak={0:R} session={1:R} system={2:R}", peak, session, system);
  }
}
"@
[Peak]::Read($AppPid, $Ms)
