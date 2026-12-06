[CmdletBinding()]
param(
    [string]$Flutter = 'flutter.bat',
    [string]$InnoCompiler = 'ISCC.exe',
    [string]$OutputDirectory,
    [string]$BuildDirectory = 'build',
    [string]$VCRuntimeDirectory,
    [uri]$UpdateManifest,
    [string]$SpatialMingwBin,
    [string]$SpatialBash = 'bash.exe'
)

$ErrorActionPreference = 'Stop'
$project = Split-Path -Parent $PSScriptRoot
if (-not $OutputDirectory) { $OutputDirectory = Join-Path $project 'build\windows\dist' }
if ($UpdateManifest -and (-not $UpdateManifest.IsAbsoluteUri -or $UpdateManifest.Scheme -ne 'https')) {
    throw 'Windows 更新清单必须使用绝对 HTTPS 地址。'
}

$flutterCommand = (Get-Command $Flutter -ErrorAction Stop).Source
$innoCommand = (Get-Command $InnoCompiler -ErrorAction Stop).Source
$versionLine = Select-String -LiteralPath (Join-Path $project 'pubspec.yaml') -Pattern '^version:\s*(\d+\.\d+\.\d+)\+(\d+)\s*$'
if (-not $versionLine) { throw 'pubspec.yaml 缺少 Windows 发行版本号。' }
$productVersion = $versionLine.Matches[0].Groups[1].Value

if (-not $VCRuntimeDirectory) {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (Test-Path -LiteralPath $vswhere) {
        $vs = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
        if ($vs) {
            $redist = Join-Path $vs 'VC\Redist\MSVC'
            if (Test-Path -LiteralPath $redist) {
                $VCRuntimeDirectory = Get-ChildItem -LiteralPath $redist -Directory |
                    Where-Object { $_.Name -match '^\d+\.\d+\.\d+$' } |
                    Sort-Object { [version]$_.Name } -Descending |
                    ForEach-Object { Join-Path $_.FullName 'x64\Microsoft.VC143.CRT' } |
                    Where-Object { Test-Path -LiteralPath $_ } |
                    Select-Object -First 1
            }
        }
    }
}
if (-not $VCRuntimeDirectory -or -not (Test-Path -LiteralPath (Join-Path $VCRuntimeDirectory 'vcruntime140.dll'))) {
    throw '找不到 MSVC x64 可再分发运行库目录。请传入 -VCRuntimeDirectory。'
}

# 构建源码内置的 Windows 酷狗服务 DLL。Flutter CMake 会将其放到应用目录。
& (Join-Path $project 'third_party\md3music\rust\build_desktop.ps1')
if ($SpatialMingwBin) {
    & (Join-Path $PSScriptRoot 'windows\build_spatial_decoder.ps1') -MingwBin $SpatialMingwBin -Bash $SpatialBash
}

Push-Location $project
try {
    $arguments = @('build', 'windows', '--release')
    if ($UpdateManifest) {
        $arguments += "--dart-define=MESTING_WINDOWS_UPDATE_MANIFEST=$UpdateManifest"
    }
    & $flutterCommand @arguments
    if ($LASTEXITCODE -ne 0) { throw "Flutter Windows 构建失败（$LASTEXITCODE）。" }

    $bundle = Join-Path (Join-Path $project $BuildDirectory) 'windows\x64\runner\Release'
    $runtimeFiles = @('mesting_music.exe', 'flutter_windows.dll', 'data\app.so', 'kugou_server.dll', 'mesting_desktop_sound.dll')
    if ($SpatialMingwBin) { $runtimeFiles += 'ffmpeg-spatial\ffmpeg.exe', 'ffmpeg-spatial\ffprobe.exe' }
    foreach ($required in $runtimeFiles) {
        if (-not (Test-Path -LiteralPath (Join-Path $bundle $required) -PathType Leaf)) {
            throw "Windows 发行目录缺少 $required。"
        }
    }

    # 应用本地运行库使便携版可以直接解压运行。仅复制官方 Redistributable 目录。
    Get-ChildItem -LiteralPath $VCRuntimeDirectory -Filter '*.dll' -File |
        Copy-Item -Destination $bundle -Force

    $destination = (New-Item -ItemType Directory -Path $OutputDirectory -Force).FullName
    $portable = Join-Path $destination "Mesting-Music-$productVersion-Windows-x64-Portable.zip"
    Compress-Archive -Path (Join-Path $bundle '*') -DestinationPath $portable -Force

    $installerSpec = Join-Path $PSScriptRoot 'windows\installer.iss'
    & $innoCommand "/DProductVersion=$productVersion" "/DBundleFolder=$bundle" "/DOutputFolder=$destination" $installerSpec
    if ($LASTEXITCODE -ne 0) { throw "Inno Setup 编译失败（$LASTEXITCODE）。" }
    $installer = Join-Path $destination "Mesting-Music-$productVersion-Windows-x64-Setup.exe"
    Get-FileHash -Algorithm SHA256 -LiteralPath $installer, $portable
}
finally {
    Pop-Location
}
