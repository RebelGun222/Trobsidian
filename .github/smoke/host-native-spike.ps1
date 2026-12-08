$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'audit-webview-startup.ps1')
Require-DisposableNetworkRunner
$root = (Get-Location).Path
$out = Join-Path $root '.native-evidence'
$bin = Join-Path $env:RUNNER_TEMP 'trobsidian-native'
$vault = Join-Path $bin 'База с пробелом'
New-Item -ItemType Directory -Force $out,$bin | Out-Null
Start-Transcript -Path (Join-Path $out 'run.txt')
$auditBackup = $null
try {
  $exe = Join-Path $bin 'trorpad.exe'
  if (![IO.File]::Exists($env:TROB_SPIKE_HOST)) { throw 'Expected an opt-in host prototype reviewed in this workflow' }
  Copy-Item $env:TROB_SPIKE_HOST $exe
  $env:TROR_NATIVE_SPIKE='1'
  $env:TROR_NATIVE_SPIKE_TRACE='1'
  Remove-Item Env:TROR_WEBVIEW_SPIKE -ErrorAction SilentlyContinue
  $real = (Get-FileHash $exe -Algorithm SHA256).Hash
  Write-Output "Test host SHA256: $real"
  # Hosted Windows exposes OpenGL 1.1 only. Use application-local software
  # rendering in the disposable runner; never replace any system driver.
  $mesa = Join-Path $bin 'mesa.7z'
  Invoke-WebRequest 'https://github.com/pal1000/mesa-dist-win/releases/download/26.3.1/mesa3d-26.3.1-release-msvc.7z' -OutFile $mesa
  if ((Get-FileHash $mesa -Algorithm SHA256).Hash -ne '64e84cf13d67dd354640bf443ed0445e6a83afd06a5729f0750b3744d633b3f1') { throw 'Mesa archive SHA256 mismatch' }
  $mesaDir = Join-Path $bin 'mesa'
  & 7z x '-y' "-o$mesaDir" $mesa | Out-Null
  if ($LASTEXITCODE -ne 0) { throw 'Mesa extraction failed' }
  $gl = Get-ChildItem $mesaDir -Recurse -Filter 'opengl32.dll' | Where-Object { $_.DirectoryName -match '[\\/](x64|x86_64)$' } | Select-Object -First 1
  if (!$gl) { throw 'Mesa x64 OpenGL DLL not found' }
  Get-ChildItem $gl.DirectoryName -Filter '*.dll' | Copy-Item -Destination $bin
  $env:GALLIUM_DRIVER = 'llvmpipe'
  $env:LIBGL_ALWAYS_SOFTWARE = '1'
  Write-Output 'App-local Mesa llvmpipe installed in throwaway Windows runner.'
  $appdata = [Environment]::GetFolderPath('ApplicationData')
  $pluginDir = Join-Path $appdata 'tror\data\plugins\trobsidian'
  $version = (Get-Content (Join-Path $root 'plugin.json') -Raw | ConvertFrom-Json).version
  $zip = Join-Path $root ".baseline\trobsidian-$version.zip"
  if (!(Test-Path $zip)) { throw 'Expected package built in this workflow' }
  if ((Get-FileHash $zip -Algorithm SHA256).Hash -ne '2B8DA621A28F7B68ED16532E317585A3D5B9261F285D1C3AC0E9C0546AFBBEC9') {
    throw 'Pinned plug-in ZIP checksum mismatch'
  }
  New-Item -ItemType Directory -Force $pluginDir | Out-Null
  Expand-Archive -Path $zip -DestinationPath $pluginDir -Force
  $manifest = Get-Content (Join-Path $pluginDir 'plugin.json') -Raw | ConvertFrom-Json
  if ($manifest.id -ne 'trobsidian' -or $manifest.version -ne $version) { throw 'Unexpected plugin baseline' }
  Write-Output "Plugin package SHA256: $((Get-FileHash $zip).Hash)"
  node tests/reference/fixture.mjs create $vault | Set-Content (Join-Path $out 'before.json')
  if ($LASTEXITCODE -ne 0) { throw 'Fixture setup failed' }
  $note = Join-Path $vault 'План.md'
  $php = Join-Path $vault 'Index.php'
  '<?php echo 42;' | Set-Content -Encoding utf8 $php
  $phpSha = (Get-FileHash $php).Hash
  if ($manifest.panels.Count -ne 1 -or $manifest.panels[0].id -ne 'notes' -or
      $manifest.panels[0].dock -ne 'center' -or $manifest.commands.Count -or
      $manifest.settings.Count -or $manifest.events.Count) { throw 'Unexpected Plugins menu manifest' }
  Add-Type -AssemblyName System.Windows.Forms,System.Drawing
  Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class Stage0Ui {
  [StructLayout(LayoutKind.Sequential)] public struct Point {public int x,y;}
  [StructLayout(LayoutKind.Sequential)] public struct Rect {public int left,top,right,bottom;}
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hwnd);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  public delegate bool EnumWindowsProc(IntPtr hwnd,IntPtr data);
  [DllImport("user32.dll")] static extern bool EnumWindows(EnumWindowsProc callback,IntPtr data);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr hwnd);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd,out uint pid);
  [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr hwnd,System.Text.StringBuilder buf,int max);
  public static string Title(IntPtr hwnd) { var b=new System.Text.StringBuilder(512);GetWindowText(hwnd,b,b.Capacity);return b.ToString(); }
  public static IntPtr Editor(uint expectedPid) {
    IntPtr result=IntPtr.Zero;
    EnumWindows((hwnd,data) => {
      GetWindowThreadProcessId(hwnd,out uint pid);
      if(pid!=expectedPid || !IsWindowVisible(hwnd) || !Title(hwnd).EndsWith("TrorPad",StringComparison.Ordinal))return true;
      result=hwnd;return false;
    },IntPtr.Zero);
    return result;
  }
  [DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern int GetClassName(IntPtr hwnd,System.Text.StringBuilder buf,int max);
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr hwnd,IntPtr insert,int x,int y,int w,int h,uint flags);
  public static string ClassName(IntPtr hwnd){var b=new System.Text.StringBuilder(100);GetClassName(hwnd,b,b.Capacity);return b.ToString();}

  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hwnd,out Rect r);
  [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr hwnd,out Rect r);
  [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr hwnd,ref Point p);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x,int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint flags,uint x,uint y,uint button,UIntPtr extra);
  [DllImport("user32.dll")] public static extern void keybd_event(byte key,byte scan,uint flag,UIntPtr extra);
  [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr hwnd);
  [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr ctx);
  [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr ctx);
  public static void Wheel(IntPtr hwnd,int x,int y,int steps) {
    Point p=new Point{x=x,y=y};
    if(!ClientToScreen(hwnd,ref p) || !SetCursorPos(p.x,p.y)) throw new Exception("wheel origin");
    System.Threading.Thread.Sleep(180);
    for(int i=0;i<steps;i++){
      mouse_event(0x0800,0,0,unchecked((uint)-120),UIntPtr.Zero);
      System.Threading.Thread.Sleep(100);
    }
  }
  public static void Click(IntPtr hwnd,int x,int y,int times) {
    Point p=new Point{x=x,y=y};if(!ClientToScreen(hwnd,ref p))throw new Exception("client origin");
    SetCursorPos(p.x,p.y);System.Threading.Thread.Sleep(180);
    for(int i=0;i<times;i++){
      mouse_event(2,0,0,0,UIntPtr.Zero);System.Threading.Thread.Sleep(75);mouse_event(4,0,0,0,UIntPtr.Zero);
      if(i+1<times)System.Threading.Thread.Sleep(85);
    }
  }
}
'@
  [Stage0Ui]::SetProcessDpiAwarenessContext([IntPtr]::new(-4)) | Out-Null
  [Stage0Ui]::SetThreadDpiAwarenessContext([IntPtr]::new(-4)) | Out-Null

  $auditBackup = Join-Path $env:RUNNER_TEMP ("trobsidian-native-audit-$PID.csv")
  $auditStart = Start-StartupAudit $auditBackup
  $auditControls = Send-LoopbackControls
  $app = Start-Process -FilePath $exe -ArgumentList @("`"$vault`"", "`"$php`"", "`"$note`"") -PassThru -RedirectStandardError (Join-Path $out 'app-stderr.txt')
  try {
    $h = [IntPtr]::Zero
    for ($i=0; $i -lt 35; $i++) {
      $app.Refresh()
      if ($app.HasExited) { throw "TrorPad exited with $($app.ExitCode)" }
      $h = [Stage0Ui]::Editor($app.Id)
      if ($h -ne [IntPtr]::Zero) { break }
      Start-Sleep -Seconds 1
    }
    if ($h -eq [IntPtr]::Zero) { throw 'No interactive TrorPad window in Windows runner' }
    $screen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $dpi = [Stage0Ui]::GetDpiForWindow($h)
    Write-Output "Editor $h, class $([Stage0Ui]::ClassName($h)), title $([Stage0Ui]::Title($h)), DPI $dpi, screen $screen"
    if ($dpi -ne 96) { throw "Expected actual window DPI 96, got $dpi" }
    function Capture($name) {
      $r = New-Object Stage0Ui+Rect
      if (![Stage0Ui]::GetWindowRect($h,[ref]$r)) { throw 'Window not visible' }
      $left = [Math]::Max($screen.Left,$r.left)
      $top = [Math]::Max($screen.Top,$r.top)
      $width = [Math]::Min($screen.Right,$r.right)-$left
      $height = [Math]::Min($screen.Bottom,$r.bottom)-$top
      if ($width -lt 300 -or $height -lt 250) { throw 'Window capture too small' }
      $bmp = [System.Drawing.Bitmap]::new($width,$height)
      $g = [System.Drawing.Graphics]::FromImage($bmp)
      try {
        $g.CopyFromScreen($left,$top,0,0,$bmp.Size)
        $bmp.Save((Join-Path $out $name),[System.Drawing.Imaging.ImageFormat]::Png)
      } finally { $g.Dispose(); $bmp.Dispose() }
    }
    [Stage0Ui]::SetForegroundWindow($h) | Out-Null
    Start-Sleep -Seconds 2
    if (![Stage0Ui]::SetWindowPos($h,[IntPtr]::Zero,0,0,960,700,4)) { throw "Could not size the editor window" }
    Start-Sleep -Seconds 1
    if ([Stage0Ui]::GetForegroundWindow() -ne $h) {
      [Stage0Ui]::Click($h,160,-10,1)
      Start-Sleep -Milliseconds 450
    }
    function Click($x,$y) {
      $client = New-Object Stage0Ui+Rect
      if (![Stage0Ui]::GetClientRect($h,[ref]$client) -or $x -lt 0 -or $y -lt 0 -or
          $x -ge $client.right -or $y -ge $client.bottom) { throw "Point outside test editor client: $x,$y" }
      if ([Stage0Ui]::GetForegroundWindow() -ne $h) {
        Capture 'editor-not-foreground.png'
        throw "Editor lost foreground before input at $x,$y"
      }
      $scale = $dpi / 96.0
      [Stage0Ui]::Click($h,[int]($x*$scale),[int]($y*$scale),1)
      Start-Sleep -Milliseconds 650
    }
    function Write-ClipboardText($value) {
      [System.Windows.Forms.Clipboard]::SetText($value)
      [System.Windows.Forms.SendKeys]::SendWait('^v')
      Start-Sleep -Milliseconds 300
    }
    function Require-FocusedText($expected, $stage, [switch]$Exact, [switch]$ReturnValue) {
      [System.Windows.Forms.Clipboard]::SetText('sentinel before copy')
      [System.Windows.Forms.SendKeys]::SendWait('^a')
      [System.Windows.Forms.SendKeys]::SendWait('^c')
      Start-Sleep -Milliseconds 300
      $actual = [System.Windows.Forms.Clipboard]::GetText()
      if ($Exact) { $matchesText = $actual -ceq $expected }
      else { $matchesText = $actual.Contains($expected) }
      if (!$matchesText) {
        Capture ("failed-focus-" + $stage + ".png")
        throw "Expected focused control contents at $stage"
      }
      if ($ReturnValue) { return $actual }
    }
    function Require-DirtyPhpTitle($stage) {
      $expected = '● Index.php — TrorPad'
      for ($i=0; $i -lt 12; $i++) {
        $title = [Stage0Ui]::Title($h)
        if ($title -ceq $expected) {
          Write-Output "Unsaved PHP title confirmed at ${stage}: $title"
          return
        }
        Start-Sleep -Milliseconds 250
      }
      Capture ("failed-native-title-" + $stage + ".png")
      throw "Expected '$expected' at ${stage}; found '$title'"
    }
    function Wait-NativeFixture([bool]$editing,[int]$minOffset=0) {
      for ($attempt=0; $attempt -lt 24; $attempt++) {
        $raw = [string](Get-Content (Join-Path $out 'app-stderr.txt') -Raw)
        $matches = [regex]::Matches($raw,'\[trob-native\] editing=(true|false) toggle=(-?\d+),(-?\d+) viewport=(-?\d+),(-?\d+) scroll=(\d+)')
        if ($matches.Count) {
          $parts = $matches[$matches.Count-1].Groups
          if (($parts[1].Value -eq 'true') -eq $editing -and [int]$parts[6].Value -ge $minOffset) {
            return [pscustomobject]@{
              X=[int]$parts[2].Value; Y=[int]$parts[3].Value
              Vx=[int]$parts[4].Value; Vy=[int]$parts[5].Value; Offset=[int]$parts[6].Value
            }
          }
        }
        Start-Sleep -Milliseconds 250
      }
      Capture "failed-fixture-$editing-$minOffset.png"
      throw "Expected native fixture editing=$editing offset>=$minOffset"
    }
    $report = [ordered]@{ Painting=$false; Scrolling=$false; DraftRoundTrip=$false; CtrlS=$null; CtrlW=$null; ExactDirtyPhp=$false; UnchangedDisk=$false }
    try {
      Click 318 54
      Click 360 133
      [System.Windows.Forms.SendKeys]::SendWait('^{END}')
      Write-ClipboardText ' // unsaved native probe'
      Require-DirtyPhpTitle 'before-pane'
      $beforeNative = Require-FocusedText 'unsaved native probe' 'before-pane' -ReturnValue
      if (!$beforeNative.Contains('<?php echo 42;')) { throw 'Synthetic PHP header not in edited buffer' }
      [System.Windows.Forms.SendKeys]::SendWait('{RIGHT}')
      Capture '01-dirty-native-php.png'
      Click 359 18
      Capture '02-menu.png'
      Click 379 51
      $read = Wait-NativeFixture $false
      Capture '03-native-fixture-reading.png'
      if ((Get-FileHash (Join-Path $out '01-dirty-native-php.png')).Hash -eq
          (Get-FileHash (Join-Path $out '03-native-fixture-reading.png')).Hash) { throw 'Native fixture did not repaint editor' }
      $report.Painting = $true
      Start-Sleep -Seconds 8
      $auditEnd = (Get-WinEvent -LogName Security -MaxEvents 1).RecordId
      $audit = Measure-StartupAudit $auditStart $auditEnd $app.Id $auditControls
      $audit | ConvertTo-Json -Depth 4 | Set-Content (Join-Path $out 'startup-network.json')
      Restore-StartupAudit $auditBackup
      $auditBackup = $null

      if ([Stage0Ui]::GetForegroundWindow() -ne $h) { throw 'Editor not foreground for wheel' }
      [Stage0Ui]::Wheel($h,$read.Vx,$read.Vy,8)
      $scrolled = Wait-NativeFixture $false ($read.Offset+150)
      Capture '04-native-fixture-scrolled.png'
      $report.Scrolling = $true
      Write-Output "Native wheel offset: $($read.Offset) -> $($scrolled.Offset) pixels."

      Click $scrolled.X $scrolled.Y
      $edit = Wait-NativeFixture $true
      Require-FocusedText '# Synthetic note' 'native-editor-initial'
      $probeText = 'Черновик внутри Trobsidian'
      Write-ClipboardText $probeText
      Require-FocusedText $probeText 'native-editor-typed' -Exact
      Capture '05-native-fixture-edited.png'
      Click $edit.X $edit.Y
      $read = Wait-NativeFixture $false
      Click $read.X $read.Y
      $edit = Wait-NativeFixture $true
      Require-FocusedText $probeText 'native-editor-reopened' -Exact
      $report.DraftRoundTrip = $true

      $problems = [Collections.Generic.List[string]]::new()
      foreach ($key in @('s','w')) {
        $name = if ($key -eq 's') { 'CtrlS' } else { 'CtrlW' }
        $report[$name] = $false
        try {
          Require-FocusedText $probeText "native-editor-before-$name" -Exact
          [System.Windows.Forms.SendKeys]::SendWait("^$key")
          Start-Sleep -Milliseconds 400
          Require-FocusedText $probeText "native-editor-after-$name" -Exact
          if ((Get-FileHash $php).Hash -ne $phpSha) { throw "$name changed synthetic PHP on disk" }
          $report[$name] = $true
        } catch {
          $problems.Add($_.Exception.Message)
          Capture "shortcut-$name.png"
        }
      }
      Click 318 54
      Require-DirtyPhpTitle 'after-pane-shortcuts'
      Click 360 133
      Require-FocusedText $beforeNative 'after-pane-shortcuts' -Exact
      $report.ExactDirtyPhp = $true
      Capture '06-php-returned-dirty.png'
      node tests/reference/fixture.mjs verify $vault | Set-Content (Join-Path $out 'after.json')
      if ($LASTEXITCODE -ne 0 -or (Get-FileHash $php).Hash -ne $phpSha) { throw 'Synthetic file changed' }
      $report.UnchangedDisk = $true
      if (!$audit.HostObserved -or !$audit.TcpControl -or !$audit.UdpControl) { $problems.Add('Startup trace was not calibrated') }
      if ($audit.RuntimeProcesses -or $audit.RuntimeOutsideLoopback) { $problems.Add('Native fixture started a WebView Runtime process') }
      if ($problems.Count) { throw ($problems -join '; ') }
    } finally { $report | ConvertTo-Json | Set-Content (Join-Path $out 'desktop-checks.json') }
  } finally {
    if (!$app.HasExited) { Stop-Process -Id $app.Id -ErrorAction SilentlyContinue }
    if (Test-Path (Join-Path $out 'app-stderr.txt')) { Get-Content (Join-Path $out 'app-stderr.txt') }
  }
} finally {
  try { if ($auditBackup) { Restore-StartupAudit $auditBackup } }
  finally { Stop-Transcript }
}
