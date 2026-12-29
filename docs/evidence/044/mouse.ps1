# Real mouse on the FMP test window only. Aborts when anything else is in front or under the cursor.
$out='C:\fmp-wt\mouse'; $log='C:\fmp-wt\mouse.log'
Remove-Item $out -Recurse -Force -EA SilentlyContinue; mkdir $out | Out-Null
Remove-Item C:\fmp-wt\mouse.json,C:\fmp-wt\mouse.done,C:\fmp-wt\mouse-state.txt,C:\fmp-wt\rr -Recurse -EA SilentlyContinue
"=== start $(Get-Date -Format s)" | Out-File $log -Encoding ascii
function Say($s) { "$(Get-Date -Format HH:mm:ss.f) $s" | Out-File $log -Append -Encoding ascii }
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System; using System.Runtime.InteropServices;
public class M {
 [StructLayout(LayoutKind.Sequential)] public struct R { public int L,T,R_,B; }
 [StructLayout(LayoutKind.Sequential)] public struct P { public int X,Y; }
 [StructLayout(LayoutKind.Sequential)] public struct CI { public int cb; public int flags; public IntPtr h; public P p; }
 [StructLayout(LayoutKind.Sequential)] public struct LI { public uint cb; public uint t; }
 [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr v);
 [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out R r);
 [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h, out R r);
 [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr h, ref P p);
 [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
 [DllImport("user32.dll")] public static extern void mouse_event(uint f, int x, int y, uint d, IntPtr e);
 [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
 [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
 [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, IntPtr p);
 [DllImport("user32.dll")] public static extern bool AttachThreadInput(uint a, uint b, bool f);
 [DllImport("kernel32.dll")] public static extern uint GetCurrentThreadId();
 [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
 [DllImport("user32.dll")] public static extern bool IsZoomed(IntPtr h);
 [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
 [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr h);
 [DllImport("user32.dll")] public static extern IntPtr WindowFromPoint(P p);
 [DllImport("user32.dll")] public static extern IntPtr GetAncestor(IntPtr h, uint f);
 [DllImport("user32.dll")] public static extern bool GetCursorInfo(ref CI c);
 [DllImport("user32.dll")] public static extern IntPtr LoadCursor(IntPtr h, int id);
 [DllImport("user32.dll")] public static extern bool GetLastInputInfo(ref LI l);
 [DllImport("user32.dll")] public static extern int GetSystemMetrics(int i);
 public static double Idle() { var l = new LI(); l.cb = 8; GetLastInputInfo(ref l); return ((uint)Environment.TickCount - l.t) / 1000.0; }
 public static string Cursor() { var c = new CI(); c.cb = Marshal.SizeOf(c); GetCursorInfo(ref c);
  foreach (var k in new[]{ 32512, 32513, 32644, 32645, 32642, 32643, 32646, 32649 }) if (LoadCursor(IntPtr.Zero, k) == c.h) return k==32512?"arrow":k==32513?"ibeam":k==32644?"left-right":k==32645?"up-down":k==32649?"hand":k==32646?"all":"diagonal";
  return "other"; }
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
}
"@
[M]::SetProcessDpiAwarenessContext([IntPtr](-4)) | Out-Null
$idle=[M]::Idle(); Say "idle ${idle}s"
if ($idle -lt 60) { Say 'someone is using this machine: not started'; '=== done' | Out-File $log -Append -Encoding ascii; exit }
$env:ZZ='mouse'; $exe='C:\fmp-wt\app\build\windows\x64\runner\Debug\fmp.exe'
$p=Start-Process $exe -PassThru -WorkingDirectory (Split-Path $exe) -RedirectStandardOutput "$out\out.txt" -RedirectStandardError "$out\err.txt"; $null=$p.Handle
for ($i=0; $i -lt 90 -and -not (Test-Path C:\fmp-wt\mouse-state.txt) -and -not $p.HasExited; $i++) { Start-Sleep -Milliseconds 500 }
$p.Refresh(); $h=$p.MainWindowHandle
function State { try { $f=[IO.File]::Open('C:\fmp-wt\mouse-state.txt','Open','Read','ReadWrite'); $r=New-Object IO.StreamReader $f; $r.ReadToEnd(); $r.Close() } catch { 'state unreadable' } }
function WinRect { $r=New-Object M+R; [M]::GetWindowRect($h,[ref]$r)|Out-Null; $r }
function RectText { $r=WinRect; "$($r.L),$($r.T) $($r.R_-$r.L)x$($r.B-$r.T) zoomed=$([M]::IsZoomed($h))" }
function ToScreen($x,$y) { $q=New-Object M+P; $q.X=[int]($x*$k); $q.Y=[int]($y*$k); [M]::ClientToScreen($h,[ref]$q)|Out-Null; $q }
function Client { $r=New-Object M+R; [M]::GetClientRect($h,[ref]$r)|Out-Null; $r }
function Guard($q) {
  if ([M]::GetForegroundWindow() -ne $h) { throw 'FMP is not in front' }
  $under=[M]::GetAncestor([M]::WindowFromPoint($q),2)
  if ($under -ne $h) { throw "another window is under $($q.X),$($q.Y)" }
}
$script:at=$null
function Go($q,[int]$steps=8) {
  if ($script:at) { for ($s=1; $s -le $steps; $s++) { [M]::SetCursorPos([int]($at.X+($q.X-$at.X)*$s/$steps),[int]($at.Y+($q.Y-$at.Y)*$s/$steps))|Out-Null; [M]::mouse_event(1,0,0,0,[IntPtr]::Zero); Start-Sleep -Milliseconds 18 } }
  else { [M]::SetCursorPos($q.X,$q.Y)|Out-Null; [M]::mouse_event(1,0,0,0,[IntPtr]::Zero) }
  $script:at=$q
}
function Down { [M]::mouse_event(2,0,0,0,[IntPtr]::Zero) }
function Up { [M]::mouse_event(4,0,0,0,[IntPtr]::Zero) }
function Click($q) { Guard $q; Go $q; Start-Sleep -Milliseconds 120; Guard $q; Down; Start-Sleep -Milliseconds 40; Up }
function DragBy($q,$dx,$dy) { Guard $q; Go $q; Start-Sleep -Milliseconds 150; Guard $q; Down; $e=New-Object M+P; $e.X=$q.X+$dx; $e.Y=$q.Y+$dy; Go $e 14; Start-Sleep -Milliseconds 200; Up; Start-Sleep -Milliseconds 500 }
function Shot($name) { $r=WinRect; $w=$r.R_-$r.L; $hh=$r.B-$r.T; $b=New-Object Drawing.Bitmap $w,$hh; $g=[Drawing.Graphics]::FromImage($b); $g.CopyFromScreen($r.L,$r.T,0,0,$b.Size); $b.Save("$out\$name.png"); $g.Dispose(); $b.Dispose() }
function Caption($i) { $c=Client; $q=New-Object M+P; $q.X=[int]($c.R_-(3-$i-0.5)*46*$k); $q.Y=[int](16*$k); [M]::ClientToScreen($h,[ref]$q)|Out-Null; $q }
function Strip { $c=Client; ToScreen ($c.R_/$k-(3*46)-$stripFromCaption) 16 }
try {
  if (-not $h) { throw 'no window' }
  Say "raised=$([M]::Raise($h))"; Start-Sleep -Milliseconds 700
  $k=[M]::GetDpiForWindow($h)/96.0; $j=Get-Content C:\fmp-wt\mouse.json -Raw -Encoding UTF8 | ConvertFrom-Json
  Say "scale $k window $(RectText)"
  $j | ConvertTo-Json -Depth 6 -Compress | Out-File $log -Append -Encoding utf8
  # widest gap between the bar's buttons, right of the title
  $best=$null; for ($i=0; $i -lt $j.inBar.Count-1; $i++) { $gap=$j.inBar[$i+1][0]-$j.inBar[$i][2]; if (-not $best -or $gap -gt $best[1]) { $best=@(($j.inBar[$i][2]+$gap/2),$gap) } }
  $y=($j.bar[1]+$j.bar[3])/2; Say "blank at x=$($best[0]) gap=$($best[1])"
  $blank=ToScreen $best[0] $y
  Say "A0 $(State)"
  Guard $blank; Go (ToScreen $best[0] ($y-160)); Go $blank; Start-Sleep -Milliseconds 700
  Say "A1 hover cursor=$([M]::Cursor()) $(State)"; Shot 'a1-hover'
  Click $blank; Start-Sleep -Milliseconds 700; $w=$j.bar[2]-$j.bar[0]
  Say "A2 click expect about $([math]::Round(($best[0]-$j.bar[0])/$w,3)) of the track: $(State)"
  $by=[int](-0.18*$w*$k); Guard $blank; Down; $e=New-Object M+P; $e.X=$blank.X+$by; $e.Y=$blank.Y; Go $e 14; Start-Sleep -Milliseconds 400
  Say "A3 dragging cursor=$([M]::Cursor()) $(State)"; Shot 'a3-drag'; Up; Start-Sleep -Milliseconds 700
  Say "A4 released expect about $([math]::Round(($best[0]-$j.bar[0])/$w-0.18,3)): $(State)"
  Go (ToScreen $best[0] ($y-200)); Start-Sleep -Milliseconds 600; Say "A5 left cursor=$([M]::Cursor())"; Shot 'a5-left'
  $stripFromCaption=60
  foreach ($i in 0,2) { $q=Caption $i; Guard $q; Go $q; Start-Sleep -Milliseconds 500; Say "B hover caption $i"; Shot "b1-hover-$i" }
  $q=Caption 1; Guard $q; Go $q; Start-Sleep -Milliseconds 2500; Shot 'b2-snap'; Say "B2 rested on maximize, foreground is fmp: $([M]::GetForegroundWindow() -eq $h)"
  Go (ToScreen $best[0] ($y-200)); Start-Sleep -Milliseconds 1200; [M]::Raise($h)|Out-Null; Start-Sleep -Milliseconds 300
  $before=RectText; Click (Caption 1); Start-Sleep -Milliseconds 900; Say "B3 maximize: $before -> $(RectText) $(State)"; Go (ToScreen $best[0] ($y-200)); Start-Sleep 1; Shot 'b3-maximized'
  Click (Caption 1); Start-Sleep -Milliseconds 900; Say "B4 restore: $(RectText)"; Go (ToScreen $best[0] ($y-200)); Start-Sleep 1; Shot 'b4-restored'
  $before=RectText; DragBy (Strip) 90 60; Say "B5 drag strip by 90,60: $before -> $(RectText)"
  Click (ToScreen $best[0] $y); Start-Sleep -Milliseconds 600; Say "B5b a click after dragging still reaches the app: $(State)"
  $q=Strip; Click $q; Start-Sleep -Milliseconds 60; Down; Start-Sleep -Milliseconds 30; Up; Start-Sleep -Milliseconds 900; Say "B6 double click: $(RectText)"
  $q=Strip; Click $q; Start-Sleep -Milliseconds 60; Down; Start-Sleep -Milliseconds 30; Up; Start-Sleep -Milliseconds 900; Say "B7 double click again: $(RectText)"
  $r=WinRect; $q=New-Object M+P; $q.X=[int]($r.R_-5*$k); $q.Y=[int](($r.T+$r.B)/2); $before=RectText; Go $q; Start-Sleep -Milliseconds 200; $cur=[M]::Cursor(); DragBy $q -120 0; Say "B8 right edge by -120 cursor=${cur}: $before -> $(RectText)"
  $r=WinRect; $q=New-Object M+P; $q.X=[int](($r.L+$r.R_)/2); $q.Y=$r.T+4; $before=RectText; Go $q; Start-Sleep -Milliseconds 200; $cur=[M]::Cursor(); DragBy $q 0 45; Say "B9 top edge by 45 cursor=${cur}: $before -> $(RectText)"
  $r=WinRect; $q=New-Object M+P; $q.X=[int]($r.R_-5*$k); $q.Y=[int]($r.B-5*$k); $before=RectText; Go $q; Start-Sleep -Milliseconds 200; $cur=[M]::Cursor(); DragBy $q -900 -700; $c=Client; Say "B10 corner far in cursor=${cur}: $before -> $(RectText) client=$([math]::Round($c.R_/$k))x$([math]::Round($c.B/$k)) $(State)"; Shot 'b10-smallest'
  [M]::Raise($h)|Out-Null; Click (Caption 0); Start-Sleep -Milliseconds 900; Say "B11 minimize: iconic=$([M]::IsIconic($h)) $(State)"
  Start-Sleep 3; Say "B11b still playing while minimized: $(State)"
  [M]::ShowWindow($h,9)|Out-Null; Start-Sleep -Milliseconds 800; [M]::Raise($h)|Out-Null; Start-Sleep -Milliseconds 400; Say "B12 restored iconic=$([M]::IsIconic($h))"
  Click (Caption 2); $gone=$p.WaitForExit(8000); Say "B13 close: exited=$gone code=$(if($gone){$p.ExitCode})"
} catch { Up; Say "ABORT $($_.Exception.Message) front=$((Get-Process | ? { $_.MainWindowHandle -eq [M]::GetForegroundWindow() }).Name)"; try { Shot 'abort' } catch {} }
'x' | Out-File C:\fmp-wt\mouse.done
if (-not $p.HasExited) { Start-Sleep 3; if (-not $p.HasExited) { $p.Kill(); Say 'killed the test window' } }
[M]::SetCursorPos([int]([M]::GetSystemMetrics(0)/2),[int]([M]::GetSystemMetrics(1)/2))|Out-Null
Copy-Item "$env:TEMP\fmp-real-run\logs\fmp.log" "$out\fmp.log" -EA SilentlyContinue
"=== done $(Get-Date -Format s)" | Out-File $log -Append -Encoding ascii
