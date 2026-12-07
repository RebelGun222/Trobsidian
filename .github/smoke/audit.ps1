$ErrorActionPreference = 'Stop'
$root = (Get-Location).Path
$out = Join-Path $root '.evidence'
$bin = Join-Path $env:RUNNER_TEMP 'trobsidian-stage0'
$vault = Join-Path $bin 'База с пробелом'
New-Item -ItemType Directory -Force $out,$bin,$vault | Out-Null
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
  $version = '0.8.0-rc.3'
  $zip = Join-Path $root ".baseline\trobsidian-$version.zip"
  if (!(Test-Path $zip)) { throw 'Expected package built in this workflow' }
  New-Item -ItemType Directory -Force $pluginDir | Out-Null
  Expand-Archive -Path $zip -DestinationPath $pluginDir -Force
  $manifest = Get-Content (Join-Path $pluginDir 'plugin.json') -Raw | ConvertFrom-Json
  if ($manifest.id -ne 'trobsidian' -or $manifest.version -ne $version) { throw 'Unexpected plugin baseline' }
  Write-Output "Plugin package SHA256: $((Get-FileHash $zip).Hash)"
  $note = Join-Path $vault '10-План.MD'
  $php = Join-Path $vault '00-Index.php'
  $outside = Join-Path $bin 'Заметка вне базы.markdown'
  '# ВНЕ БАЗЫ' | Set-Content -Encoding utf8 $outside
  '<?php echo 42;' | Set-Content -Encoding utf8 $php
  @'
---
tags: [проект, тест]
status: draft
---

# План разработки 🧪

Trobsidian открывает заметку для **чтения** и *курсива*.
Продолжение остаётся в одном абзаце.

Задачи
------

1. Навигация
   - Вложенный пункт
2. Проверка таблиц

- [x] Сборка
- [ ] Проверка Windows

> Документ остаётся в центре.

| Задача | Результат |
| --- | --- |
| Markdown | Готово |
| Ссылки | [[Справка]] |

