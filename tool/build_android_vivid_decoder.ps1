[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$NdkRoot,
    [Parameter(Mandatory)][string]$MsysBin,
    [string]$BuildDirectory = (Join-Path $PSScriptRoot '..\build\android-vivid'),
    [ValidateRange(1, 32)][int]$Jobs = 8
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$vendor = Join-Path $root 'third_party/ffmpeg'
$patch = Join-Path $vendor 'avs3a-ffmpeg-25207.patch'
$sdkTools = Join-Path (Resolve-Path $NdkRoot).Path 'toolchains/llvm/prebuilt/windows-x86_64/bin'
$msys = (Resolve-Path $MsysBin).Path
$build = New-Item -ItemType Directory -Path $BuildDirectory -Force
$archive = Join-Path $build.FullName 'ffmpeg-9.1.tar.xz'
$source = Join-Path $build.FullName 'ffmpeg-9.1'
$expectedArchive = '1A4D394AE63D190A526CD052EB4415C156B5C5E2DF37EFAB41A7DE0B8FDE2433'
$expectedPatch = 'C54368E64B665645D3BF51EA0C1464AD9C39EAD752F6240FC95D4CEC8450F473'
$patchFlags = @(
    '--exclude=doc/APIchanges', '--exclude=libavcodec/version.h',
    '--exclude=Changelog', '--exclude=libavformat/version.h'
)
if ((Get-FileHash -LiteralPath $patch -Algorithm SHA256).Hash -ne $expectedPatch) {
    throw 'AVS3A patch digest mismatch.'
}
if (!(Test-Path -LiteralPath $archive)) {
    & curl.exe --fail --silent --show-error --location --retry 2 `
        'https://ffmpeg.org/releases/ffmpeg-9.1.tar.xz' --output "$archive.part"
    if ($LASTEXITCODE -ne 0) { throw 'Could not download FFmpeg.' }
    if ((Get-FileHash -LiteralPath "$archive.part" -Algorithm SHA256).Hash -ne $expectedArchive) {
        throw 'FFmpeg archive digest mismatch.'
    }
    Move-Item -LiteralPath "$archive.part" -Destination $archive
}
if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ne $expectedArchive) {
    throw 'Cached FFmpeg archive digest mismatch.'
}
if (!(Test-Path -LiteralPath (Join-Path $source 'configure'))) {
    & "$env:SystemRoot\System32\tar.exe" -xf $archive -C $build.FullName
    if ($LASTEXITCODE -ne 0) { throw 'Could not extract FFmpeg.' }
}
# An isolated Git root lets git apply operate on all files in the extracted
# source, even when the chosen build folder is under the app checkout.
& git -C $source init --quiet
if ($LASTEXITCODE -ne 0) { throw 'Could not initialize the source patch root.' }
& git -C $source apply --reverse --check @patchFlags $patch 2>$null
if ($LASTEXITCODE -ne 0) {
    & git -C $source apply --whitespace=nowarn @patchFlags $patch
    if ($LASTEXITCODE -ne 0) { throw 'Could not apply the pinned AV3A patch.' }
}

$config = @(
    '--target-os=android', '--arch=aarch64', '--enable-cross-compile',
    '--cc=clang', '--host-cc=gcc', '--ar=llvm-ar', '--ranlib=llvm-ranlib',
    '--nm=llvm-nm', '--strip=llvm-strip',
    '--extra-cflags=--target=aarch64-linux-android24',
    '--extra-ldflags=--target=aarch64-linux-android24',
    '--disable-autodetect', '--disable-everything', '--disable-doc',
    '--disable-debug', '--disable-asm', '--disable-symver', '--disable-network',
    '--disable-ffplay', '--disable-avdevice', '--disable-swscale',
    '--enable-small', '--enable-ffmpeg', '--enable-ffprobe',
    '--enable-demuxer=mov,avs3a', '--enable-decoder=avs3a', '--enable-parser=avs3a',
    '--enable-muxer=flac', '--enable-encoder=flac', '--enable-protocol=file,pipe',
    '--enable-filter=aresample,aformat,anull'
) -join ' '
$pathBefore = $env:Path
Push-Location -LiteralPath $source
try {
    $env:Path = "$msys;$sdkTools;$env:SystemRoot\System32;$env:SystemRoot"
    & (Join-Path $msys 'sh.exe') -c "./configure $config"
    if ($LASTEXITCODE -ne 0) { throw 'Could not configure the Android decoder.' }
    if (!(Select-String -LiteralPath 'config_components.h' -SimpleMatch '#define CONFIG_AVS3A_DECODER 1')) {
        throw 'The patched AV3A decoder is missing from the configuration.'
    }
    & (Join-Path $msys 'sh.exe') -c "make -j$Jobs ffmpeg ffprobe"
    if ($LASTEXITCODE -ne 0) { throw 'Could not compile the Android decoder.' }
    $output = New-Item -ItemType Directory -Force `
        -Path (Join-Path $vendor 'android-jni/arm64-v8a')
    Copy-Item -LiteralPath 'ffmpeg' -Destination (Join-Path $output.FullName 'libmesting_av3a.so')
    Copy-Item -LiteralPath 'ffprobe' -Destination (Join-Path $output.FullName 'libmesting_av3a_probe.so')
    $licenses = Join-Path $vendor 'android-assets/ffmpeg'
    Copy-Item -LiteralPath 'COPYING.LGPLv2.1' -Destination $licenses
} finally {
    $env:Path = $pathBefore
    Pop-Location
}
