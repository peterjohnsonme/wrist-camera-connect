# Launches the packaged Windows app with the example photo in its library and saves
# a screenshot of its window. Used by CI as a launch check: fails if the app exits
# instead of showing its window.
#
#   pwsh scripts/screenshot-windows-app.ps1 [-OutDir screenshots] [-App <path to the .exe>]
#
# -App defaults to the build in dist\; CI also points it at the installed copy.

param([string]$OutDir = "screenshots", [string]$App = "")
$ErrorActionPreference = "Stop"

$Root = Split-Path -Parent $PSScriptRoot
if (-not $App) { $App = Join-Path $Root "dist\Wrist Camera Connect\Wrist Camera Connect.exe" }
if (-not (Test-Path $App)) { throw "No app at $App. Build it first: scripts/build-windows-app.ps1" }

# One download run holding the example recording from docs/examples.
$Library = Join-Path ([Environment]::GetFolderPath("MyPictures")) "Wrist Camera Connect"
$Run = Join-Path $Library "20261219-120000"
New-Item -ItemType Directory -Force -Path $Run | Out-Null
Copy-Item (Join-Path $Root "docs\examples\atv-record.bin") (Join-Path $Run "dump.bin") -Force

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class Win {
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
    [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr hwnd, int attr, out RECT rect, int size);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hwnd);
}
"@

# If the app dies, run the unpackaged build under the Windows SDK's debugger and print
# where it stopped, so a crash in CI comes with a stack.
function Show-CrashStack {
    $cdb = Join-Path ${env:ProgramFiles(x86)} "Windows Kits\10\Debuggers\x64\cdb.exe"
    if (-not (Test-Path $cdb)) { Write-Host "cdb.exe not found: no stack"; return }
    $bin = (swift build -c release --show-bin-path).Trim()
    $log = Join-Path $OutDir "crash-stack.txt"
    $exe = Join-Path $bin "WristCameraConnect.exe"
    $cdbArgs = "-g -lines -y `"$bin`" -c `".lastevent; .ecxr; kn 40; q`" `"$exe`""
    $debugger = Start-Process -FilePath $cdb -ArgumentList $cdbArgs -PassThru -NoNewWindow -RedirectStandardOutput $log
    if (-not $debugger.WaitForExit(90000)) {
        Stop-Process -Id $debugger.Id -Force
        Get-Process WristCameraConnect -ErrorAction SilentlyContinue | Stop-Process -Force
        Write-Host "The app did not crash under the debugger."
    }
    Get-Content $log | Write-Host
}

$process = Start-Process -FilePath $App -PassThru
try {
    $deadline = (Get-Date).AddSeconds(20)
    while ($process.MainWindowHandle -eq 0 -and (Get-Date) -lt $deadline) {
        if ($process.HasExited) { throw "The app exited on launch with code $($process.ExitCode)" }
        Start-Sleep -Milliseconds 250
        $process.Refresh()
    }
    if ($process.MainWindowHandle -eq 0) { throw "The app showed no window" }
    [void][Win]::SetForegroundWindow($process.MainWindowHandle)
    Start-Sleep -Seconds 2

    # The window's visible frame, without the invisible resize borders.
    $r = New-Object Win+RECT
    [void][Win]::DwmGetWindowAttribute($process.MainWindowHandle, 9, [ref]$r, 16)
    $w = $r.Right - $r.Left; $h = $r.Bottom - $r.Top
    $bitmap = New-Object System.Drawing.Bitmap $w, $h
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    $graphics.CopyFromScreen($r.Left, $r.Top, 0, 0, $bitmap.Size)
    $path = Join-Path $OutDir "wrist-camera-connect-windows.png"
    $bitmap.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
    $graphics.Dispose(); $bitmap.Dispose()
    Write-Host "saved $path ($w x $h)"
    # Also in the log, for readers that can fetch logs but not artifacts.
    Write-Host "::group::Screenshot as base64 PNG"
    Write-Host ("screenshot-png-base64:" + [Convert]::ToBase64String([IO.File]::ReadAllBytes($path)))
    Write-Host "::endgroup::"
} catch {
    Show-CrashStack
    throw
} finally {
    if (-not $process.HasExited) { Stop-Process -Id $process.Id -Force }
}
