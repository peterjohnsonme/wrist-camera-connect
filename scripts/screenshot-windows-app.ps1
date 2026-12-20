# Launches the packaged Windows app with the example photo in its library and saves
# screenshots of the main window and the download window. Used by CI as a launch check:
# fails if the app exits instead of showing its window.
#
#   pwsh scripts/screenshot-windows-app.ps1 [-OutDir screenshots]

param([string]$OutDir = "screenshots")
$ErrorActionPreference = "Stop"

$Root = Split-Path -Parent $PSScriptRoot
$App = Join-Path $Root "dist\Wrist Camera Connect\Wrist Camera Connect.exe"
if (-not (Test-Path $App)) { throw "Build the app first: scripts/build-windows-app.ps1" }

# One download run holding the example recording from docs/examples.
$Library = Join-Path ([Environment]::GetFolderPath("MyPictures")) "Wrist Camera Connect"
$Run = Join-Path $Library "20261219-120000"
New-Item -ItemType Directory -Force -Path $Run | Out-Null
Copy-Item (Join-Path $Root "docs\examples\atv-record.bin") (Join-Path $Run "dump.bin") -Force

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
Add-Type -AssemblyName System.Windows.Forms, System.Drawing

function Save-Screen([string]$Name) {
    $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bitmap = New-Object System.Drawing.Bitmap $bounds.Width, $bounds.Height
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    $graphics.CopyFromScreen($bounds.Location, [System.Drawing.Point]::Empty, $bounds.Size)
    $path = Join-Path $OutDir $Name
    $bitmap.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
    $graphics.Dispose(); $bitmap.Dispose()
    Write-Host "saved $path"
}

$process = Start-Process -FilePath $App -PassThru
try {
    Start-Sleep -Seconds 6
    if ($process.HasExited) { throw "The app exited on launch with code $($process.ExitCode)" }
    $shell = New-Object -ComObject WScript.Shell
    [void]$shell.AppActivate($process.Id)
    Start-Sleep -Seconds 1
    Save-Screen "1-main-window.png"

    [System.Windows.Forms.SendKeys]::SendWait("^d")   # File > Download from Watch
    Start-Sleep -Seconds 3
    if ($process.HasExited) { throw "The app exited opening the download window, code $($process.ExitCode)" }
    Save-Screen "2-download-window.png"
} finally {
    if (-not $process.HasExited) { Stop-Process -Id $process.Id -Force }
}
