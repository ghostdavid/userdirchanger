[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$projectRoot = $PSScriptRoot
$sourcePath = Join-Path $projectRoot 'UserDirChanger.ps1'
$moduleRoot = Join-Path $projectRoot 'tools\ps2exe'
$moduleVersion = '1.0.18'
$modulePath = Join-Path $moduleRoot "$moduleVersion\ps2exe.psd1"
$sourceRecordPath = Join-Path $moduleRoot 'SOURCE.json'

foreach ($path in @($sourcePath, $modulePath, $sourceRecordPath)) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "Build input is missing: $path"
    }
}

$sourceText = [IO.File]::ReadAllText($sourcePath, [Text.Encoding]::UTF8)
$versionMatches = [regex]::Matches($sourceText, '(?m)^\$script:Version\s*=\s*''(?<version>\d+\.\d+\.\d+)''\s*$')
if ($versionMatches.Count -ne 1) {
    throw 'UserDirChanger.ps1 must contain exactly one three-part version declaration.'
}
$version = $versionMatches[0].Groups['version'].Value
$fileVersion = "$version.0"

$sourceRecord = Get-Content -LiteralPath $sourceRecordPath -Raw | ConvertFrom-Json
if ($sourceRecord.Version -ne $moduleVersion) {
    throw 'PS2EXE source record and module version differ.'
}
$compilerPath = Join-Path $moduleRoot "$moduleVersion\ps2exe.ps1"
$actualCompilerHash = (Get-FileHash -LiteralPath $compilerPath -Algorithm SHA256).Hash
if ($actualCompilerHash -ne $sourceRecord.CompilerSha256) {
    throw "PS2EXE checksum mismatch: $compilerPath"
}
$manifest = Import-PowerShellDataFile -LiteralPath $modulePath
if ($manifest.ModuleVersion.ToString() -ne $moduleVersion) {
    throw 'PS2EXE module manifest version mismatch.'
}

Import-Module -Name $modulePath -Force
$packageDirectory = Join-Path $projectRoot "userdirchanger-v$version"
$packageExePath = Join-Path $packageDirectory 'UserDirChanger.exe'
New-Item -ItemType Directory -Path $packageDirectory -Force | Out-Null
if (Test-Path -LiteralPath $packageExePath) {
    Remove-Item -LiteralPath $packageExePath -Force
}

Invoke-ps2exe -inputFile $sourcePath -outputFile $packageExePath `
    -title 'UserDirChanger' `
    -description 'Migrate and restore Windows user shell folders' `
    -product 'UserDirChanger' `
    -version $fileVersion `
    -UNICODEEncoding `
    -requireAdmin

if (-not (Test-Path -LiteralPath $packageExePath -PathType Leaf)) {
    throw 'PS2EXE did not create the executable.'
}
$generatedVersion = (Get-Item -LiteralPath $packageExePath).VersionInfo.FileVersion
if ($generatedVersion -ne $fileVersion) {
    throw "Executable version mismatch: expected $fileVersion, got $generatedVersion"
}

Copy-Item -LiteralPath (Join-Path $moduleRoot 'LICENSE') -Destination (Join-Path $packageDirectory 'PS2EXE.LICENSE') -Force
$packageHash = (Get-FileHash -LiteralPath $packageExePath -Algorithm SHA256).Hash

$obsoletePackages = @(Get-ChildItem -LiteralPath $projectRoot -Directory -Filter 'userdirchanger-v*' | Where-Object {
    $_.Name -match '^userdirchanger-v\d+\.\d+\.\d+$' -and $_.FullName -ne $packageDirectory
})
foreach ($obsoletePackage in $obsoletePackages) {
    Write-Host "删除旧版本包：$($obsoletePackage.FullName)"
    Remove-Item -LiteralPath $obsoletePackage.FullName -Recurse -Force
}

[pscustomobject]@{
    Version = $version
    Executable = $packageExePath
    VersionedPackage = $packageDirectory
    SHA256 = $packageHash
}
