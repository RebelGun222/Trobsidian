param([Parameter(Mandatory=$true)][ValidateSet(125,150)][int]$Scale)

$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted') {
    throw 'Only use automatic display scaling in a disposable GitHub-hosted Windows runner.'
}
$out = Join-Path (Get-Location).Path '.dpi-evidence'
New-Item -ItemType Directory -Force $out | Out-Null
Start-Transcript -Path (Join-Path $out 'settings.txt')
try {
    Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class DpiProbe {
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
    [DllImport("user32.dll")] public static extern UInt32 GetDpiForSystem();
    [DllImport("user32.dll")] private static extern UInt32 GetDpiForWindow(IntPtr hwnd);
    [DllImport("user32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    private static extern IntPtr CreateWindowEx(int ex, string cls, string name, uint style, int x, int y, int w, int h,
                                                IntPtr parent, IntPtr menu, IntPtr module, IntPtr param);
    [DllImport("user32.dll")] private static extern bool DestroyWindow(IntPtr hwnd);
    public static UInt32 FreshWindowDpi() {
        IntPtr hwnd = CreateWindowEx(0, "STATIC", "", 0x80000000u, 24, 24, 40, 40,
                                    IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero);
        if (hwnd == IntPtr.Zero) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
        try { return GetDpiForWindow(hwnd); }
        finally { DestroyWindow(hwnd); }
    }
}
'@
    [DpiProbe]::SetThreadDpiAwarenessContext([IntPtr]::new(-4)) | Out-Null
    $baseline = [DpiProbe]::FreshWindowDpi()
    $expectedDpi = [int](96 * $Scale / 100)
    Write-Output "DPI before Settings: $baseline; expected: $expectedDpi"
    if ($baseline -ne $expectedDpi) {
        Start-Process 'ms-settings:display'
        $desktop = [System.Windows.Automation.AutomationElement]::RootElement
        $subtree = [System.Windows.Automation.TreeScope]::Descendants
        $children = [System.Windows.Automation.TreeScope]::Children
        $any = [System.Windows.Automation.Condition]::TrueCondition
        $settings = $null
        for ($i=0; $i -lt 20; $i++) {
            Start-Sleep -Seconds 1
            $processes = @(Get-Process SystemSettings -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Id)
            $windows = @($desktop.FindAll($children,$any) | Where-Object {
                $_.Current.Name -eq 'Settings' -or $_.Current.ProcessId -in $processes
            })
            $settings = $windows | Where-Object { !$_.Current.IsOffscreen } | Select-Object -First 1
            if ($settings) { break }
        }
        if (!$settings) { throw 'BLOCKED: Settings display page was not visible in the hosted desktop.' }
        $windowNum = $settings.Current.NativeWindowHandle
        if ($windowNum) { [DpiProbe]::SetForegroundWindow([IntPtr]::new($windowNum)) | Out-Null }
        $comboCond = New-Object System.Windows.Automation.PropertyCondition (
            [System.Windows.Automation.AutomationElement]::ControlTypeProperty,
            [System.Windows.Automation.ControlType]::ComboBox
        )
        $scaleBox = $null
        for ($i=0; $i -lt 15; $i++) {
            $combos = @($settings.FindAll($subtree,$comboCond))
            $matches = @($combos | Where-Object {
                $_.Current.IsEnabled -and
                ($_.Current.Name -match '(?i)^Scale$|change the size of text, apps, and other items|^(100|125|150|175|200)\s*%(\s*\(Recommended\))?$')
            })
            if ($matches.Count -eq 1) { $scaleBox = $matches[0]; break }
            Start-Sleep -Milliseconds 500
        }
        $combos | ForEach-Object { "$($_.Current.Name) | $($_.Current.AutomationId)" } |
            Set-Content (Join-Path $out 'display-comboboxes.txt')
        if (!$scaleBox) { throw "BLOCKED: could not uniquely identify the Windows Scale dropdown; matches: $($matches.Count)." }
        $expand = $null
        if ($scaleBox.TryGetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern,[ref]$expand)) {
            $expand.Expand()
        } else {
            $scaleBox.SetFocus()
            [System.Windows.Forms.SendKeys]::SendWait('%{DOWN}')
        }
        $option = $null
        $resultPattern = '^' + [string]$Scale + '\s*%(\s*\(Recommended\))?$'
        for ($i=0; $i -lt 16; $i++) {
            $options = @($scaleBox.FindAll($subtree,$any) | Where-Object {
                $_.Current.ControlType -in @([System.Windows.Automation.ControlType]::ListItem,
                                            [System.Windows.Automation.ControlType]::MenuItem) -and
                $_.Current.Name -match $resultPattern -and $_.Current.IsEnabled -and !$_.Current.IsOffscreen
            })
            if ($options.Count -eq 1) { $option = $options[0]; break }
            Start-Sleep -Milliseconds 300
        }
        if (!$option) { throw "BLOCKED: $Scale% is not an available unique choice in the Windows Scale dropdown." }
        $invoke = $null
        $select = $null
        if ($option.TryGetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern,[ref]$invoke)) {
            $invoke.Invoke()
        } elseif ($option.TryGetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern,[ref]$select)) {
            $select.Select()
        } else {
            $option.SetFocus()
            [System.Windows.Forms.SendKeys]::SendWait('{ENTER}')
        }
        for ($i=0; $i -lt 20; $i++) {
            if ([DpiProbe]::FreshWindowDpi() -eq $expectedDpi) { break }
            Start-Sleep -Milliseconds 500
        }
    }
    $got = [DpiProbe]::FreshWindowDpi()
    Write-Output "Probe window DPI after Settings: $got (GetDpiForSystem: $([DpiProbe]::GetDpiForSystem()))"
    if ($got -ne $expectedDpi) { throw "BLOCKED: the system displayed DPI $got, not the requested $expectedDpi; do not mark this scale passed." }
    "Scale=$Scale ExpectedDpi=$expectedDpi ActualProbeDpi=$got" |
        Set-Content (Join-Path $out 'system-scale.txt')
} finally { Stop-Transcript }
