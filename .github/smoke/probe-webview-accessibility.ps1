param(
  [Parameter(Mandatory=$true)][long]$EditorHandle,
  [Parameter(Mandatory=$true)][ValidateSet('field','button')][string]$Expected,
  [Parameter(Mandatory=$true)][string]$Evidence
)
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_ENVIRONMENT -cne 'github-hosted') {
  throw 'Accessibility probe runs only on a disposable GitHub-hosted runner'
}
function Test-AccessibleSnapshot($snapshot,$target) {
  $names = @{ field='Focus probe'; button='Tab target' }
  $roles = @{ field='ControlType.Edit'; button='ControlType.Button' }
  return ($snapshot.InEditorDocument -and $snapshot.Name -ceq $names[$target] -and
          $snapshot.Role -ceq $roles[$target] -and $snapshot.Focused -and
          $snapshot.KeyboardFocusable -and $snapshot.Enabled -and $snapshot.ExpectedPattern)
}
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
$root = [System.Windows.Automation.AutomationElement]::FromHandle([IntPtr]::new($EditorHandle))
if (!$root -or $root.Current.NativeWindowHandle -ne $EditorHandle) { throw 'Editor has no exact UI Automation root' }
$walker = [System.Windows.Automation.TreeWalker]::RawViewWalker
$documentType = [System.Windows.Automation.ControlType]::Document
$rootProbe = [System.Windows.Automation.PropertyCondition]::new(
  [System.Windows.Automation.AutomationElement]::ControlTypeProperty,$documentType)
# Ask the provider for the WebView document before testing focused controls.
$null = $root.FindFirst([System.Windows.Automation.TreeScope]::Descendants,$rootProbe)
$pattern = if ($Expected -eq 'field') { [System.Windows.Automation.ValuePattern]::Pattern }
           else { [System.Windows.Automation.InvokePattern]::Pattern }
for ($attempt=0; $attempt -lt 6; $attempt++) {
  $snapshot = [ordered]@{ InEditorDocument=$false; Name=$null; Role=$null; Focused=$false;
                          KeyboardFocusable=$false; Enabled=$false; ExpectedPattern=$false }
  try {
    $focused = [System.Windows.Automation.AutomationElement]::FocusedElement
    $element = $focused
    $documentSeen = $false
    for ($i=0; $element -and $i -lt 32; $i++) {
      $p = $element.Current
      if ($p.NativeWindowHandle -eq $EditorHandle) {
        $snapshot.InEditorDocument = $documentSeen
        break
      }
      if ($p.ControlType -eq $documentType) { $documentSeen = $true }
      $element = $walker.GetParent($element)
    }
    # Don't read names, values or roles from controls outside this editor document.
    if ($snapshot.InEditorDocument) {
      $current = $focused.Current
      $snapshot.Name = ([string]$current.Name).Trim()
      $snapshot.Role = $current.ControlType.ProgrammaticName
      $snapshot.Focused = $current.HasKeyboardFocus
      $snapshot.KeyboardFocusable = $current.IsKeyboardFocusable
      $snapshot.Enabled = $current.IsEnabled
      $unused = $null
      $snapshot.ExpectedPattern = $focused.TryGetCurrentPattern($pattern,[ref]$unused)
    }
    if (Test-AccessibleSnapshot $snapshot $Expected) { break }
  } catch [System.Windows.Automation.ElementNotAvailableException] {
    # A UIA peer may be rebuilt on a focus transition; retry boundedly.
  }
  Start-Sleep -Milliseconds 250
}
$pass = Test-AccessibleSnapshot $snapshot $Expected
[pscustomobject]@{ Target=$Expected; Result=$pass; Snapshot=$snapshot } |
  ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $Evidence -Encoding UTF8
if (!$pass) { throw "UI Automation did not expose the focused $Expected with its expected name, role and pattern" }
Write-Output "UI Automation exposed the focused $Expected with its name, role and pattern."
