$ErrorActionPreference = 'Stop'
$root = (Get-Location).Path
$out = Join-Path $root '.workspace-evidence'
$bin = Join-Path $env:RUNNER_TEMP 'trobsidian-isolated'
$vault = Join-Path $bin 'База с пробелом'
New-Item -ItemType Directory -Force $out,$bin | Out-Null
Start-Transcript -Path (Join-Path $out 'run.txt')
try {
  $release = 'https://github.com/Jozef2J/tror/releases/download/v0.54.0'
  $exe = Join-Path $bin 'trorpad.exe'
  Invoke-WebRequest "$release/trorpad.exe" -OutFile $exe
  # Published SHA256SUMS at the pinned upstream tag.
  $expected = '173891f0c08ce9e5ee30f00174bb39e27b21596e1641477279ed7c073d52ef07'
  $real = (Get-FileHash $exe -Algorithm SHA256).Hash
  if (!$expected -or $real -ne $expected) { throw "Official Windows executable checksum mismatch. Expected $expected, got $real" }
  Write-Output "Official TrorPad SHA256: $real"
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
  [DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern int GetClassName(IntPtr hwnd,System.Text.StringBuilder buf,int max);
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr hwnd,IntPtr insert,int x,int y,int w,int h,uint flags);
  public static string ClassName(IntPtr hwnd){var b=new System.Text.StringBuilder(100);GetClassName(hwnd,b,b.Capacity);return b.ToString();}

  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hwnd,out Rect r);
  [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr hwnd,ref Point p);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x,int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint flags,uint x,uint y,uint button,UIntPtr extra);
  [DllImport("user32.dll")] public static extern void keybd_event(byte key,byte scan,uint flag,UIntPtr extra);
  [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr hwnd);
  [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr ctx);
  [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr ctx);
  public static void Keys(byte mod1, byte mod2, byte key) {
    keybd_event(mod1,0,0,UIntPtr.Zero);keybd_event(mod2,0,0,UIntPtr.Zero);
    keybd_event(key,0,0,UIntPtr.Zero);keybd_event(key,0,2,UIntPtr.Zero);
    keybd_event(mod2,0,2,UIntPtr.Zero);keybd_event(mod1,0,2,UIntPtr.Zero);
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
  $app = Start-Process -FilePath $exe -ArgumentList @("`"$vault`"", "`"$php`"", "`"$note`"") -PassThru -RedirectStandardError (Join-Path $out 'app-stderr.txt')
  try {
    for ($i=0; $i -lt 35; $i++) {
      $app.Refresh()
      if ($app.HasExited) { throw "TrorPad exited with $($app.ExitCode)" }
      if ($app.MainWindowHandle -ne [IntPtr]::Zero) { break }
      Start-Sleep -Seconds 1
    }
    $h = $app.MainWindowHandle
    if ($h -eq [IntPtr]::Zero) { throw 'No interactive TrorPad window in Windows runner' }
    $screen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $dpi = [Stage0Ui]::GetDpiForWindow($h)
    Write-Output "Window $h, DPI $dpi, screen $screen"
    if ($env:TROB_EXPECT_DPI -and $dpi -ne [int]$env:TROB_EXPECT_DPI) {
      throw "Expected actual window DPI $env:TROB_EXPECT_DPI, got $dpi. No scaled result claimed."
    }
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
    [Stage0Ui]::SetWindowPos($h,[IntPtr]::Zero,0,0,960,700,4) | Out-Null
    Start-Sleep -Seconds 1
    function Click($x,$y) {
      $scale = $dpi / 96.0
      [Stage0Ui]::Click($h,[int]($x*$scale),[int]($y*$scale),1)
      Start-Sleep -Milliseconds 850
    }
    function Different($a,$b) {
      if ((Get-FileHash (Join-Path $out $a)).Hash -eq (Get-FileHash (Join-Path $out $b)).Hash) {
        throw "$a and $b are identical; input may not have reached the desktop"
      }
    }
    function Require-ReadingBody($before, $after) {
      $blank = [System.Drawing.Bitmap]::new((Join-Path $out $before))
      $reading = [System.Drawing.Bitmap]::new((Join-Path $out $after))
      try {
        if ($blank.Size -ne $reading.Size) { throw 'Reading evidence changed window size' }
        $changed = 0
        # Compare the content body, not the input, cursor, or button state.
        for ($y=[int]($blank.Height*0.54); $y -lt [int]($blank.Height*0.86); $y+=2) {
          for ($x=[int]($blank.Width*0.31); $x -lt [int]($blank.Width*0.97); $x+=2) {
            $a = $blank.GetPixel($x,$y)
            $b = $reading.GetPixel($x,$y)
            if (([Math]::Abs($a.R-$b.R)+[Math]::Abs($a.G-$b.G)+[Math]::Abs($a.B-$b.B)) -gt 100) { $changed++ }
          }
        }
        Write-Output "Changed content samples for ${after}: $changed"
        if ($changed -lt 50) { throw "$after has no evidence of a rendered note body" }
      } finally { $blank.Dispose(); $reading.Dispose() }
    }
    Capture '01-native.png'
    Click 359 18
    Capture '02-menu.png'
    Click 379 51
    Capture '03-single-pane.png'
    Click 390 160
    Capture '04-bound.png'
    Click 450 193
    [System.Windows.Forms.Clipboard]::SetText('План.md')
    [System.Windows.Forms.SendKeys]::SendWait('^v')
    Start-Sleep -Milliseconds 700
    $openButtonX = if ($dpi -eq 120) { 290 } else { 360 }
    Click $openButtonX 227
    Capture '05-reading.png'
    # The left dock boundary is not linear in DPI. Calibrate the native PHP
    # tab center from images of the pinned host and exact test window size.
    # Require the app title as evidence of actual focus; don't just diff PNGs.
    $nativeTabX = switch ($dpi) { 120 { 320 } 144 { 435 } default { 318 } }
    [Stage0Ui]::Click($h, $nativeTabX, [int](53 * $dpi / 96.0), 1)
    Capture '06a-after-tab-click.png'
    for ($i=0; $i -lt 16; $i++) {
      Start-Sleep -Milliseconds 250
      $app.Refresh()
      if ($app.MainWindowTitle -match '^Index\.php') { break }
    }
    if ($app.MainWindowTitle -notmatch '^Index\.php') {
      throw "Expected the native PHP buffer; current window title: $($app.MainWindowTitle)"
    }
    Capture '06-php.png'
    Click 359 18
    Click 379 51
    Capture '07-refocused.png'
    Different '01-native.png' '03-single-pane.png'
    Different '03-single-pane.png' '04-bound.png'
    Require-ReadingBody '04-bound.png' '05-reading.png'
    Require-ReadingBody '04-bound.png' '07-refocused.png'
    Different '05-reading.png' '06-php.png'
    Different '06-php.png' '07-refocused.png'
    node tests/reference/fixture.mjs verify $vault | Set-Content (Join-Path $out 'after.json')
    if ($LASTEXITCODE -ne 0 -or (Get-FileHash $php).Hash -ne $phpSha) { throw 'Native file changed' }
    Write-Output 'Fixture bytes unchanged. Review 02, 05 and 07 for one real menu entry and pane, rich reading text and unchanged note selection.'
  } finally { if (Test-Path (Join-Path $out 'app-stderr.txt')) { Get-Content (Join-Path $out 'app-stderr.txt') }; if (!$app.HasExited) { Stop-Process -Id $app.Id -ErrorAction SilentlyContinue } }
} finally { Stop-Transcript }
