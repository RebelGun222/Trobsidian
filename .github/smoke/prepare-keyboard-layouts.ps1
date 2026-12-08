$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_ENVIRONMENT -cne 'github-hosted') {
  throw 'Language setup is only for a disposable GitHub-hosted runner'
}
$list = Get-WinUserLanguageList
if ('ru-RU' -notin $list.LanguageTag) {
  $list.Add('ru-RU')
  Set-WinUserLanguageList $list -Force
}
$active = Get-WinUserLanguageList
if ('en-US' -notin $active.LanguageTag -or
    '0419:00000419' -notin ($active | Where-Object LanguageTag -eq 'ru-RU').InputMethodTips) {
  throw 'Expected US English and standard Russian keyboard input methods'
}
Write-Output 'US English and standard Russian input methods are configured on the runner.'
