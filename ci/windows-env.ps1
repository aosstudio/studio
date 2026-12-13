$ErrorActionPreference = 'Stop'

$arch = $env:HOST_TRIPLET.Split('-')[0]
$sdkArch = if ($arch -eq 'aarch64') { 'arm64' } else { 'x64' }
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
    $archive = Join-Path $env:RUNNER_TEMP ($url.Split('/')[-1])
    & python -c 'import sys; from pathlib import Path; from build_common.fetch import fetch_verified; fetch_verified(Path(sys.argv[1]), sys.argv[2], sys.argv[3])' $archive $url $hash
    if ($LASTEXITCODE) { exit $LASTEXITCODE }
    if ($lock -eq 'windows-boot-jdk') {
        "BOOT_JDK_ARCHIVE=$archive" >> $env:GITHUB_ENV
    } else {
        Expand-Archive -LiteralPath $archive -DestinationPath $env:RUNNER_TEMP
        $llvm = Join-Path ($archive -replace '\.zip$', '') 'bin'
    }
}

foreach ($row in Get-Content -LiteralPath 'locks/windows-tools.tsv') {
    $target, $tool, $hash, $url, $bin = $row -split "`t"
    if ($target -ne $env:HOST_TRIPLET) { continue }
    $archive = Join-Path $env:RUNNER_TEMP ($url.Split('/')[-1])
    & python -c 'import sys; from pathlib import Path; from build_common.fetch import fetch_verified; fetch_verified(Path(sys.argv[1]), sys.argv[2], sys.argv[3])' $archive $url $hash
    if ($LASTEXITCODE) { exit $LASTEXITCODE }
    $directory = Join-Path $env:RUNNER_TEMP $tool
    New-Item -ItemType Directory -Path $directory | Out-Null
    & "$env:WINDIR\System32\tar.exe" -xf $archive -C $directory
    if ($LASTEXITCODE) { exit $LASTEXITCODE }
    Join-Path $env:RUNNER_TEMP $bin >> $env:GITHUB_PATH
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

$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
$vs = & $vswhere -latest -products '*' -version '[18.0,19.0)' -property installationPath
if (!$vs) { throw 'Visual Studio 2026 is required' }
$developer = Join-Path $vs 'Common7\Tools\VsDevCmd.bat'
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
$toolchain = "1.95.0-$arch-pc-windows-msvc"
& rustup toolchain install $toolchain --profile minimal
if ($LASTEXITCODE) { exit $LASTEXITCODE }
"RUSTUP_TOOLCHAIN=$toolchain" >> $env:GITHUB_ENV
