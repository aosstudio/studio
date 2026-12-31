$ErrorActionPreference = 'Stop'

$arch = $env:HOST_TRIPLET.Split('-')[0]
$sdkArch = if ($arch -eq 'aarch64') { 'arm64' } else { 'x64' }

function Get-LockedArchive($url, $hash) {
    $archive = Join-Path $env:RUNNER_TEMP ($url.Split('/')[-1])
    & python -c 'import sys; from pathlib import Path; from build_common.fetch import fetch_verified; fetch_verified(Path(sys.argv[1]), sys.argv[2], sys.argv[3])' $archive $url $hash | Out-Host
    if ($LASTEXITCODE) { exit $LASTEXITCODE }
    $archive
}

$msys = 'C:\msys64\usr\bin\bash.exe'
& $msys -lc 'pacman -Syu --noconfirm'
if ($LASTEXITCODE) { exit $LASTEXITCODE }
& $msys -lc 'pacman -Syu --needed --noconfirm autoconf diffutils make patch tar unzip zip zstd'
if ($LASTEXITCODE) { exit $LASTEXITCODE }

foreach ($lock in 'windows-llvm', 'windows-boot-jdk') {
    $row = Get-Content -LiteralPath "locks/$lock.tsv" |
        Where-Object { $_ -match "^$($env:HOST_TRIPLET)`t" }
    if (@($row).Count -ne 1) { throw "Missing $lock lock for $($env:HOST_TRIPLET)" }
    $target, $hash, $url = $row -split "`t"
    if ($target -ne $env:HOST_TRIPLET) { throw "Incorrect $lock triplet" }
    $archive = Get-LockedArchive $url $hash
    if ($lock -eq 'windows-boot-jdk') {
        "BOOT_JDK_ARCHIVE=$archive" >> $env:GITHUB_ENV
    } else {
        Expand-Archive -LiteralPath $archive -DestinationPath $env:RUNNER_TEMP
        $llvm = Join-Path ($archive -replace '\.zip$', '') 'bin'
    }
}

$toolPaths = @()
foreach ($row in Get-Content -LiteralPath 'locks/windows-tools.tsv') {
    $target, $tool, $hash, $url, $bin = $row -split "`t"
    if ($target -ne $env:HOST_TRIPLET) { continue }
    $archive = Get-LockedArchive $url $hash
    $directory = Join-Path $env:RUNNER_TEMP $tool
    New-Item -ItemType Directory -Path $directory | Out-Null
    & "$env:WINDIR\System32\tar.exe" -xf $archive -C $directory
    if ($LASTEXITCODE) { exit $LASTEXITCODE }
    $toolPaths += Join-Path $env:RUNNER_TEMP $bin
}

if ((& "$llvm\clang.exe" -dumpmachine) -ne "$arch-w64-windows-gnu") {
    throw "Invalid LLVM-MinGW toolchain for $arch"
}
$driver = Get-ChildItem -LiteralPath $llvm -Filter 'clang-*.exe' |
    Where-Object { $_.Name -match '^clang-\d+\.exe$' }
if (@($driver).Count -ne 1) { throw 'Expected one versioned LLVM-MinGW Clang driver' }
if (!(Test-Path -LiteralPath "$llvm\clang-cl.exe")) {
    New-Item -ItemType HardLink -Path "$llvm\clang-cl.exe" -Target $driver.FullName | Out-Null
}
if (!(Test-Path -LiteralPath "$llvm\lld-link.exe")) {
    New-Item -ItemType HardLink -Path "$llvm\lld-link.exe" -Target "$llvm\ld.lld.exe" | Out-Null
}
"--target=$arch-pc-windows-msvc" |
    Set-Content -LiteralPath "$llvm\$arch-w64-windows-gnu-clang-cl.cfg" -Encoding ascii
$clangCl = & "$llvm\clang-cl.exe" --version
if ($LASTEXITCODE -or !($clangCl -match "Target: $arch-pc-windows-msvc")) {
    throw "The locked clang-cl does not select $arch-pc-windows-msvc"
}

