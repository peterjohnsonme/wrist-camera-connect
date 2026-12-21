# Builds Wrist Camera Connect for Windows into dist\, ready to copy to any 64-bit PC:
#   dist\Wrist Camera Connect\                 the app, the wqv tool, the runtimes and their licences
#   dist\WristCameraConnect-<version>-windows-x64.zip
#   dist\WristCameraConnect-<version>-windows-x64-setup.exe   with -Installer
# Usage: scripts\build-windows-app.ps1 [-Configuration release|debug] [-Installer]
# Needs the Swift toolchain for Windows (winget install Swift.Toolchain), and for -Installer,
# Inno Setup 6 (winget install JRSoftware.InnoSetup).
param(
    [ValidateSet('release', 'debug')]
    [string]$Configuration = 'release',
    [switch]$Installer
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
# Foundation's networking and XML libraries are left out: the apps don't use them, and they
# would bring more third-party code (curl, libxml2) to ship and give notices for.
$SwiftCore = where.exe swiftCore.dll 2>$null | Select-Object -First 1
if (-not $SwiftCore) { throw 'The Swift runtime (swiftCore.dll) is not on PATH.' }
Get-ChildItem (Split-Path $SwiftCore) -Filter '*.dll' |
    Where-Object { $_.Name -notin @('FoundationNetworking.dll', 'FoundationXML.dll') } |
    Copy-Item -Destination $Out

# The Visual C++ runtime that Swift's DLLs use. Most PCs have it already; app-local copies
# are how Microsoft suggests shipping it without running its own installer.
$Redist = $env:VCToolsRedistDir
if (-not $Redist) {
    $VsWhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (Test-Path $VsWhere) {
        $Vs = & $VsWhere -latest -products * -property installationPath
        if ($Vs) {
            $Redist = Get-ChildItem (Join-Path $Vs 'VC\Redist\MSVC') -Directory -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -match '^\d' } | Sort-Object { [version]$_.Name } | Select-Object -Last 1 -ExpandProperty FullName
        }
    }
}
$Crt = if ($Redist) { Get-ChildItem (Join-Path $Redist 'x64') -Filter 'Microsoft.VC*.CRT' -Directory -ErrorAction SilentlyContinue | Select-Object -First 1 }
if ($Crt) { Copy-Item (Join-Path $Crt.FullName '*.dll') $Out } else { Write-Warning 'Visual C++ runtime not found: not bundled.' }

Copy-Item (Join-Path $Root 'LICENSE') (Join-Path $Out 'LICENSE.txt')
Copy-Item (Join-Path $Root 'THIRD-PARTY-NOTICES.md') (Join-Path $Out 'THIRD-PARTY-NOTICES.txt')
# The licences of the runtimes shipped beside the app: Swift's (Apache 2.0) and ICU's (Unicode).
New-Item -ItemType Directory -Force (Join-Path $Out 'licenses') | Out-Null
Copy-Item (Join-Path $Root 'packaging\windows\licenses\*.txt') (Join-Path $Out 'licenses')

$Zip = Join-Path $Root "dist\WristCameraConnect-$Version-windows-x64.zip"
if (Test-Path $Zip) { Remove-Item -Force $Zip }
Compress-Archive -Path $Out -DestinationPath $Zip
Write-Host "built: $Out (version $Version, build $Build)"
Write-Host "zip:   $Zip"

if ($Installer) {
    $Iscc = (Get-Command ISCC.exe -ErrorAction SilentlyContinue).Source
    if (-not $Iscc) {
        $Iscc = @("${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe", "$env:ProgramFiles\Inno Setup 6\ISCC.exe",
                  "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
    }
    if (-not $Iscc) { throw 'Inno Setup 6 is not installed (winget install JRSoftware.InnoSetup).' }
    & $Iscc /Q "/DAppVersion=$Version" "/DSourceDir=$Out" "/DOutputDir=$(Join-Path $Root 'dist')" `
        (Join-Path $Root 'packaging\windows\installer.iss')
    if ($LASTEXITCODE -ne 0) { throw 'Inno Setup failed' }
    Write-Host "setup: $(Join-Path $Root "dist\WristCameraConnect-$Version-windows-x64-setup.exe")"
}
