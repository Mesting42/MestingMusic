[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$MingwBin,
    [string]$Bash = 'bash.exe',
    [string]$BuildDirectory = (Join-Path $PSScriptRoot '..\..\build\windows'),
    [ValidateRange(1, 32)][int]$Jobs = 8
)

$ErrorActionPreference = 'Stop'
$version = '9.1'
$release = "ffmpeg-$version.tar.xz"
$sha256 = '1A4D394AE63D190A526CD052EB4415C156B5C5E2DF37EFAB41A7DE0B8FDE2433'
$patch = Join-Path $PSScriptRoot '..\..\third_party\ffmpeg\avs3a-ffmpeg-25207.patch'
$patchSha256 = 'C54368E64B665645D3BF51EA0C1464AD9C39EAD752F6240FC95D4CEC8450F473'
$applyPatch = @('--exclude=doc/APIchanges', '--exclude=libavcodec/version.h', '--exclude=Changelog', '--exclude=libavformat/version.h')
$flags = @(
    '--target-os=mingw32', '--arch=x86_64', '--cc=gcc',
    '--disable-autodetect', '--disable-everything',
    '--disable-doc', '--disable-debug', '--disable-ffplay', '--enable-ffprobe',
    '--disable-avdevice', '--disable-swscale', '--enable-ffmpeg',
    '--enable-demuxer=mov,flac', '--enable-decoder=eac3,ac3,avs3a,flac', '--enable-parser=ac3,avs3a,flac',
    '--enable-muxer=wav', '--enable-encoder=pcm_s24le', '--enable-protocol=file,pipe,http,tcp',
    '--enable-filter=aresample,aformat,anull,atrim,pan'
) -join ' '

$bashCommand = (Get-Command $Bash -ErrorAction Stop).Source
$compiler = (Resolve-Path -LiteralPath $MingwBin).Path
$build = (New-Item -ItemType Directory -Path (Join-Path $BuildDirectory 'ffmpeg-spatial-build') -Force).FullName
$archive = Join-Path $build $release
if (-not (Test-Path -LiteralPath $archive)) {
    $download = "$archive.part"
    & curl.exe --fail --silent --show-error --location --retry 2 "https://ffmpeg.org/releases/$release" --output $download
    if ($LASTEXITCODE -ne 0) { throw 'Could not download the pinned FFmpeg source.' }
    if ((Get-FileHash $download -Algorithm SHA256).Hash -ne $sha256) {
        throw 'FFmpeg source SHA-256 does not match the signed release.'
    }
    Move-Item -LiteralPath $download -Destination $archive
}
# The pin was verified against the FFmpeg release PGP key before inclusion.
if ((Get-FileHash $archive -Algorithm SHA256).Hash -ne $sha256) {
    throw 'Cached FFmpeg source SHA-256 does not match the signed release.'
}
if ((Get-FileHash -LiteralPath $patch -Algorithm SHA256).Hash -ne $patchSha256) {
    throw 'The pinned AVS3A patch SHA-256 does not match.'
}

$source = Join-Path $build "ffmpeg-$version"
if (-not (Test-Path -LiteralPath (Join-Path $source 'configure') -PathType Leaf)) {
    & tar.exe -xf $archive -C $build
    if ($LASTEXITCODE -ne 0) { throw 'Could not unpack the FFmpeg source.' }
}
$previousPath = $env:Path
Push-Location -LiteralPath $source
try {
    $env:Path = "$compiler;$env:Path"
    # The release uses its existing ABI. Only the master-branch changelog
    # and version bumps from the upstream submission are excluded.
    & git apply --reverse --check @applyPatch $patch 2>$null
    if ($LASTEXITCODE -ne 0) {
        & git apply @applyPatch $patch
        if ($LASTEXITCODE -ne 0) { throw 'Could not apply the pinned AVS3A patch.' }
    }
    # Git Bash supplies POSIX awk and shell tools. MinGW supplies gcc and make.
    $command = 'export PATH="/usr/bin:$PATH"; ./configure ' + $flags + " && make -j$Jobs ffmpeg.exe ffprobe.exe"
    & $bashCommand -c $command
    if ($LASTEXITCODE -ne 0) { throw 'Could not compile the FFmpeg spatial decoder.' }
}
finally {
    $env:Path = $previousPath
    Pop-Location
}

$output = (New-Item -ItemType Directory -Path (Join-Path $BuildDirectory 'ffmpeg-spatial') -Force).FullName
Copy-Item -LiteralPath (Join-Path $source 'ffmpeg.exe'), (Join-Path $source 'ffprobe.exe'), (Join-Path $source 'COPYING.LGPLv2.1'), $archive, $patch -Destination $output -Force
@(
    "FFmpeg $version, Copyright (c) the FFmpeg developers."
    'License: LGPL version 2.1 or later. See COPYING.LGPLv2.1.'
    "Unmodified source: $release"
    "Source SHA-256: $sha256"
    'FFmpeg release PGP fingerprint: FCF986EA15E6E293A5644F10B4322F04D67658D8'
    'AVS3A patch by Peter Ross: https://code.ffmpeg.org/FFmpeg/FFmpeg/pulls/25207'
    "AVS3A patch SHA-256: $patchSha256"
    "git apply $($applyPatch -join ' ') avs3a-ffmpeg-25207.patch"
    'Build environment: Git Bash with x86_64 MinGW-w64 gcc, make and nasm on PATH.'
    "./configure $flags"
    'make ffmpeg.exe ffprobe.exe'
) | Set-Content -LiteralPath (Join-Path $output 'BUILD.txt') -Encoding UTF8
Get-FileHash -Algorithm SHA256 -LiteralPath (Join-Path $output 'ffmpeg.exe')
