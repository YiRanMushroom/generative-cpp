# hidden.ps1 (from native-2's scratch, 2026-12-13): run a command line on a desktop of its own (never shown), so a
# dialog box it opens cannot reach the user's desktop; kill it after $Secs. Prints "exit=N after S s" or "HANG ...".
# -KillUnder: on a timeout, processes whose executable is under this folder are killed too (the package's tools).
param([Parameter(Mandatory)][string]$CommandLine, [string]$Dir = ".", [int]$Secs = 60, [Parameter(Mandatory)][string]$Log,
      [Parameter(Mandatory)][string]$KillUnder)
if (-not ("GcppHidden" -as [type])) {
Add-Type -TypeDefinition @"
using System; using System.Runtime.InteropServices;
public static class GcppHidden {
  [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)] public struct SI {
    public int cb; public string r; public string desk; public string title; public int x,y,w,h,cx,cy,fill,flags; public short show, r2; public IntPtr r3, i, o, e; }
  [StructLayout(LayoutKind.Sequential)] public struct PI { public IntPtr hp, ht; public int pid, tid; }
  [DllImport("user32.dll", CharSet=CharSet.Unicode, SetLastError=true)] public static extern IntPtr CreateDesktopW(string n, IntPtr d, IntPtr m, int f, uint a, IntPtr s);
  [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)] public static extern bool CreateProcessW(string app, string cmd, IntPtr pa, IntPtr ta, bool inh, uint fl, IntPtr env, string dir, ref SI si, out PI pi);
  [DllImport("kernel32.dll")] public static extern uint WaitForSingleObject(IntPtr h, uint ms);
  [DllImport("kernel32.dll")] public static extern bool GetExitCodeProcess(IntPtr h, out uint c);
  [DllImport("kernel32.dll")] public static extern int GetProcessId(IntPtr h);
  public static IntPtr Start(string cmd, string dir) {
    IntPtr d = CreateDesktopW("gcpp-smoke-nodialogs", IntPtr.Zero, IntPtr.Zero, 0, 0x10000000, IntPtr.Zero);
    if (d == IntPtr.Zero) throw new Exception("CreateDesktop " + Marshal.GetLastWin32Error());
    SI si = new SI(); si.cb = Marshal.SizeOf(si); si.desk = "gcpp-smoke-nodialogs";
    PI pi;
    if (!CreateProcessW(null, cmd, IntPtr.Zero, IntPtr.Zero, false, 0x08000000, IntPtr.Zero, dir, ref si, out pi))
      throw new Exception("CreateProcess " + Marshal.GetLastWin32Error());
    return pi.hp;
  }
}
"@
}
Remove-Item "$Log", "$Log.out" -ErrorAction SilentlyContinue
$full = "cmd.exe /d /c `"$CommandLine > `"$Log.out`" 2> `"$Log`"`""
$h = [GcppHidden]::Start($full, (Resolve-Path $Dir).Path)
$t = [Diagnostics.Stopwatch]::StartNew()
if ([GcppHidden]::WaitForSingleObject($h, [uint32]($Secs * 1000)) -ne 0) {
  "HANG after $Secs s (on the hidden desktop)"
  # the whole tree it started (cmd, the compiler or clangd, clang-native-helper), wherever the package is
  $all = Get-CimInstance Win32_Process; $tree = @([GcppHidden]::GetProcessId($h)); $more = $true
  while ($more) { $more = $false; foreach ($q in $all) { if ($tree -contains $q.ParentProcessId -and $tree -notcontains $q.ProcessId) { $tree += $q.ProcessId; $more = $true } } }
  $all | Where-Object { $_.ExecutablePath -like "$KillUnder*" } | ForEach-Object { $tree += $_.ProcessId }
  $tree | Select-Object -Unique | ForEach-Object { Stop-Process -Id $_ -Force -ErrorAction SilentlyContinue }
} else { $c = [uint32]0; [void][GcppHidden]::GetExitCodeProcess($h, [ref]$c); "exit=$c after $([int]$t.Elapsed.TotalSeconds) s" }
