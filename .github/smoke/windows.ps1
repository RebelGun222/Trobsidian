$ErrorActionPreference = 'Stop'
$root = (Get-Location).Path
$out = Join-Path $root '.evidence'
$bin = Join-Path $env:RUNNER_TEMP 'trobsidian-stage0'
$vault = Join-Path $bin 'Vault'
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
  $version = (Get-Content (Join-Path $root 'plugin.json') -Raw | ConvertFrom-Json).version
  $zip = Join-Path $root ".baseline\trobsidian-$version.zip"
  if (!(Test-Path $zip)) { throw 'Expected package built in this workflow' }
  New-Item -ItemType Directory -Force $pluginDir | Out-Null
  Expand-Archive -Path $zip -DestinationPath $pluginDir -Force
  $manifest = Get-Content (Join-Path $pluginDir 'plugin.json') -Raw | ConvertFrom-Json
  if ($manifest.id -ne 'trobsidian' -or $manifest.version -ne $version) { throw 'Unexpected plugin baseline' }
  Write-Output "Plugin package SHA256: $((Get-FileHash $zip).Hash)"
  $note = Join-Path $vault 'Plan.md'
  @'
# План разработки

Trobsidian открывает заметку для **чтения**.
Продолжение остаётся в одном абзаце.

## Задачи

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
  public static void Click(IntPtr hwnd,int x,int y) {
    Point p=new Point{x=x,y=y};if(!ClientToScreen(hwnd,ref p))throw new Exception("client origin");
    SetCursorPos(p.x,p.y);System.Threading.Thread.Sleep(180);
    mouse_event(2,0,0,0,UIntPtr.Zero);System.Threading.Thread.Sleep(90);mouse_event(4,0,0,0,UIntPtr.Zero);
  }
}
'@
  [Stage0Ui]::SetProcessDpiAwarenessContext([IntPtr]::new(-4)) | Out-Null
  [Stage0Ui]::SetThreadDpiAwarenessContext([IntPtr]::new(-4)) | Out-Null
  $app = Start-Process -FilePath $exe -ArgumentList @("`"$vault`"", "`"$note`"") -PassThru -RedirectStandardError (Join-Path $out 'app-stderr.txt')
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
    Capture '01-source-at-start.png'
    [Stage0Ui]::Keys(17,18,77)
    Start-Sleep -Seconds 2
    Capture '02-reading.png'
    $scale = $dpi / 96.0
    [Stage0Ui]::Click($h,[int](435*$scale),[int](93*$scale))
    Start-Sleep -Seconds 2
    Capture '03-files.png'
    [Stage0Ui]::Click($h,[int](490*$scale),[int](93*$scale))
    Start-Sleep -Seconds 1
    Capture '04-menu.png'
    [System.Windows.Forms.SendKeys]::SendWait('{ESC}')
    Start-Sleep -Seconds 1
    [Stage0Ui]::Keys(17,18,77)
    Start-Sleep -Seconds 1
    [Stage0Ui]::Click($h,[int](367*$scale),[int](93*$scale))
    Start-Sleep -Seconds 2
    Capture '05-md-no-duplicate.png'
    [Stage0Ui]::Click($h,[int](305*$scale),[int](53*$scale))
    Start-Sleep -Seconds 1
    Capture '06-existing-source.png'
    if ((Get-FileHash $note).Hash -ne $before) { throw 'Viewing changed the fixture' }
    Write-Output 'Fixture digest unchanged. Inspect the screenshots to verify the visual assertions.'
  } finally { if (Test-Path (Join-Path $out 'app-stderr.txt')) { Get-Content (Join-Path $out 'app-stderr.txt') }; if (!$app.HasExited) { Stop-Process -Id $app.Id -ErrorAction SilentlyContinue } }
} finally { Stop-Transcript }
