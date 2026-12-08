param([switch]$NativeVault,[switch]$ReaderHistory)
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_ENVIRONMENT -cne 'github-hosted') {
  throw 'Only the disposable Windows build may package this preview'
}
$version = (Get-Content plugin.json -Raw | ConvertFrom-Json).version
if ($version -eq '0.9.0-dev.7' -and !$NativeVault) { throw 'dev.7 requires the native vault acceptance gate' }
if ($ReaderHistory -and !$NativeVault) { throw 'Reader history requires the native vault acceptance gate' }
if ($version -eq '0.9.0-dev.8' -and (!$NativeVault -or !$ReaderHistory)) {
  throw 'dev.8 requires the reader history acceptance gate'
}
function Require-DesktopGate($report,[string]$name,[string]$stage) {
  $result = $report.$name
  if ($result -isnot [bool] -or !$result) { throw "$stage did not pass: $name" }
}

$evidence = if ($NativeVault) { '.vault-evidence' } else { '.tree-evidence' }
$checks = Get-Content "$evidence/desktop-checks.json" -Raw | ConvertFrom-Json
$required = @('PhpDirtyBefore','Bound','NoteA','NoteB','BomCrLf','InvalidEncoding','PhpExactAfter','DiskUnchanged','StockProfileUnchanged','WideSidebar','NarrowNavigator')
if ($NativeVault) {
  $required += @('NativeFolderPicker','CancelKeepsNote','SwitchesIndependentFolder','SeparateBytesUnchanged')
  $noProjectEvidence = if ($ReaderHistory) { '.reader-history-evidence' } else { '.vault-no-project-evidence' }
  $noProject = Get-Content "$noProjectEvidence/desktop-checks.json" -Raw | ConvertFrom-Json
  $noProjectGates = @('NoProject','SeparateBytesUnchanged','StockProfileUnchanged')
  if ($ReaderHistory) { $noProjectGates += @('InstallFromZip','EmptyFolderRow','ReaderHistory','ReadBoundary') }
  foreach ($gate in $noProjectGates) { Require-DesktopGate $noProject $gate 'No-project preview gate' }
}
foreach ($gate in $required) { Require-DesktopGate $checks $gate 'Preview gate' }
$zipName = "Trobsidian for windows $version.zip"
$exe = 'host/target/debug/trorpad.exe'
$plugin = Join-Path '.baseline' $zipName
$actual = (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash
$tested = (Get-Content "$evidence/host-sha256.txt" -Raw).Trim()
if ($tested -cne $actual) { throw 'Packaged host differs from verified executable' }
$pluginHash = (Get-FileHash -LiteralPath $plugin -Algorithm SHA256).Hash
if ($NativeVault) {
  if ($actual -cne (Get-Content "$noProjectEvidence/host-sha256.txt" -Raw).Trim()) {
    throw 'Packaged host differs from the no-project test executable'
  }
  foreach ($dir in @($evidence,$noProjectEvidence)) {
    if ($pluginHash -cne (Get-Content "$dir/plugin-sha256.txt" -Raw).Trim()) {
      throw 'Packaged plugin differs from the verified plugin'
    }
  }
}
$installNotes = Join-Path $PWD 'docs/windows-preview.ru.md'
$dist = Join-Path $PWD 'dist'
$stage = Join-Path $env:RUNNER_TEMP 'trobsidian-bundle-stage'
New-Item -ItemType Directory -Force $dist,$stage | Out-Null
Copy-Item -LiteralPath $exe -Destination (Join-Path $stage 'Trobsidian for windows.exe')
Copy-Item -LiteralPath $plugin -Destination (Join-Path $stage 'Trobsidian plugin.zip')
Copy-Item -LiteralPath $installNotes -Destination (Join-Path $stage 'Установка.md')
Copy-Item -LiteralPath 'host/LICENSE-MIT','host/LICENSE-APACHE' -Destination $stage
@(
  "Source: $env:GITHUB_SHA"
  "Upstream TrorPad: 7e1d1c76e7dc260ae9b06bef247e95cefe7f2695"
  "$actual  Trobsidian for windows.exe"
  "$pluginHash  Trobsidian plugin.zip"
) | Set-Content -Encoding utf8 (Join-Path $stage 'SHA256SUMS.txt')
$archive = Join-Path $dist $zipName
Compress-Archive -Path (Join-Path $stage '*') -DestinationPath $archive
$reopened = Join-Path $env:RUNNER_TEMP 'trobsidian-bundle-verify'
Expand-Archive -LiteralPath $archive -DestinationPath $reopened
if ((Get-FileHash -LiteralPath (Join-Path $reopened 'Trobsidian for windows.exe')).Hash -cne $actual -or
    (Get-FileHash -LiteralPath (Join-Path $reopened 'Trobsidian plugin.zip')).Hash -cne $pluginHash) {
  throw 'Archive bytes do not match tested inputs'
}
Write-Output "Verified bundle SHA256: $((Get-FileHash -LiteralPath $archive).Hash)"
