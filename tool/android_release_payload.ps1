# Check the payload even when a release is supplied by an external build.
function Assert-AndroidReleasePayload {
    param([Parameter(Mandatory)][string]$Apk)

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [IO.Compression.ZipFile]::OpenRead($Apk)
    try {
        $libraries = @($archive.Entries | Where-Object { $_.FullName -cmatch '^lib/.+/[^/]+\.so$' })
        $abis = @($libraries | ForEach-Object { $_.FullName.Split('/')[1] } | Sort-Object -Unique)
        if ($abis.Count -ne 1 -or $abis[0] -cne 'arm64-v8a') {
            throw "Expected ARM64-only native code in the release APK. Found: $($abis -join ', ')"
        }
        foreach ($name in @('libapp.so', 'libflutter.so')) {
            if ($null -eq $archive.GetEntry("lib/arm64-v8a/$name")) {
                throw "Missing ARM64 Flutter library: $name"
            }
        }
        $profile = 'assets/kugou_effect_runtime/3d_output2.vpf'
        if ($null -eq $archive.GetEntry($profile)) {
            throw 'Missing speaker profile for 3D Liyin.'
        }
        $retired = @($archive.Entries | Where-Object {
            $_.FullName -ceq 'lib/arm64-v8a/libvipercreativecore.so' -or
            ($_.FullName -clike 'assets/kugou_effect_runtime/*' -and
             !$_.FullName.EndsWith('/') -and $_.FullName -cne $profile)
        })
        if ($retired.Count) {
            throw "Retired Kugou runtime payload present: $($retired.FullName -join ', ')"
        }
        Write-Output 'Verified ARM64 Release payload and retained Kugou speaker profile.'
    } finally {
        $archive.Dispose()
    }
}
