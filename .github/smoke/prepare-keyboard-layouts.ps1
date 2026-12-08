$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_ENVIRONMENT -cne 'github-hosted') {
  throw 'Language setup is only for a disposable GitHub-hosted runner'
}
$out = Join-Path (Get-Location).Path '.webview-evidence'
New-Item -ItemType Directory -Force $out | Out-Null
function Get-LayoutEvidence($list) {
  foreach ($entry in $list) {
    [pscustomobject]@{ Language=$entry.LanguageTag; InputTips=@($entry.InputMethodTips) }
  }
}
function Test-RequiredTip($list,[string]$tip) {
  # Windows can canonicalize ru-RU to ru. The full language/layout TIP
  # identifies the physical mapping, not the language-list display label.
  foreach ($entry in $list) {
    if ($tip -in @($entry.InputMethodTips)) { return $true }
  }
  return $false
}
# Don't depend on the language list or default input method of the runner image.
$before = @(Get-LayoutEvidence (Get-WinUserLanguageList))
$requested = New-WinUserLanguageList -Language 'en-US'
$requested.Add('ru-RU')
$requested[0].InputMethodTips.Clear()
$requested[0].InputMethodTips.Add('0409:00000409')
$requested[1].InputMethodTips.Clear()
$requested[1].InputMethodTips.Add('0419:00000419')
Set-WinUserLanguageList -LanguageList $requested -Force
$ready = $false
for ($n=0; $n -lt 12; $n++) {
  $active = Get-WinUserLanguageList
  if ((Test-RequiredTip $active '0409:00000409') -and
      (Test-RequiredTip $active '0419:00000419')) {
    $ready = $true
    break
  }
  Start-Sleep -Milliseconds 250
}
[pscustomobject]@{
  Before=$before
  Requested=@(Get-LayoutEvidence $requested)
  Active=@(Get-LayoutEvidence $active)
  Ready=$ready
} | ConvertTo-Json -Depth 4 | Set-Content (Join-Path $out 'layout-setup.json')
if (!$ready) { throw 'Runner did not apply the two explicit input methods; see layout-setup.json' }
Write-Output 'US English and standard Russian input methods are configured on the runner.'
