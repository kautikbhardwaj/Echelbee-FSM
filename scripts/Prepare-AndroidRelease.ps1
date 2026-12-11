[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string] $ApkPath,

    [Parameter(Mandatory)]
    [string] $SigningReferenceApk,

    [Parameter(Mandatory)]
    [string] $OutputDirectory,

    [ValidateLength(0, 1000)]
    [string] $ReleaseNotes = ''
)

$ErrorActionPreference = 'Stop'
$sdkPath = if ($env:ANDROID_SDK_ROOT) {
    $env:ANDROID_SDK_ROOT
} elseif ($env:ANDROID_HOME) {
    $env:ANDROID_HOME
} else {
    Join-Path $env:LOCALAPPDATA 'Android/Sdk'
}
$toolsDirectory = Get-ChildItem -LiteralPath (Join-Path $sdkPath 'build-tools') -Directory |
    Where-Object {
        (Test-Path -LiteralPath (Join-Path $_.FullName 'aapt.exe')) -and
        (Test-Path -LiteralPath (Join-Path $_.FullName 'apksigner.bat'))
    } |
    Sort-Object { [version]($_.Name.Split('-')[0]) } -Descending |
    Select-Object -First 1
if (!$toolsDirectory) { throw 'Android SDK build-tools with aapt and apksigner are required.' }

$apk = Get-Item -LiteralPath $ApkPath
$reference = Get-Item -LiteralPath $SigningReferenceApk
$apksigner = Join-Path $toolsDirectory.FullName 'apksigner.bat'
$aapt = Join-Path $toolsDirectory.FullName 'aapt.exe'

function Get-ApkSigner([string] $path) {
    $result = & $apksigner verify --print-certs $path
    if ($LASTEXITCODE -ne 0) { throw "APK signature verification failed for $path." }
    $fingerprints = $result | ForEach-Object {
        if ($_ -match '^[^:]+:? certificate SHA-256 digest: ([0-9a-f]{64})$') {
            $Matches[1].ToLowerInvariant()
        }
    }
    if (!$fingerprints) { throw "No verified signer found in $path." }
    return ($fingerprints | Sort-Object -Unique) -join ','
}

function Get-ApkIdentity([string] $path) {
    $result = & $aapt dump badging $path
    if ($LASTEXITCODE -ne 0 -or $result[0] -notmatch "^package: name='in\.echelbee\.fsm' versionCode='(\d+)' versionName='([0-9][A-Za-z0-9.+-]{0,39})'") {
        throw "Expected a valid Ech El Bee FSM APK at $path."
    }
    return @{ Code = [int]$Matches[1]; Name = $Matches[2] }
}

$identity = Get-ApkIdentity $apk.FullName
$previous = Get-ApkIdentity $reference.FullName
if ($identity.Code -le $previous.Code) { throw "The new build must be higher than $($previous.Code)." }
if ($apk.Length -lt 1 -or $apk.Length -gt 150MB) { throw 'The APK exceeds the 150 MB release limit.' }
if ((Get-ApkSigner $apk.FullName) -ne (Get-ApkSigner $reference.FullName)) {
    throw 'The new APK must use the same signing key as the previous release.'
}

$destination = (New-Item -ItemType Directory -Path $OutputDirectory -Force).FullName
$apkDestination = Join-Path $destination "EchElBeeFSM_build_$($identity.Code).apk"
$manifestDestination = Join-Path $destination "android-release-$($identity.Code).json"
$digest = (Get-FileHash -LiteralPath $apk.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
if (Test-Path -LiteralPath $apkDestination) {
    if ((Get-FileHash -LiteralPath $apkDestination -Algorithm SHA256).Hash.ToLowerInvariant() -ne $digest) {
        throw 'This build number already has an APK with different bytes. Use a higher build number.'
    }
} else {
    Copy-Item -LiteralPath $apk.FullName -Destination $apkDestination
}
$manifest = [ordered]@{
    versionCode = $identity.Code
    versionName = $identity.Name
    sizeBytes = $apk.Length
    sha256 = $digest
    releaseNotes = $ReleaseNotes
}
[IO.File]::WriteAllText($manifestDestination, ($manifest | ConvertTo-Json), [Text.UTF8Encoding]::new($false))

Get-Item -LiteralPath $apkDestination, $manifestDestination