'@ | Set-Content -Encoding utf8 $note
  $before = (Get-FileHash $note).Hash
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
  public static void ScrollTop(IntPtr hwnd,int x,int y) {
    Point p=new Point{x=x,y=y};if(!ClientToScreen(hwnd,ref p))throw new Exception("client origin");
    SetCursorPos(p.x,p.y);System.Threading.Thread.Sleep(180);
    for(int i=0;i<5;i++){mouse_event(0x800,0,0,120,UIntPtr.Zero);System.Threading.Thread.Sleep(65);}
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
  $app = Start-Process -FilePath $exe -ArgumentList @("`"$vault`"", "`"$php`"") -PassThru -RedirectStandardError (Join-Path $out 'app-stderr.txt')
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
    Capture '01-php-no-reading.png'
    $scale = $dpi / 96.0
    [Stage0Ui]::Click($h,[int](65*$scale),[int](168*$scale),2)
    Start-Sleep -Seconds 2
    Capture '02-reader-dark-100.png'
    [Stage0Ui]::Click($h,[int](925*$scale),[int](18*$scale),1)
    Start-Sleep -Seconds 1
    Capture '03-reader-theme.png'
    [Stage0Ui]::SetWindowPos($h,[IntPtr]::Zero,0,0,795,700,4) | Out-Null
    Start-Sleep -Seconds 1
    Capture '04-reader-narrow.png'
    [Stage0Ui]::SetWindowPos($h,[IntPtr]::Zero,0,0,960,700,4) | Out-Null
    Start-Sleep -Seconds 1
    [Stage0Ui]::Click($h,[int](367*$scale),[int](93*$scale),1)
    Start-Sleep -Seconds 1
    Capture '05-md-in-place.png'
    $panelText = (Get-Content $note -Raw) + [Environment]::NewLine + 'WINQA-IN-PANEL'
    [Stage0Ui]::Click($h,[int](496*$scale),[int](230*$scale),1)
    [System.Windows.Forms.Clipboard]::SetText($panelText)
    [System.Windows.Forms.SendKeys]::SendWait('^a')
    [System.Windows.Forms.SendKeys]::SendWait('^v')
    Start-Sleep -Seconds 1
    Capture '05a-source-buffer-dirty.png'
    # Pasting a long note scrolls the toolbar out of view. Return to the top
    # while the field still owns the caret, then use the visible Apply button.
    [System.Windows.Forms.SendKeys]::SendWait('^{HOME}')
    [Stage0Ui]::ScrollTop($h,[int](480*$scale),[int](110*$scale))
    Start-Sleep -Seconds 1
    Capture '05a-apply-visible.png'
    [Stage0Ui]::Click($h,[int](345*$scale),[int](181*$scale),1)
    Start-Sleep -Seconds 1
    if ((Get-FileHash $note).Hash -ne $before) { throw 'Panel edit must not write the disk before Ctrl+S' }
    [System.Windows.Forms.SendKeys]::SendWait('^s')
    Start-Sleep -Seconds 1
    if ((Get-Content $note -Raw) -notmatch 'WINQA-IN-PANEL') { throw 'Panel edit did not save to the original Markdown' }
    $before = (Get-FileHash $note).Hash
    Capture '05b-source-buffer-saved.png'
    [Stage0Ui]::Click($h,[int](410*$scale),[int](53*$scale),1)
    Start-Sleep -Seconds 1
    Capture '06-source-tab.png'
    [System.Windows.Forms.SendKeys]::SendWait('^{END}')
    [System.Windows.Forms.SendKeys]::SendWait('{ENTER}WINQA-EDIT')
    Start-Sleep -Seconds 1
    if ((Get-FileHash $note).Hash -ne $before) { throw 'Fixture changed before explicit save' }
    [System.Windows.Forms.SendKeys]::SendWait('^s')
    Start-Sleep -Seconds 1
    if ((Get-Content $note -Raw) -notmatch 'WINQA-EDIT') { throw 'Expected native edit was not saved to the original Markdown' }
    [Stage0Ui]::Keys(17,18,77)
    Start-Sleep -Seconds 1
    Capture '07-reading-after-save.png'
    [Stage0Ui]::Click($h,[int](425*$scale),[int](93*$scale),1)
    Start-Sleep -Seconds 1
    Capture '07a-context-control.png'
    [Stage0Ui]::Click($h,[int](110*$scale),[int](235*$scale),1)
    Start-Sleep -Seconds 1
    Capture '07b-context-dropdown.png'
    [Stage0Ui]::Click($h,[int](100*$scale),[int](264*$scale),1)
    Start-Sleep -Seconds 1
    Capture '07c-properties.png'
    [System.Windows.Forms.SendKeys]::SendWait('^o')
    Start-Sleep -Seconds 2
    $dialog = [Stage0Ui]::GetForegroundWindow()
    if ([Stage0Ui]::ClassName($dialog) -eq '#32770') {
      [System.Windows.Forms.Clipboard]::SetText($outside)
      [System.Windows.Forms.SendKeys]::SendWait('^v{ENTER}')
      Start-Sleep -Seconds 2
      Capture '08-file-dialog-outside-vault.png'
    } else { Write-Output "File dialog not detected: $([Stage0Ui]::ClassName($dialog))" }
    # UI scale of TrorPad, not Windows monitor DPI. Confirm the value
    # visually in the settings screenshot before considering it a pass.
    [System.Windows.Forms.SendKeys]::SendWait('^,')
    Start-Sleep -Seconds 1
    [Stage0Ui]::Click($h,[int](343*$scale),[int](166*$scale),1)
    Start-Sleep -Seconds 1
    Capture '09-scale-control-100.png'
    [Stage0Ui]::Click($h,[int](706*$scale),[int](337*$scale),1)
    [System.Windows.Forms.SendKeys]::SendWait('^a')
    [System.Windows.Forms.SendKeys]::SendWait('1.25{ENTER}')
    Start-Sleep -Seconds 1
    Capture '10-scale-control-125.png'
    [Stage0Ui]::Keys(17,18,77)
    Start-Sleep -Seconds 1
    Capture '11-reading-ui-scale-125.png'
    [System.Windows.Forms.SendKeys]::SendWait('^,')
    Start-Sleep -Seconds 1
    Capture '12-reopen-fonts.png'
    [Stage0Ui]::Click($h,[int](622*$scale),[int](469*$scale),1)
    [System.Windows.Forms.SendKeys]::SendWait('^a')
    [System.Windows.Forms.SendKeys]::SendWait('1.50{ENTER}')
    Start-Sleep -Seconds 1
    Capture '13-scale-control-150.png'
    [Stage0Ui]::Keys(17,18,77)
    Start-Sleep -Seconds 1
    Capture '14-reading-ui-scale-150.png'
    Write-Output 'Panel and native edits saved only after Ctrl+S. Inspect the screenshots to verify visual assertions.'
  } finally { if (Test-Path (Join-Path $out 'app-stderr.txt')) { Get-Content (Join-Path $out 'app-stderr.txt') }; if (!$app.HasExited) { Stop-Process -Id $app.Id -ErrorAction SilentlyContinue } }
} finally { Stop-Transcript }