# Use the same fixed Visual Studio 2026 Build Tools release on both hosts.
# https://learn.microsoft.com/visualstudio/releases/2026/release-history
$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
$versionRange = '[18.13.12503.80,18.13.12503.81)'
$components = @('Microsoft.VisualStudio.Component.Windows11SDK.26100', 'Microsoft.VisualStudio.Component.VC.Redist.14.Latest')
if ($sdkArch -eq 'arm64') {
    $components += @('Microsoft.VisualStudio.Component.VC.Tools.ARM64', 'Microsoft.VisualStudio.Component.VC.CoreBuildTools')
} else {
    $components += 'Microsoft.VisualStudio.Component.VC.Tools.x86.x64'
}

function Find-BuildTools {
    & $vswhere -latest -products Microsoft.VisualStudio.Product.BuildTools -version $versionRange -requires $components -property installationPath
    if ($LASTEXITCODE) { throw "vswhere failed with exit code $LASTEXITCODE" }
}

$vs = Find-BuildTools
if (!$vs) {
    $installPath = Join-Path $env:ProgramFiles 'Microsoft Visual Studio\18\BuildTools'
    if (Test-Path -LiteralPath $installPath) { throw "Unexpected Build Tools installation at $installPath" }
    $hash = 'ef7d69668e9311cc48c2e53cc945bfef00a257a2d496d512adb000be9ba2d327'
    $url = "https://download.visualstudio.microsoft.com/download/pr/a8fa9394-7596-49c5-908a-a6fb08c46678/$hash/vs_BuildTools.exe"
    # Keep the Visual Studio installer out of the shared GHCR cache.
    $bootstrapper = Join-Path $env:RUNNER_TEMP 'vs_BuildTools.exe'
    & curl.exe --disable --fail --silent --show-error --location --proto '=https' --proto-redir '=https' --retry 3 --output $bootstrapper $url
    if ($LASTEXITCODE) { exit $LASTEXITCODE }
    if ((Get-FileHash -LiteralPath $bootstrapper -Algorithm SHA256).Hash -ne $hash) {
        throw 'Visual Studio Build Tools installer SHA-256 mismatch'
    }
    $arguments = @('--installPath', ('"' + $installPath + '"'), '--addProductLang', 'en-US', '--quiet', '--wait', '--norestart', '--nocache')
    foreach ($component in $components) { $arguments += @('--add', $component) }
    $process = Start-Process -FilePath $bootstrapper -ArgumentList $arguments -Wait -PassThru
    if ($process.ExitCode -notin @(0, 3010)) { throw "Build Tools installer exited with $($process.ExitCode)" }
    $vs = Find-BuildTools
    if (!$vs) { throw 'Visual Studio 2026 Build Tools 18.13.0 is required' }
}
$commonTools = Join-Path $vs 'Common7\Tools'
"VS180COMNTOOLS=$commonTools" >> $env:GITHUB_ENV
$developer = Join-Path $commonTools 'VsDevCmd.bat'
$command = 'call "{0}" -no_logo -arch={1} -host_arch={1} -winsdk=10.0.26100.0 >nul && set' -f $developer, $sdkArch
$variables = & $env:ComSpec /d /c $command
if ($LASTEXITCODE) { exit $LASTEXITCODE }
$names = 'INCLUDE', 'LIB', 'LIBPATH', 'VCINSTALLDIR', 'VCToolsInstallDir',
    'VCToolsRedistDir', 'VCToolsVersion', 'VisualStudioVersion', 'VSINSTALLDIR',
    'WindowsSdkDir', 'WindowsSDKVersion', 'UniversalCRTSdkDir', 'UCRTVersion'
foreach ($line in $variables) {
    $name, $value = $line -split '=', 2
    if ($names -contains $name) {
        Write-Output "$name=$value"
        "$name=$value" >> $env:GITHUB_ENV
    }
    if ($name -eq 'PATH') {
        $paths = $value.Split(';') | Where-Object { $_ -and $_ -notin $env:PATH.Split(';') }
        $paths >> $env:GITHUB_PATH
    }
}
"$llvm" >> $env:GITHUB_PATH
'C:\msys64\usr\bin' >> $env:GITHUB_PATH
$toolPaths >> $env:GITHUB_PATH
$toolchain = "1.95.0-$arch-pc-windows-msvc"
& rustup toolchain install $toolchain --profile minimal
if ($LASTEXITCODE) { exit $LASTEXITCODE }
"RUSTUP_TOOLCHAIN=$toolchain" >> $env:GITHUB_ENV
