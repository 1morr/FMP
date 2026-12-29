# System side of a real run on Windows (docs/development.md, real runs): the driver calls
# this from inside the app (_LocalCapture.system). Never moves the cursor. ASCII only.
#   background | foreground            minimize / restore the app window
#   panel                              what Windows shows for the app's media session (SMTC)
#   press <play|pause|toggle|next|previous>, seek <seconds>   through that session
#   key <play|next|previous>           a media key (VK_MEDIA_*)
#   press-key <tab|shift-tab|shift-f10>   a real key press, app raised first
# Prints what it read back; exits non-zero on failure.
param([int]$AppPid, [string]$Action, [string]$Arg = '')
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
Add-Type @"
using System; using System.Runtime.InteropServices;
public class S {
 [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
 [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
 [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
 [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
 [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, IntPtr p);
 [DllImport("user32.dll")] public static extern bool AttachThreadInput(uint a, uint b, bool f);
 [DllImport("kernel32.dll")] public static extern uint GetCurrentThreadId();
 [DllImport("user32.dll")] public static extern uint MapVirtualKey(uint c, uint t);
 [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, IntPtr extra);
 [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr a, int x, int y, int cx, int cy, uint f);
 [DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr h);
 [DllImport("user32.dll")] public static extern void SwitchToThisWindow(IntPtr h, bool alt);
 public static bool Raise(IntPtr h) {
  for (int i = 0; i < 10 && GetForegroundWindow() != h; i++) {
   uint ft = GetWindowThreadProcessId(GetForegroundWindow(), IntPtr.Zero), me = GetCurrentThreadId();
   bool joined = AttachThreadInput(me, ft, true);
   SetWindowPos(h, new IntPtr(-1), 0, 0, 0, 0, 0x43); BringWindowToTop(h); SetForegroundWindow(h);
   if (joined) AttachThreadInput(me, ft, false);
   SetWindowPos(h, new IntPtr(-2), 0, 0, 0, 0, 0x43);
   if (GetForegroundWindow() != h) { SwitchToThisWindow(h, true); System.Threading.Thread.Sleep(200); }
  }
  return GetForegroundWindow() == h;
 }
 // With the scan code: a zero one breaks key combinations.
 public static void Key(byte vk, bool extended, bool up) {
  keybd_event(vk, (byte)MapVirtualKey(vk, 0), (extended ? 1u : 0u) | (up ? 2u : 0u), IntPtr.Zero);
 }
}
"@
$window = (Get-Process -Id $AppPid).MainWindowHandle

function Await($operation, [Type]$type) {
  Add-Type -AssemblyName System.Runtime.WindowsRuntime
  $asTask = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
    $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and
    $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' } | Select-Object -First 1
  $task = $asTask.MakeGenericMethod($type).Invoke($null, @($operation))
  if (-not $task.Wait(10000)) { throw 'Windows did not answer in 10 s' }
  $task.Result
}

function Session {
  $null = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager, Windows.Media.Control, ContentType = WindowsRuntime]
  $managerType = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager]
  $manager = Await ($managerType::RequestAsync()) $managerType
  $mine = @($manager.GetSessions() | Where-Object { $_.SourceAppUserModelId -match 'fmp' })
  if ($mine.Count -ne 1) {
    throw "expected one FMP media session, got $($mine.Count) of: $(($manager.GetSessions() | ForEach-Object { $_.SourceAppUserModelId }) -join ', ')"
  }
  $mine[0]
}

switch ($Action) {
  'background' { [S]::ShowWindow($window, 6) | Out-Null; Start-Sleep -Milliseconds 500; "minimized=$([S]::IsIconic($window))" }
  'foreground' { [S]::ShowWindow($window, 9) | Out-Null; [S]::Raise($window) | Out-Null; Start-Sleep -Milliseconds 500; "minimized=$([S]::IsIconic($window))" }
  'panel' {
    $s = Session
    $propertiesType = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties, Windows.Media.Control, ContentType = WindowsRuntime]
    $m = Await ($s.TryGetMediaPropertiesAsync()) $propertiesType
    $i = $s.GetPlaybackInfo(); $c = $i.Controls; $t = $s.GetTimelineProperties()
    "title=$($m.Title)"; "artist=$($m.Artist)"
    if ($m.Thumbnail) {
      $streamType = [Windows.Storage.Streams.IRandomAccessStreamWithContentType, Windows.Storage.Streams, ContentType = WindowsRuntime]
      try { $r = Await ($m.Thumbnail.OpenReadAsync()) $streamType; "cover=$($r.ContentType) $($r.Size) bytes" } catch { "cover=unreadable: $($_.Exception.Message)" }
    } else { 'cover=none' }
    "status=$($i.PlaybackStatus)"
    "position=$([int]$t.Position.TotalSeconds) end=$([int]$t.EndTime.TotalSeconds) seekable=$([int]$t.MaxSeekTime.TotalSeconds)"
    "play=$($c.IsPlayEnabled) pause=$($c.IsPauseEnabled) previous=$($c.IsPreviousEnabled) next=$($c.IsNextEnabled) seek=$($c.IsPlaybackPositionEnabled)"
  }
  'press' {
    $s = Session
    $sent = switch ($Arg) {
      'play' { $s.TryPlayAsync() } 'pause' { $s.TryPauseAsync() } 'toggle' { $s.TryTogglePlayPauseAsync() }
      'next' { $s.TrySkipNextAsync() } 'previous' { $s.TrySkipPreviousAsync() }
      default { throw "unknown button $Arg" }
    }
    "accepted=$(Await $sent ([bool]))"
  }
  'seek' { "accepted=$(Await ((Session).TryChangePlaybackPositionAsync([long]$Arg * 10000000)) ([bool]))" }
  'key' {
    $vk = switch ($Arg) { 'play' { 0xB3 } 'next' { 0xB0 } 'previous' { 0xB1 } default { throw "unknown media key $Arg" } }
    [S]::Key($vk, $true, $false); [S]::Key($vk, $true, $true); "sent $Arg"
  }
  'press-key' {
    [S]::Raise($window) | Out-Null; Start-Sleep -Milliseconds 300
    if ([S]::GetForegroundWindow() -ne $window) { throw 'the app is not in front; no key sent' }
    $keys = switch ($Arg) { 'tab' { , 0x09 } 'shift-tab' { 0x10, 0x09 } 'shift-f10' { 0x10, 0x79 } default { throw "unknown key $Arg" } }
    foreach ($k in $keys) { [S]::Key($k, $false, $false) }
    [array]::Reverse($keys)
    foreach ($k in $keys) { [S]::Key($k, $false, $true) }
    "sent $Arg"
  }
  default { throw "unknown action $Action" }
}
