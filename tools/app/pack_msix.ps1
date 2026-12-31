# Packs the Microsoft Store MSIX package: dist/release/rehlsw-VERSION-win-x64.msix
# Stages a clean Windows Release bundle (without .pdb or data/user), writes .packaged (package=msstore),
# renders packaging/windows/msix/AppxManifest.xml with @VERSION@, copies Assets/, generates resources.pri
# for Assets/ when MakePri.exe is available, and packs with MakeAppx.exe.
# Usage: tools/app/pack_msix.ps1 [-Build] [-Release DIR] [-MakeAppx PATH]
param(
    [switch]$Build,
    [string]$Release = '',
    [string]$MakeAppx = ''
)
$ErrorActionPreference = 'Stop'

function Get-BuildTime([string]$dir) {
    if (-not (Test-Path -LiteralPath (Join-Path $dir 'rehlsw.exe'))) { return $null }
    $files = @('rehlsw.exe', 'data\app.so') | ForEach-Object { Join-Path $dir $_ } | Where-Object { Test-Path -LiteralPath $_ }
    return ($files | ForEach-Object { (Get-Item -LiteralPath $_).LastWriteTimeUtc } | Sort-Object -Descending | Select-Object -First 1)
}

function Find-MakeAppx([string]$explicit) {
    if ($explicit) {
        if (-not (Test-Path -LiteralPath $explicit)) { throw "MakeAppx.exe not found at $explicit" }
        return (Resolve-Path -LiteralPath $explicit).Path
    }
    $onPath = Get-Command makeappx.exe -ErrorAction SilentlyContinue
    if ($onPath) { return $onPath.Source }
    $kitsRoot = "${env:ProgramFiles(x86)}\Windows Kits\10\bin"
    if (Test-Path -LiteralPath $kitsRoot) {
        $found = Get-ChildItem -LiteralPath $kitsRoot -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' } |
            Sort-Object { [version]$_.Name } -Descending |
            ForEach-Object { Join-Path $_.FullName 'x64\makeappx.exe' } |
            Where-Object { Test-Path -LiteralPath $_ } |
            Select-Object -First 1
        if ($found) { return $found }
    }
    throw 'MakeAppx.exe not found (install Windows 10/11 SDK or pass -MakeAppx)'
}

