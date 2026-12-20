# Builds Wrist Camera Connect for Windows into dist\, ready to copy to any 64-bit PC:
#   dist\Wrist Camera Connect\                 the app, the wqv tool and the Swift runtime
#   dist\WristCameraConnect-<version>-windows-x64.zip
# Usage: scripts\build-windows-app.ps1 [-Configuration release|debug]   (default: release)
# Needs the Swift toolchain for Windows (winget install Swift.Toolchain).
param(
    [ValidateSet('release', 'debug')]
    [string]$Configuration = 'release'
)
$ErrorActionPreference = 'Stop'

$Root = Split-Path $PSScriptRoot -Parent
$Name = 'Wrist Camera Connect'
# The version lives in one place, shared with the Mac build: AppInfo.swift.
$AppInfo = Get-Content (Join-Path $Root 'Sources\WristCameraConnectCore\AppInfo.swift') -Raw
$Version = [regex]::Match($AppInfo, 'static let version = "([^"]+)"').Groups[1].Value
$Build = [regex]::Match($AppInfo, 'static let build = (\d+)').Groups[1].Value

Push-Location $Root
try {
    swift build -c $Configuration --product WristCameraConnect
    if ($LASTEXITCODE -ne 0) { throw 'swift build failed' }
    swift build -c $Configuration --product wqv
    if ($LASTEXITCODE -ne 0) { throw 'swift build failed' }
    $Bin = (swift build -c $Configuration --show-bin-path).Trim()
} finally {
    Pop-Location
}

$Out = Join-Path $Root "dist\$Name"
if (Test-Path $Out) { Remove-Item -Recurse -Force $Out }
New-Item -ItemType Directory -Force $Out | Out-Null
Copy-Item (Join-Path $Bin 'WristCameraConnect.exe') (Join-Path $Out "$Name.exe")
Copy-Item (Join-Path $Bin 'wqv.exe') $Out
Get-ChildItem $Bin -Filter '*.resources' -Directory | Copy-Item -Destination $Out -Recurse

# The Swift runtime (the standard library and Foundation), so Swift needn't be installed.
$SwiftCore = where.exe swiftCore.dll 2>$null | Select-Object -First 1
if (-not $SwiftCore) { throw 'The Swift runtime (swiftCore.dll) is not on PATH.' }
Copy-Item (Join-Path (Split-Path $SwiftCore) '*.dll') $Out

# The Visual C++ runtime, when building from a Visual Studio developer prompt. Most PCs have
# it already; app-local copies are how Microsoft suggests shipping it without an installer.
if ($env:VCToolsRedistDir) {
    $Crt = Get-ChildItem (Join-Path $env:VCToolsRedistDir 'x64') -Filter 'Microsoft.VC*.CRT' -Directory | Select-Object -First 1
    if ($Crt) { Copy-Item (Join-Path $Crt.FullName '*.dll') $Out }
}

Copy-Item (Join-Path $Root 'LICENSE') (Join-Path $Out 'LICENSE.txt')
Copy-Item (Join-Path $Root 'THIRD-PARTY-NOTICES.md') (Join-Path $Out 'THIRD-PARTY-NOTICES.txt')

$Zip = Join-Path $Root "dist\WristCameraConnect-$Version-windows-x64.zip"
if (Test-Path $Zip) { Remove-Item -Force $Zip }
Compress-Archive -Path $Out -DestinationPath $Zip
Write-Host "built: $Out (version $Version, build $Build)"
Write-Host "zip:   $Zip"
