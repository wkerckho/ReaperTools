# Runs the tests in a throwaway Reaper instance (own config folder; yours is untouched), without
# any dialog: silent "Dummy Audio" device, your license, and no save prompt on exit.
# Exit code 0 = everything passed.
param([string]$Reaper = "$env:USERPROFILE\scoop\apps\reaper\current\reaper.exe",
      [switch]$Update,        # record new snapshots for the real takes (listen first!)
      [string]$Break = "",    # switch a fix off (landing, scrape, release, ending) to test the tests
      [int]$TimeoutSec = 240,
      [string]$License = "$env:APPDATA\REAPER\reaper-license.rk")
$ErrorActionPreference = 'Stop'
$work = Join-Path ([IO.Path]::GetTempPath()) "diq_test"
# a fresh config every run, so that nothing left over from an earlier run can matter
Remove-Item "$work\cfg" -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force "$work\cfg" | Out-Null
python "$PSScriptRoot\make_di.py" $work
# mode=4 is "Dummy Audio": no hardware is opened and Reaper does not ask which device to use
# and empty plugin folders: no scan at startup, and no plugin that could open a dialog
New-Item -ItemType Directory -Force "$work\noplugins" | Out-Null
# your plugin scan cache, so that installed plugins count as scanned and none is loaded at startup
Copy-Item "$env:APPDATA\REAPER\reaper-vstplugins64.ini" "$work\cfg" -ErrorAction SilentlyContinue
Set-Content "$work\cfg\reaper.ini" "[reaper]`nverchk=0`naudiocloseinactive=1`nvstpath64=$work\noplugins`nclap_path_win64=$work\noplugins`n[audioconfig]`nmode=4`ndummy_srate=48000`ndummy_blocksize=512"
$env:DIQ_TEST_DIR = $work -replace '\\', '/'
$env:DIQ_UPDATE = if ($Update) { "1" } else { "" }
$env:DIQ_BREAK = $Break

# titles of the process's windows, to explain a hang
if (-not ('DiqWin' -as [type])) {
  Add-Type @"
using System; using System.Collections.Generic; using System.Runtime.InteropServices; using System.Text;
public static class DiqWin {
  delegate bool Cb(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumWindows(Cb cb, IntPtr l);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  public static List<string> Titles(int pid) {
    var found = new List<string>();
    EnumWindows((h, l) => { uint p; GetWindowThreadProcessId(h, out p);
      if (p == pid && IsWindowVisible(h)) { var s = new StringBuilder(300); GetWindowText(h, s, 300); found.Add(s.ToString()); }
      return true; }, IntPtr.Zero);
    return found;
  }
}
"@
}

# the license is lent to the throwaway config for this run only, and removed again below
$lent = "$work\cfg\reaper-license.rk"
if (Test-Path $License) { Copy-Item $License $lent } else { "No license at $License, running unlicensed." }
try {
# runs one test script in Reaper; it writes $out and quits by itself
function Invoke-Test([string]$script, [string]$out) {
  foreach ($attempt in 1, 2) {
    Remove-Item "$work\$out" -ErrorAction SilentlyContinue
    $p = Start-Process $Reaper -PassThru -ArgumentList "-newinst", "-nosplash", "-cfgfile", "`"$work\cfg\reaper.ini`"", "-new", "`"$PSScriptRoot\$script`""
    if (-not $p.WaitForExit($TimeoutSec * 1000)) {
      Write-Host "Reaper did not exit within $TimeoutSec s. Open windows: $([DiqWin]::Titles($p.Id) -join ' | ')"
      Stop-Process -Id $p.Id
      $p.WaitForExit()
    }
    if (Test-Path "$work\$out") { return }
    if ($attempt -eq 1) { Write-Host "$script never started, trying once more." }
  }
}

Invoke-Test "reaper_test.lua" "result.txt"

# the control window, with your copy of ReaImGui if you have it
$imgui = "$env:APPDATA\REAPER\UserPlugins\reaper_imgui-x64.dll"
Remove-Item "$work\window.txt" -ErrorAction SilentlyContinue
if (Test-Path $imgui) {
  New-Item -ItemType Directory -Force "$work\cfg\UserPlugins", "$work\cfg\Scripts\ReaTeam Extensions\API" | Out-Null
  Copy-Item $imgui "$work\cfg\UserPlugins"
  Copy-Item "$env:APPDATA\REAPER\Scripts\ReaTeam Extensions\API\imgui.lua" "$work\cfg\Scripts\ReaTeam Extensions\API"
  Invoke-Test "window_test.lua" "window.txt"
}
} finally {
  Remove-Item $lent -Force -ErrorAction SilentlyContinue
}
if (-not (Test-Path "$work\result.txt")) { "no result file"; exit 1 }
$result = Get-Content "$work\result.txt"
$result
$failed = $result[-1] -ne "ALL PASSED"
"== control window"
if (-not (Test-Path $imgui)) { "skipped: ReaImGui is not installed" }
elseif (-not (Test-Path "$work\window.txt")) { "no result file"; $failed = $true }
else {
  $window = Get-Content "$work\window.txt"
  $window
  if ($window[-1] -ne "ALL PASSED") { $failed = $true }
}
if ($failed) { exit 1 }
