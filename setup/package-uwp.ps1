param(
    [string]$BuildBinDir = "export\release\winrt\bin",
    [string]$OutDir = "export\uwp-xbox",
    [string]$PfxPath = "certs\PsychEngineUWP_Key.pfx",
    [string]$PfxPassword = "psychengine",
    [string]$PackageVersion = "1.0.4.0",
    [string]$ManifestVersion = ""
)

$ErrorActionPreference = "Stop"

$repoRoot = Split-Path $PSScriptRoot -Parent
$binFull = Join-Path $repoRoot $BuildBinDir
$outFull = Join-Path $repoRoot $OutDir
$pfxFull = Join-Path $repoRoot $PfxPath

if (-not (Test-Path $binFull)) {
    throw "Build output directory not found: $binFull"
}
if (-not (Test-Path (Join-Path $binFull "PsychEngineUWP.exe"))) {
    throw "Compiled executable not found: $(Join-Path $binFull 'PsychEngineUWP.exe')"
}

New-Item -ItemType Directory -Force -Path $outFull | Out-Null

# 1. Stage ANGLE for Windows Store (UWP x64 Direct3D11 -> OpenGL ES 2.0/3.0 runtime DLLs)
$angleCache = Join-Path $repoRoot "export\.cache\angle"
$angleEgl = Join-Path $angleCache "bin\UAP\x64\libEGL.dll"
$angleGles = Join-Path $angleCache "bin\UAP\x64\libGLESv2.dll"

if (-not ((Test-Path $angleEgl) -and (Test-Path $angleGles))) {
    Write-Host "Downloading Microsoft ANGLE.WindowsStore (2.1.13) for UWP x64..."
    New-Item -ItemType Directory -Force -Path $angleCache | Out-Null
    $nupkgZip = Join-Path $angleCache "angle.zip"
    Invoke-WebRequest -UseBasicParsing -Uri "https://www.nuget.org/api/v2/package/ANGLE.WindowsStore/2.1.13" -OutFile $nupkgZip
    Expand-Archive -Path $nupkgZip -DestinationPath $angleCache -Force
}

Copy-Item -Force $angleEgl (Join-Path $binFull "libEGL.dll")
Copy-Item -Force $angleGles (Join-Path $binFull "libGLESv2.dll")
Write-Host "Staged UWP x64 ANGLE DLLs (libEGL.dll, libGLESv2.dll)"

# 2. Ensure AppxManifest.xml and Xbox tile assets are present in binFull
$stagedManifest = Join-Path $binFull "AppxManifest.xml"
Copy-Item -Force (Join-Path $repoRoot "templates\winrt\appx\AppxManifest.xml") $stagedManifest
if (-not [string]::IsNullOrWhiteSpace($ManifestVersion)) {
    if ($ManifestVersion -notmatch '^\d+\.\d+\.\d+\.\d+$') {
        throw "Invalid ManifestVersion '$ManifestVersion'. Expected Major.Minor.Build.Revision"
    }
    $manifestText = [System.IO.File]::ReadAllText($stagedManifest)
    $updatedManifestText = [regex]::Replace(
        $manifestText,
        '(<Identity\b[^>]*\bVersion=")\d+\.\d+\.\d+\.\d+(")',
        "`${1}$ManifestVersion`${2}",
        1
    )
    if ($updatedManifestText -eq $manifestText) {
        throw "Could not update <Identity Version=...> in staged AppxManifest.xml"
    }
    [System.IO.File]::WriteAllText($stagedManifest, $updatedManifestText, [System.Text.UTF8Encoding]::new($false))
    Write-Host "Patched staged AppxManifest.xml Identity Version -> $ManifestVersion"
}
$assetsPkgDest = Join-Path $binFull "assetspkg"
New-Item -ItemType Directory -Force -Path $assetsPkgDest | Out-Null
Copy-Item -Force (Join-Path $repoRoot "templates\winrt\assetspkg\*.png") $assetsPkgDest

# Remove any leftover Lime template scale-200 filenames not referenced by manifest
Get-ChildItem $assetsPkgDest -Filter "*.scale-200.png" -ErrorAction SilentlyContinue | Remove-Item -Force
Get-ChildItem $assetsPkgDest -Filter "*targetsize*" -ErrorAction SilentlyContinue | Remove-Item -Force