$temp = $null
$code = 1
try {
    $root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    $versionDart = Get-Content -Raw (Join-Path $root 'app\lib\core\version.dart')
    if ($versionDart -notmatch "appVersion = '([0-9]+\.[0-9]+\.[0-9]+)'") { throw 'no appVersion in app/lib/core/version.dart' }
    $version = $Matches[1]

    $out = Join-Path $root 'dist\release'
    $msixName = "rehlsw-$version-win-x64.msix"
    $msixPath = Join-Path $out $msixName
    if (-not $Release) {
        $Release = Join-Path $root 'app\build\windows\x64\runner\Release'
    }

    $makeAppxPath = Find-MakeAppx $MakeAppx
    $makePriPath = Join-Path (Split-Path -Parent $makeAppxPath) 'makepri.exe'
    $manifestTemplate = Join-Path $root 'packaging\windows\msix\AppxManifest.xml'
    $assetsDir = Join-Path $root 'packaging\windows\msix\Assets'
    if (-not (Test-Path -LiteralPath $manifestTemplate)) { throw "missing $manifestTemplate" }
    if (-not (Test-Path -LiteralPath $assetsDir)) { throw "missing $assetsDir" }

    New-Item -ItemType Directory -Force $out | Out-Null
    $temp = Join-Path $out ".stage-msix-$PID"
    $stage = Join-Path $temp 'pkg'
    $symDir = Join-Path $temp 'symbols'
    $priRoot = Join-Path $temp 'pri-src'
    if (Test-Path -LiteralPath $temp) { Remove-Item -Recurse -Force -LiteralPath $temp }
    New-Item -ItemType Directory -Force $stage | Out-Null
    New-Item -ItemType Directory -Force $symDir | Out-Null

    if ($Build) {
        $targetExe = [IO.Path]::GetFullPath((Join-Path $Release 'rehlsw.exe'))
        $locked = @(Get-Process -Name rehlsw -ErrorAction SilentlyContinue | Where-Object {
            try { $_.Path -and ([IO.Path]::GetFullPath($_.Path) -ieq $targetExe) } catch { $false }
        })
        if ($locked.Count -gt 0) {
            throw "$targetExe is running and locked; close it before running with -Build"
        }
        if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) { throw 'flutter not on PATH' }
        Push-Location (Join-Path $root 'app')
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            & flutter build windows --release --no-pub --dart-define-from-file=release.json "--split-debug-info=$symDir"
            $buildCode = $LASTEXITCODE
        } finally {
            $ErrorActionPreference = $prevEap
            Pop-Location
        }
        if ($buildCode -ne 0) { throw "flutter build failed (exit $buildCode)" }
    }

    $built = Get-BuildTime $Release
    if (-not $built) { throw "no rehlsw.exe in $Release (build first, or -Build)" }
    Write-Host ("staging {0}, built {1:yyyy-MM-dd HH:mm} UTC" -f $Release, $built)

    $leaveOut = @('*.pdb', 'crash', '*.dmp', '*.log', 'LICENSE', 'LICENSE.txt', 'TRADEMARKS.md', 'THIRD-PARTY-NOTICES.md', 'LICENSES', 'native_assets.json')
    foreach ($item in @(Get-ChildItem -LiteralPath $Release -Force)) {
        if (-not ($leaveOut | Where-Object { $item.Name -like $_ })) {
            Copy-Item -Recurse -Force -LiteralPath $item.FullName $stage
        }
    }
    foreach ($runtimeDir in @('data\user', 'data\games', 'data\usergames')) {
        $p = Join-Path $stage $runtimeDir
        if (Test-Path -LiteralPath $p) { Remove-Item -Recurse -Force -LiteralPath $p }
    }

    $utf8NoBom = [Text.UTF8Encoding]::new($false)
    [IO.File]::WriteAllText((Join-Path $stage '.packaged'), "package=msstore`nversion=$version`n", $utf8NoBom)
    Copy-Item -Force (Join-Path $root 'LICENSE.txt') (Join-Path $stage 'LICENSE.txt')
    Copy-Item -Force (Join-Path $root 'TRADEMARKS.md') (Join-Path $stage 'TRADEMARKS.md')
    if (Test-Path -LiteralPath (Join-Path $root 'LICENSES')) {
        Copy-Item -Recurse -Force (Join-Path $root 'LICENSES') (Join-Path $stage 'LICENSES')
    }

    $manifestText = (Get-Content -Raw -Encoding UTF8 -LiteralPath $manifestTemplate).Replace('@VERSION@', $version)
    [IO.File]::WriteAllText((Join-Path $stage 'AppxManifest.xml'), $manifestText, $utf8NoBom)
    Copy-Item -Recurse -Force -LiteralPath $assetsDir (Join-Path $stage 'Assets')

    # Generate a single unified resources.pri indexing only Assets/ so scale/targetsize/unplated icons resolve cleanly.
    if (Test-Path -LiteralPath $makePriPath) {
        New-Item -ItemType Directory -Force $priRoot | Out-Null
        Copy-Item -Recurse -Force -LiteralPath (Join-Path $stage 'Assets') (Join-Path $priRoot 'Assets')
        Copy-Item -Force -LiteralPath (Join-Path $stage 'AppxManifest.xml') (Join-Path $priRoot 'AppxManifest.xml')
        $priCfg = Join-Path $temp 'priconfig.xml'
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            & $makePriPath createconfig /cf $priCfg /dq en-US /pv 10.0.0 /o | Out-Null
            $cfgCode = $LASTEXITCODE
            if ($cfgCode -eq 0) {
                $cfgXml = [IO.File]::ReadAllText($priCfg, [Text.Encoding]::UTF8)
                $cfgXml = [Regex]::Replace($cfgXml, '(?s)<packaging>.*?</packaging>', '')
                [IO.File]::WriteAllText($priCfg, $cfgXml, $utf8NoBom)
                & $makePriPath new /pr $priRoot /cf $priCfg /mn (Join-Path $priRoot 'AppxManifest.xml') /of (Join-Path $stage 'resources.pri') /o | Out-Null
                $priCode = $LASTEXITCODE
            } else {
                $priCode = $cfgCode
            }
        } finally {
            $ErrorActionPreference = $prevEap
        }
        if ($priCode -ne 0) { throw "MakePri.exe failed (exit $priCode)" }
    }

    $python = Get-Command python -ErrorAction SilentlyContinue
    if ($python) {
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            & $python.Source -I (Join-Path $PSScriptRoot 'package_check.py') $stage --repo $root
            $checkCode = $LASTEXITCODE
        } finally {
            $ErrorActionPreference = $prevEap
        }
        if ($checkCode -ne 0) { throw 'package_check.py found problems (lines above)' }
    }

    if (Test-Path -LiteralPath $msixPath) { Remove-Item -Force -LiteralPath $msixPath }
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & $makeAppxPath pack /o /d $stage /p $msixPath
        $packCode = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevEap
    }
    if ($packCode -ne 0 -or -not (Test-Path -LiteralPath $msixPath)) {
        throw "MakeAppx.exe failed (exit $packCode)"
    }

    Write-Host ("MSIX PASS {0} {1:N1} MB" -f $msixName, ((Get-Item -LiteralPath $msixPath).Length / 1MB))
    $code = 0
} catch {
    Write-Host "MSIX FAIL: $($_.Exception.Message)"
} finally {
    if ($temp -and (Test-Path -LiteralPath $temp)) { Remove-Item -Recurse -Force -LiteralPath $temp }
}
exit $code
