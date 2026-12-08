$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_ENVIRONMENT -cne 'github-hosted') {
  throw 'Only the disposable Windows build may package this preview'
}
$checks = Get-Content .tree-evidence/desktop-checks.json -Raw | ConvertFrom-Json
foreach ($gate in @('PhpDirtyBefore','Bound','NoteA','NoteB','BomCrLf','InvalidEncoding','PhpExactAfter','DiskUnchanged','StockProfileUnchanged','WideSidebar','NarrowNavigator')) {
  if ($checks.$gate -ne $true) { throw "Preview gate did not pass: $gate" }
}
$version = (Get-Content plugin.json -Raw | ConvertFrom-Json).version
$zipName = "Trobsidian for windows $version.zip"
$exe = 'host/target/debug/trorpad.exe'
$plugin = Join-Path '.baseline' $zipName
$actual = (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash
$tested = (Get-Content .tree-evidence/host-sha256.txt -Raw).Trim()
if ($tested -cne $actual) { throw 'Packaged host differs from verified executable' }
$pluginHash = (Get-FileHash -LiteralPath $plugin -Algorithm SHA256).Hash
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