# 3. Inspect PE DLL imports with dumpbin (if available) to verify Xbox Series UWP compatibility
$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
if (Test-Path $vswhere) {
    $vsPath = (& $vswhere -latest -products * -property installationPath) | Select-Object -First 1
    if ($vsPath) {
        $dumpbin = Get-ChildItem "$vsPath\VC\Tools\MSVC\*\bin\Hostx64\x64\dumpbin.exe" -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($dumpbin) {
            Write-Host "=== Verifying PsychEngineUWP.exe UWP / Xbox DLL Imports ==="
            & $dumpbin.FullName /dependents (Join-Path $binFull "PsychEngineUWP.exe")
        }
    }
}

# 4. Locate Windows 10/11 SDK MakeAppx.exe and SignTool.exe
$kitsBin = "${env:ProgramFiles(x86)}\Windows Kits\10\bin"
$sdkDirs = Get-ChildItem $kitsBin -Directory | Where-Object { $_.Name -match "^10\.0\.\d+\.0$" } | Sort-Object { [version]$_.Name } -Descending
if (-not $sdkDirs) {
    throw "No versioned Windows 10/11 SDK found under $kitsBin"
}

$makeAppx = $null
$signTool = $null
foreach ($sdk in $sdkDirs) {
    $candMakeAppx = Join-Path $sdk.FullName "x64\makeappx.exe"
    $candSignTool = Join-Path $sdk.FullName "x64\signtool.exe"
    if ((Test-Path $candMakeAppx) -and (Test-Path $candSignTool)) {
        $makeAppx = $candMakeAppx
        $signTool = $candSignTool
        Write-Host "Using Windows SDK tools from: $($sdk.FullName)"
        break
    }
}
if (-not $makeAppx -or -not $signTool) {
    throw "Could not locate makeappx.exe and signtool.exe in Windows Kits"
}

# 5. Pack .appx for Xbox Series X|S Dev Mode and Windows 10/11
$appxOut = Join-Path $outFull "FNF-PsychEngine-UWP_${PackageVersion}_x64.appx"
if (Test-Path $appxOut) { Remove-Item -Force $appxOut }

Write-Host "Packing UWP package: $appxOut"
& $makeAppx pack /d $binFull /p $appxOut /o
if ($LASTEXITCODE -ne 0) {
    throw "MakeAppx failed with exit code $LASTEXITCODE"
}

# 6. Sign .appx with PFX credentials
if (-not (Test-Path $pfxFull)) {
    throw "PFX signing certificate not found at $pfxFull"
}

Write-Host "Signing package with $pfxFull..."
& $signTool sign /fd SHA256 /f $pfxFull /p $PfxPassword $appxOut
if ($LASTEXITCODE -ne 0) {
    throw "SignTool failed with exit code $LASTEXITCODE"
}

# 7. Bundle credentials (.cer + CREDENTIALS.md) and VCLibs x64 dependency for Xbox Device Portal
$depsDir = Join-Path $outFull "Dependencies\x64"
New-Item -ItemType Directory -Force -Path $depsDir | Out-Null

$vcLibsCandidates = @(
    "${env:ProgramFiles(x86)}\Microsoft SDKs\Windows Kits\10\ExtensionSDKs\Microsoft.VCLibs\14.0\Appx\Retail\x64\Microsoft.VCLibs.x64.14.00.appx"
)
if ($vsPath) {
    $foundVc = Get-ChildItem "$vsPath" -Recurse -Filter "Microsoft.VCLibs.x64.14.00.appx" -ErrorAction SilentlyContinue | Where-Object { $_.FullName -notmatch "Debug" } | Select-Object -First 1
    if ($foundVc) { $vcLibsCandidates += $foundVc.FullName }
}
foreach ($cand in $vcLibsCandidates) {
    if ($cand -and (Test-Path $cand)) {
        Copy-Item -Force $cand (Join-Path $depsDir "Microsoft.VCLibs.x64.14.00.appx")
        Write-Host "Bundled Xbox dependency: Microsoft.VCLibs.x64.14.00.appx"
        break
    }
}

Copy-Item -Force (Join-Path $repoRoot "certs\PsychEngineUWP_Key.cer") (Join-Path $outFull "PsychEngineUWP_Key.cer")
Copy-Item -Force (Join-Path $repoRoot "certs\PsychEngineUWP_Key.pfx") (Join-Path $outFull "PsychEngineUWP_Key.pfx")
Copy-Item -Force (Join-Path $repoRoot "certs\Install-Certificate.ps1") (Join-Path $outFull "Install-Certificate.ps1")
Copy-Item -Force (Join-Path $repoRoot "certs\CREDENTIALS.md") (Join-Path $outFull "CREDENTIALS.md")

Write-Host "=== UWP Xbox Series Package Ready in $outFull ==="
Get-ChildItem -Recurse $outFull -File | Select-Object FullName, Length
