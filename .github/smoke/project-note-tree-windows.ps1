param([switch]$NativeVault,[switch]$NoProject,[switch]$ReaderHistory,[switch]$InstallZip,[switch]$Outline,[switch]$ActionAudit,[ValidateSet(96,120,144)][int]$ExpectedDpi=96)
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_ENVIRONMENT -cne 'github-hosted') {
  throw 'Desktop smoke runs on a disposable GitHub-hosted runner'
}
$root = (Get-Location).Path
if ($ReaderHistory -and (!$NativeVault -or !$NoProject)) { throw 'ReaderHistory requires NativeVault and NoProject' }
if ($InstallZip -and (!$NativeVault -or !$NoProject)) { throw 'InstallZip requires NativeVault and NoProject' }
if ($Outline -and !$ReaderHistory) { throw 'Outline requires ReaderHistory' }
if ($ActionAudit -and (!$NativeVault -or $NoProject)) { throw 'ActionAudit requires the open-project native vault lane' }
$evidenceName = if ($ReaderHistory) { '.reader-history-evidence' } elseif ($NoProject) { '.vault-no-project-evidence' } elseif ($NativeVault) { '.vault-evidence' } else { '.tree-evidence' }
$out = Join-Path $root $evidenceName
$bin = Join-Path $env:RUNNER_TEMP ("trobsidian-" + $evidenceName.TrimStart('.'))
$vault = Join-Path $bin 'База с пробелом'
New-Item -ItemType Directory -Force $out,$bin | Out-Null
Start-Transcript -Path (Join-Path $out 'run.txt')
try {
  $exe = Join-Path $bin 'trorpad.exe'
  if (![IO.File]::Exists($env:TROB_SPIKE_HOST)) { throw 'Expected an opt-in host prototype reviewed in this workflow' }
  Copy-Item $env:TROB_SPIKE_HOST $exe
  $env:TROR_TREE_SMOKE = '1'
  $real = (Get-FileHash $exe -Algorithm SHA256).Hash
  Write-Output "Test host SHA256: $real"
  $real | Set-Content (Join-Path $out "host-sha256.txt")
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
  $stock = Join-Path $appdata 'tror\data'
  $stockMarker = Join-Path $stock 'trobsidian-preview-stock-sentinel.txt'
  New-Item -ItemType Directory -Force $stock | Out-Null
  if (!(Test-Path -LiteralPath $stockMarker)) {
    New-Item -ItemType File -Path $stockMarker -Value 'Synthetic stock state, keep unchanged' | Out-Null
  } elseif (!(Test-Path -LiteralPath $stockMarker -PathType Leaf)) {
    throw 'The stock profile sentinel is not a file'
  }
  function Profile-Hashes($dir) {
    @(Get-ChildItem -LiteralPath $dir -File -Recurse | Sort-Object FullName | ForEach-Object {
      '{0}:{1}' -f $_.FullName.Substring($dir.Length), (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash
    }) -join "`n"
  }
  $stockBefore = Profile-Hashes $stock
  $pluginDir = Join-Path $appdata 'trobsidian-for-windows-preview\data\plugins\trobsidian'
  $version = (Get-Content (Join-Path $root 'plugin.json') -Raw | ConvertFrom-Json).version
  $zip = Join-Path $root ".baseline\Trobsidian for windows $version.zip"
  if (!(Test-Path -LiteralPath $zip)) { throw 'Expected same-run tested plugin package' }
  $pluginHash = (Get-FileHash $zip -Algorithm SHA256).Hash
  $pluginHash | Set-Content (Join-Path $out 'plugin-sha256.txt')
  Write-Output "Plugin package SHA256: $pluginHash"
  if ($InstallZip) {
    if (Test-Path -LiteralPath $pluginDir) { throw 'ZIP install requires a clean preview profile' }
    $manifest = Get-Content (Join-Path $root 'plugin.json') -Raw | ConvertFrom-Json
  } else {
    New-Item -ItemType Directory -Force $pluginDir | Out-Null
    Expand-Archive -Path $zip -DestinationPath $pluginDir -Force
    $manifest = Get-Content (Join-Path $pluginDir 'plugin.json') -Raw | ConvertFrom-Json
  }
  if ($manifest.id -ne 'trobsidian' -or $manifest.version -ne $version) { throw 'Unexpected plugin baseline' }
  Write-Output "Plugin package SHA256: $((Get-FileHash $zip).Hash)"
  node tests/reference/fixture.mjs create $vault | Set-Content (Join-Path $out 'before.json')
  if ($LASTEXITCODE -ne 0) { throw 'Fixture setup failed' }
  $note = Join-Path $vault 'План.md'
  $php = Join-Path $vault 'Index.php'
  '<?php echo 42;' | Set-Content -Encoding utf8 $php
  $phpSha = (Get-FileHash $php).Hash
  $separateB = Join-Path $bin 'Отдельная база Б'
  $separateC = Join-Path $bin 'Отдельная база В'
  $nativeOpenMd = Join-Path $separateC 'A20-Preview.md'
  if ($NativeVault) {
    node tests/reference/fixture.mjs create $separateB | Set-Content (Join-Path $out 'before-B.json')
    if ($LASTEXITCODE -ne 0) { throw 'Vault B fixture setup failed' }
    New-Item -ItemType Directory -Force $separateC | Out-Null
    '# Отдельная база Б' | Set-Content -Encoding utf8 (Join-Path $separateB 'Версия.md')
    '# Отдельная база В' | Set-Content -Encoding utf8 (Join-Path $separateC 'Версия.md')
    if ($Outline) {
      @('# Windows A20 preview','','**Distinct synthetic reader fixture**') |
        Set-Content -Encoding utf8 -LiteralPath $nativeOpenMd
    }
    if ($ReaderHistory) {
      $body = 1..60 | ForEach-Object { "Длинная строка синтетической заметки $_. Проверка прокрутки внутри Trobsidian.", '' }
      $noteA = @('# Длинная заметка А','') + $body
      if ($Outline) {
        $repeat = 'Одинаковый длинный заголовок со словами для переноса в узком окне Trobsidian'
        $noteA = @('# Длинная заметка А','',('## ' + $repeat),'') + $body +
          @(('## ' + $repeat),'','Второй настоящий заголовок.','') + $body
      }
      $noteA | Set-Content -Encoding utf8 (Join-Path $separateB 'Чтение А.md')
      @('# Длинная заметка Б','') + $body | Set-Content -Encoding utf8 (Join-Path $separateB 'Чтение Б.md')
      $prefix = "# Граница 512 КиБ`n`n"
      $tail = "## Конец граничной заметки`n"
      $padding = 512*1024 - [Text.Encoding]::UTF8.GetByteCount($prefix + $tail)
      $boundary = $prefix + ("`n" * $padding) + $tail
      $exactPath = Join-Path $separateB 'Я-граница.MARKDOWN'
      $overPath = Join-Path $separateB 'Я-превышение.md'
      [IO.File]::WriteAllBytes($exactPath,[Text.Encoding]::UTF8.GetBytes($boundary))
      [IO.File]::WriteAllBytes($overPath,[Text.Encoding]::UTF8.GetBytes($boundary + "`n"))
      if ((Get-Item -LiteralPath $exactPath).Length -ne 524288 -or
          (Get-Item -LiteralPath $overPath).Length -ne 524289) { throw 'Incorrect boundary fixture size' }
    }
    '# Только проект' | Set-Content -Encoding utf8 (Join-Path $vault 'Версия.md')
    $separateBefore = (Profile-Hashes $separateB) + (Profile-Hashes $separateC)
    $projectProbeHash = (Get-FileHash (Join-Path $vault 'Версия.md')).Hash
    Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
  }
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
  public static uint Pid(IntPtr hwnd) { GetWindowThreadProcessId(hwnd,out uint pid); return pid; }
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
  [DllImport("user32.dll")] static extern bool ScreenToClient(IntPtr hwnd,ref Point p);
  [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(Point p);
  [DllImport("user32.dll")] static extern bool IsChild(IntPtr hwnd,IntPtr child);
  [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr hwnd,EnumWindowsProc callback,IntPtr data);
  [DllImport("user32.dll")] static extern IntPtr GetDlgItem(IntPtr hwnd,int id);
  [DllImport("user32.dll")] static extern bool IsWindowEnabled(IntPtr hwnd);
  public static string ClickNativeSelectFolder(IntPtr hwnd) {
    if (GetForegroundWindow()!=hwnd || Title(hwnd)!="Select Folder" || ClassName(hwnd)!="#32770") return "";
    IntPtr button=GetDlgItem(hwnd,1);
    if (!IsSelectButton(button)) {
      button=IntPtr.Zero;
      EnumChildWindows(hwnd,(child,data) => {
        if (!IsSelectButton(child)) return true;
        button=child; return false;
      },IntPtr.Zero);
    }
    if (button!=IntPtr.Zero && GetWindowRect(button,out Rect b) &&
        ClickOwnedScreenPoint(hwnd,(b.left+b.right)/2,(b.top+b.bottom)/2)) return "native Button";
    // Evidence from Windows Server 2025, English, at real 96 DPI. Both captions
    // and folder contents are still checked by the real picker/reading scenario.
    if (GetDpiForWindow(hwnd)==96 && GetWindowRect(hwnd,out Rect r)) {
      int width=r.right-r.left, height=r.bottom-r.top;
      if (width>=540 && width<=760 && height>=400 && height<=650 &&
          ClickOwnedScreenPoint(hwnd,r.right-171,r.bottom-31)) return "calibrated dialog footer";
    }
    return "";
  }
  public static bool ClickNativeDialogCancel(IntPtr hwnd,string expectedTitle) {
    if (GetForegroundWindow()!=hwnd || Title(hwnd)!=expectedTitle || ClassName(hwnd)!="#32770") return false;
    IntPtr button=GetDlgItem(hwnd,2);
    return button!=IntPtr.Zero && ClassName(button)=="Button" &&
      IsWindowVisible(button) && IsWindowEnabled(button) && Title(button).Replace("&","")=="Cancel" &&
      GetWindowRect(button,out Rect b) && ClickOwnedScreenPoint(hwnd,(b.left+b.right)/2,(b.top+b.bottom)/2);
  }
  static bool IsSelectButton(IntPtr hwnd) {
    return hwnd!=IntPtr.Zero && ClassName(hwnd)=="Button" &&
      IsWindowVisible(hwnd) && IsWindowEnabled(hwnd) && Title(hwnd).Replace("&","")=="Select Folder";
  }
  public static bool ClickOwnedScreenPoint(IntPtr hwnd,int x,int y) {
    if (GetForegroundWindow()!=hwnd) return false;
    Point absolute=new Point{x=x,y=y};
    IntPtr hit=WindowFromPoint(absolute);
    if (hit!=hwnd && !IsChild(hwnd,hit)) return false;
    Point client=absolute;
    if (!ScreenToClient(hwnd,ref client) || !GetClientRect(hwnd,out Rect rect)
        || client.x<0 || client.y<0 || client.x>=rect.right || client.y>=rect.bottom) return false;
    Click(hwnd,client.x,client.y,1);
    return true;
  }
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x,int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint flags,uint x,uint y,uint button,UIntPtr extra);
  [DllImport("user32.dll")] public static extern void keybd_event(byte key,byte scan,uint flag,UIntPtr extra);
  [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr hwnd);
  [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr ctx);
  [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr ctx);
  public static bool Wheel(IntPtr hwnd,int x,int y,int delta) {
    if (GetForegroundWindow()!=hwnd || !GetClientRect(hwnd,out Rect rect)
        || x<0 || y<0 || x>=rect.right || y>=rect.bottom) return false;
    Point p=new Point{x=x,y=y};
    if (!ClientToScreen(hwnd,ref p) || !SetCursorPos(p.x,p.y)) return false;
    System.Threading.Thread.Sleep(120);
    mouse_event(0x800,0,0,unchecked((uint)delta),UIntPtr.Zero);
    return true;
  }
  public static bool MoveInside(IntPtr hwnd,int x,int y) {
    Point p=new Point{x=x,y=y};
    return GetForegroundWindow()==hwnd && ClientToScreen(hwnd,ref p) && SetCursorPos(p.x,p.y);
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

  $launchTime = Get-Date
  if ($NoProject) {
    if (!$NativeVault) { throw 'NoProject mode requires NativeVault mode' }
    $app = Start-Process -FilePath $exe -PassThru -RedirectStandardError (Join-Path $out 'app-stderr.txt')
  } else {
  $app = Start-Process -FilePath $exe -ArgumentList @("`"$vault`"", "`"$php`"", "`"$note`"") -PassThru -RedirectStandardError (Join-Path $out 'app-stderr.txt')
  }
  try {
    function Require-EditorProcess([string]$stage) {
      $app.Refresh()
      if ($app.HasExited) {
        $exit = ([int]$app.ExitCode).ToString('X8')
        throw "TrorPad exited (0x$exit) at $stage"
      }
    }
    $h = [IntPtr]::Zero
    for ($i=0; $i -lt 35; $i++) {
      Require-EditorProcess 'waiting for the initial window'
      $h = [Stage0Ui]::Editor($app.Id)
      if ($h -ne [IntPtr]::Zero) { break }
      Start-Sleep -Seconds 1
    }
    if ($h -eq [IntPtr]::Zero) { throw 'No interactive TrorPad window in Windows runner' }
    $screen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $dpi = [Stage0Ui]::GetDpiForWindow($h)
    Write-Output "Editor $h, class $([Stage0Ui]::ClassName($h)), title $([Stage0Ui]::Title($h)), DPI $dpi, screen $screen"
    if ($dpi -ne $ExpectedDpi) { throw "Expected actual window DPI $ExpectedDpi, got $dpi" }
    $scale = $dpi / 96.0
    function Capture($name, [IntPtr]$window = $h) {
      $r = New-Object Stage0Ui+Rect
      if (![Stage0Ui]::GetWindowRect($window,[ref]$r)) {
        Require-EditorProcess "capturing $name"
        $current = [Stage0Ui]::Editor($app.Id)
        $foreground = [Stage0Ui]::GetForegroundWindow()
        throw "Cannot capture $name; target HWND=$window, editor HWND=$current, foreground HWND=$foreground"
      }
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
    function Resize-Editor([int]$logicalWidth) {
      $width = [int][Math]::Round($logicalWidth * $scale)
      $height = [int][Math]::Min($screen.Height,[Math]::Round(700 * $scale))
      if ($width -gt $screen.Width -or $height -lt [Math]::Round(580 * $scale)) {
        throw "Screen is too small for the requested logical window at actual DPI $dpi"
      }
      if (![Stage0Ui]::SetWindowPos($h,[IntPtr]::Zero,$screen.Left,$screen.Top,$width,$height,4)) {
        throw "Could not resize the editor window to $width x $height"
      }
      Start-Sleep -Milliseconds 750
      $client = [Stage0Ui+Rect]::new()
      if (![Stage0Ui]::GetClientRect($h,[ref]$client) -or
          [Stage0Ui]::GetDpiForWindow($h) -ne $ExpectedDpi -or
          $client.right -lt $width - [Math]::Round(24 * $scale)) {
        throw "The hosted window did not achieve the requested size/DPI"
      }
      Write-Output "Window at DPI $dpi; requested width $logicalWidth logical, actual client $($client.right)x$($client.bottom) pixels"
    }
    [Stage0Ui]::SetForegroundWindow($h) | Out-Null
    Start-Sleep -Seconds 2
    Resize-Editor 960
    Start-Sleep -Seconds 1
    if ([Stage0Ui]::GetForegroundWindow() -ne $h) {
      [Stage0Ui]::Click($h,160,-10,1)
      Start-Sleep -Milliseconds 450
    }
    function Click-Physical([int]$x,[int]$y) {
      Require-EditorProcess "before click ($x,$y)"
      $client = New-Object Stage0Ui+Rect
      if (![Stage0Ui]::GetClientRect($h,[ref]$client) -or $x -lt 0 -or $y -lt 0 -or
          $x -ge $client.right -or $y -ge $client.bottom) { throw "Point outside test editor client: $x,$y" }
      if ([Stage0Ui]::GetForegroundWindow() -ne $h) {
        Capture 'editor-not-foreground.png'
        throw "Editor lost foreground before input at $x,$y"
      }
      [Stage0Ui]::Click($h,$x,$y,1)
      Start-Sleep -Milliseconds 650
      Require-EditorProcess "after click ($x,$y)"
    }
    function Click([int]$x,[int]$y) {
      Click-Physical ([int][Math]::Round($x * $scale)) ([int][Math]::Round($y * $scale))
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
    function Read-Probe([string]$kind,[string]$key,[int]$timeoutMs=6500,[int]$afterChars=0) {
      $byteKey = [Text.Encoding]::UTF8.GetBytes($key)
      $digest = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($byteKey)).ToLowerInvariant()
      $pattern = '\[trob-tree\] {0} {1} (\d+) (\d+)' -f [regex]::Escape($kind),$digest
      $wait = [Diagnostics.Stopwatch]::StartNew()
      do {
        Require-EditorProcess "waiting for $kind '$key'"
        $raw = [string](Get-Content (Join-Path $out 'app-stderr.txt') -Raw)
        if ($afterChars -gt 0) { $raw = $raw.Substring([Math]::Min($afterChars,$raw.Length)) }
        $hits = [regex]::Matches($raw,$pattern)
        if ($hits.Count) {
          $parts = $hits[$hits.Count-1].Groups
          return [pscustomobject]@{ X=[int]$parts[1].Value; Y=[int]$parts[2].Value }
        }
        Start-Sleep -Milliseconds 180
      } while ($wait.ElapsedMilliseconds -lt $timeoutMs)
      Capture "probe-missing-$kind-$($digest.Substring(0,8)).png"
      throw "Expected visible $kind widget for synthetic fixture key '$key'"
    }
    function Log-Size {
      return ([string](Get-Content (Join-Path $out 'app-stderr.txt') -Raw)).Length
    }
    function Click-Probe([string]$kind,[string]$key) {
      $p = Read-Probe $kind $key
      Click-Physical $p.X $p.Y
    }
    function Read-MenuGap([int]$logicalWidth, [int]$afterChars) {
      $expected = [int][Math]::Round($logicalWidth * $scale)
      $wait = [Diagnostics.Stopwatch]::StartNew()
      do {
        $raw = [string](Get-Content (Join-Path $out 'app-stderr.txt') -Raw)
        $fresh = $raw.Substring([Math]::Min($afterChars,$raw.Length))
        $matches = [regex]::Matches($fresh,'\[trob-menu-gap\] (\d+) (-?\d+) (-?\d+)')
        for ($i=$matches.Count-1; $i -ge 0; $i--) {
          $parts = $matches[$i].Groups
          $width = [int]$parts[1].Value
          if ([Math]::Abs($width-$expected) -gt [int](24*$scale)) { continue }
          $help = [int]$parts[2].Value
          $tools = [int]$parts[3].Value
          return [ordered]@{ Width=$width; HelpRight=$help; NewTabLeft=$tools; Gap=($tools-$help) }
        }
        Start-Sleep -Milliseconds 150
      } while ($wait.ElapsedMilliseconds -lt 6500)
      Capture "menu-gap-missing-$logicalWidth.png"
      throw "Did not measure menu items at expected window width $logicalWidth"
    }
    function Open-Note([string]$folder,[string]$heading,[string]$shot) {
      Click-Probe 'branch' "d:$folder"
      Click-Probe 'leaf' "n:$folder/Заметка.md"
      $null = Read-Probe 'heading' $heading
      if ([Stage0Ui]::Title($h) -match '^Заметка\.md') {
        throw 'Tree opened a native editor tab instead of rendering in Trobsidian'
      }
      Capture $shot
      Write-Output "One click rendered '$heading' from '$folder' inside Trobsidian."
    }

    function Open-ZipPicker {
      Click-Probe 'install-ui' 'zip'
      $dialog = [IntPtr]::Zero
      for ($i=0; $i -lt 35; $i++) {
        $front = [Stage0Ui]::GetForegroundWindow()
        if ($front -ne $h -and [Stage0Ui]::ClassName($front) -eq '#32770' -and [Stage0Ui]::Pid($front) -eq $app.Id) {
          $dialog = $front
          break
        }
        Start-Sleep -Milliseconds 250
      }
      if ($dialog -eq [IntPtr]::Zero) {
        Capture 'install-zip-picker-missing.png'
        throw 'Install from ZIP did not open an owned file picker'
      }
      return $dialog
    }

    function Wait-ZipPickerReturn([IntPtr]$dialog) {
      for ($i=0; $i -lt 30 -and [Stage0Ui]::GetForegroundWindow() -ne $h; $i++) {
        Start-Sleep -Milliseconds 250
      }
      if ([Stage0Ui]::GetForegroundWindow() -ne $h) {
        Capture 'install-file-picker-not-closed.png' $dialog
        throw 'The preview did not regain focus after choosing the ZIP'
      }
      if (![Stage0Ui]::MoveInside($h,7,70)) { throw 'Could not restore the pointer after the file picker' }
      Start-Sleep -Milliseconds 300
    }

    function Choose-TestZip([IntPtr]$dialog) {
      [System.Windows.Forms.SendKeys]::SendWait('%n')
      Write-ClipboardText ([IO.Path]::GetFullPath($zip))
      [System.Windows.Forms.SendKeys]::SendWait('{ENTER}')
      Wait-ZipPickerReturn $dialog
    }

    function Require-NoInstall([string]$pluginsBefore,[string]$stage) {
      $pluginsRoot = Split-Path -Parent $pluginDir
      $current = if (Test-Path -LiteralPath $pluginsRoot) { Profile-Hashes $pluginsRoot } else { '' }
      if ((Test-Path -LiteralPath $pluginDir) -or $current -cne $pluginsBefore) {
        throw "Cancelling installation changed installed plugins at $stage"
      }
      if ((Profile-Hashes $stock) -cne $stockBefore -or
          (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -cne $pluginHash) {
        throw "Cancelling installation changed the stock profile or source archive at $stage"
      }
    }

    function Install-ThroughMenu($flags) {
      if (Test-Path -LiteralPath $pluginDir) { throw 'Plugin was installed before the menu test' }
      $pluginsRoot = Split-Path -Parent $pluginDir
      [string]$pluginsBefore = if (Test-Path -LiteralPath $pluginsRoot) { Profile-Hashes $pluginsRoot } else { '' }
      Click-Probe 'install-ui' 'plugins'
      Click-Probe 'install-ui' 'manage'
      if ($Outline) {
        $dialog = Open-ZipPicker
        [System.Windows.Forms.SendKeys]::SendWait('{ESC}')
        Wait-ZipPickerReturn $dialog
        Require-NoInstall $pluginsBefore 'native picker Esc'
        Capture 'action-A03-01-picker-cancelled.png'
        $flags.CancelZipPickerKeepsPlugins = $true

        # Enter a valid archive path and use the actual native mouse Cancel
        # rather than Esc or the separate app confirmation's Cancel button.
        $dialog = Open-ZipPicker
        [System.Windows.Forms.SendKeys]::SendWait('%n')
        Write-ClipboardText ([IO.Path]::GetFullPath($zip))
        Capture 'action-A03-mouse-01-valid-zip-in-picker.png' $dialog
        Click-DialogCancel $dialog 'Open' 'action-A03-mouse-cancel-missing.png'
        Wait-ZipPickerReturn $dialog
        Require-NoInstall $pluginsBefore 'native picker mouse Cancel with valid ZIP'
        Capture 'action-A03-mouse-02-picker-cancelled.png'
        $flags.MouseCancelZipPickerKeepsPlugins = $true

        $dialog = Open-ZipPicker
        $beforeCancelPrompt = Log-Size
        Choose-TestZip $dialog
        $cancel = Read-Probe 'install-ui' 'cancel-confirm' -afterChars $beforeCancelPrompt
        if (Test-Path -LiteralPath $pluginDir) { throw 'Archive was installed before user confirmation' }
        Capture 'action-A03-02-confirmation-before-cancel.png'
        $null = Read-Probe 'install-permission' 'fs:read and write files in the open project folder' -afterChars $beforeCancelPrompt
        $null = Read-Probe 'install-permission' 'independent_vault:read and list notes in a folder you choose (no write access)' -afterChars $beforeCancelPrompt
        $flags.InstallPermissionLabels = $true
        Click-Physical $cancel.X $cancel.Y
        Require-NoInstall $pluginsBefore 'confirmation button'
        Capture 'action-A03-03-confirmation-cancelled.png'
        $flags.CancelZipConfirmationKeepsPlugins = $true
      }
      $dialog = Open-ZipPicker
      Capture 'install-01-file-picker.png' $dialog
      Choose-TestZip $dialog
      $confirm = Read-Probe 'install-ui' 'confirm'
      if (Test-Path -LiteralPath $pluginDir) { throw 'Archive was installed before user confirmation' }
      Capture 'install-02-confirmation.png'
      Click-Physical $confirm.X $confirm.Y

      $manifestPath = Join-Path $pluginDir 'plugin.json'
      for ($i=0; $i -lt 30 -and !(Test-Path -LiteralPath $manifestPath); $i++) {
        Start-Sleep -Milliseconds 250
      }
      if (!(Test-Path -LiteralPath $manifestPath)) {
        Capture 'install-confirm-no-plugin.png'
        throw 'The native installer did not install the candidate'
      }
      $actual = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
      if ($actual.id -cne 'trobsidian' -or $actual.version -cne $version -or
          $actual.wasm -cne 'plugin.wasm') { throw 'Unexpected installed plugin identity' }
      $archive = [IO.Compression.ZipFile]::OpenRead($zip)
      try {
        foreach ($name in @('plugin.json','plugin.wasm')) {
          $entry = $archive.GetEntry($name)
          if ($null -eq $entry) { throw "Missing $name in checked candidate" }
          $stream = $entry.Open()
          try { $expected = (Get-FileHash -InputStream $stream -Algorithm SHA256).Hash }
          finally { $stream.Dispose() }
          if ((Get-FileHash -LiteralPath (Join-Path $pluginDir $name) -Algorithm SHA256).Hash -cne $expected) {
            throw "Installed $name differs from verified archive"
          }
        }
      } finally { $archive.Dispose() }
      if ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -cne $pluginHash) { throw 'Installer changed the source ZIP' }
      Capture 'install-03-plugin-installed.png'
      Click-Probe 'install-ui' 'close-manager'
      Write-Output 'Installed plugin.json and plugin.wasm match the tested ZIP exactly.'
    }

    function Click-DialogCancel([IntPtr]$dialog, [string]$expectedTitle, [string]$evidence) {
      if ([Stage0Ui]::GetForegroundWindow() -ne $dialog -or [Stage0Ui]::ClassName($dialog) -cne '#32770' -or
          [Stage0Ui]::Pid($dialog) -ne $app.Id -or [Stage0Ui]::Title($dialog) -cne $expectedTitle) {
        Capture $evidence
        throw "Expected owned foreground native '$expectedTitle' dialog before clicking Cancel"
      }
      $element = [System.Windows.Automation.AutomationElement]::FromHandle($dialog)
      $name = [System.Windows.Automation.PropertyCondition]::new(
        [System.Windows.Automation.AutomationElement]::NameProperty, 'Cancel')
      $buttonType = [System.Windows.Automation.PropertyCondition]::new(
        [System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::Button)
      $condition = [System.Windows.Automation.AndCondition]::new([System.Windows.Automation.Condition[]]@($name,$buttonType))
      $buttons = $element.FindAll([System.Windows.Automation.TreeScope]::Descendants, $condition)
      for ($i=0; $i -lt $buttons.Count; $i++) {
        $button = $buttons.Item($i).Current
        $rect = $button.BoundingRectangle
        if (!$button.IsEnabled -or $button.IsOffscreen -or $rect.IsEmpty -or $rect.Width -lt 4 -or $rect.Height -lt 4) { continue }
        $x = [int]($rect.X + $rect.Width / 2)
        $y = [int]($rect.Y + $rect.Height / 2)
        if ([Stage0Ui]::ClickOwnedScreenPoint($dialog,$x,$y)) {
          Write-Output "Clicked visible '$expectedTitle' dialog Cancel at $x,$y."
          return
        }
      }
      if ([Stage0Ui]::ClickNativeDialogCancel($dialog,$expectedTitle)) {
        Write-Output "Clicked visible native '$expectedTitle' dialog Cancel."
        return
      }
      Capture $evidence $dialog
      throw "No clickable Cancel button in the owned native '$expectedTitle' dialog"
    }

    function Vault-Dialog([string]$path, [switch]$Cancel, [string]$MouseCancelEvidence) {
      # A shell modal steals mouse tracking. Re-enter the actual widget from
      # a different client position even if the previous dialog used that same button.
      if (![Stage0Ui]::MoveInside($h,7,70)) { throw 'Could not restore the editor mouse position' }
      Start-Sleep -Milliseconds 300
      $choice = Read-Probe 'button' 'choose_vault_folder'
      Write-Output "Opening system folder picker via tracked button at $($choice.X),$($choice.Y); cancel=$Cancel."
      Click-Physical $choice.X $choice.Y
      $dialog = [IntPtr]::Zero
      for ($i=0; $i -lt 35; $i++) {
        $front = [Stage0Ui]::GetForegroundWindow()
        if ($front -ne $h -and [Stage0Ui]::ClassName($front) -eq '#32770' -and [Stage0Ui]::Pid($front) -eq $app.Id) {
          $dialog = $front
          break
        }
        Start-Sleep -Milliseconds 250
      }
      if ($dialog -eq [IntPtr]::Zero) { Capture 'picker-not-found.png'; throw 'Did not find the owned system folder picker' }
      if ($MouseCancelEvidence) {
        Capture $MouseCancelEvidence $dialog
        Click-DialogCancel $dialog 'Select Folder' 'picker-cancel-not-found.png'
      } elseif ($Cancel) {
        [System.Windows.Forms.SendKeys]::SendWait('{ESC}')
      } else {
        [System.Windows.Forms.SendKeys]::SendWait('^l')
        Write-ClipboardText $path
        [System.Windows.Forms.SendKeys]::SendWait('{ENTER}')
        Start-Sleep -Milliseconds 950
        if ([Stage0Ui]::GetForegroundWindow() -ne $dialog) { throw 'Folder picker closed before its Select Folder action' }
        $element = [System.Windows.Automation.AutomationElement]::FromHandle($dialog)
        $name = [System.Windows.Automation.PropertyCondition]::new(
          [System.Windows.Automation.AutomationElement]::NameProperty, 'Select Folder')
        $byId = [System.Windows.Automation.PropertyCondition]::new(
          [System.Windows.Automation.AutomationElement]::AutomationIdProperty, '1')
        $buttonType = [System.Windows.Automation.PropertyCondition]::new(
          [System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::Button)
        # Native shell buttons can expose UIA geometry without supporting InvokePattern.
        # Locate a visible button, then click it using actual input, not a bypass of the dialog.
        $clicked = $false
        foreach ($identity in @($name,$byId)) {
          $condition = [System.Windows.Automation.AndCondition]::new([System.Windows.Automation.Condition[]]@($identity, $buttonType))
          $candidates = $element.FindAll([System.Windows.Automation.TreeScope]::Descendants, $condition)
          for ($i=0; $i -lt $candidates.Count; $i++) {
            $candidate = $candidates.Item($i).Current
            $rect = $candidate.BoundingRectangle
            if (!$candidate.IsEnabled -or $candidate.IsOffscreen -or $rect.IsEmpty -or $rect.Width -lt 4 -or $rect.Height -lt 4) { continue }
            $x = [int]($rect.X + $rect.Width / 2)
            $y = [int]($rect.Y + $rect.Height / 2)
            if ([Stage0Ui]::ClickOwnedScreenPoint($dialog,$x,$y)) {
              Write-Output "Clicked visible system folder button '$($candidate.Name)' at $x,$y."
              $clicked = $true
              break
            }
          }
          if ($clicked) { break }
        }
        if (!$clicked) {
          $fallback = [Stage0Ui]::ClickNativeSelectFolder($dialog)
          if (!$fallback) {
            Capture 'picker-confirm-not-found.png' $dialog
            throw 'No clickable Select Folder button in the owned native dialog'
          }
          Write-Output "Clicked system picker via $fallback."
        }
      }
      for ($i=0; $i -lt 35; $i++) {
        if ([Stage0Ui]::GetForegroundWindow() -eq $h) { Start-Sleep -Milliseconds 450; return }
        Start-Sleep -Milliseconds 250
      }
      Capture 'picker-did-not-return.png' $dialog
      throw 'Folder picker did not return to TrorPad'
    }

    function Client-RegionHash([int]$left,[int]$top,[int]$width,[int]$height) {
      $p = [Stage0Ui+Point]::new()
      $p.x = $left
      $p.y = $top
      if (![Stage0Ui]::ClientToScreen($h,[ref]$p)) { throw 'Could not locate the client capture' }
      $img = [Drawing.Bitmap]::new($width,$height)
      $g = [Drawing.Graphics]::FromImage($img)
      $bytes = [IO.MemoryStream]::new()
      try {
        $g.CopyFromScreen($p.x,$p.y,0,0,$img.Size)
        $img.Save($bytes,[Drawing.Imaging.ImageFormat]::Png)
        [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes.ToArray()))
      } finally { $g.Dispose(); $img.Dispose(); $bytes.Dispose() }
    }

    function Menu-BackgroundBrightness {
      # Sample inside the app's menu band, above the lettering. The native
      # title bar is deliberately excluded: it can follow Windows instead.
      $p = [Stage0Ui+Point]::new()
      $p.x = [int](200 * $scale)
      $p.y = [int](4 * $scale)
      if (![Stage0Ui]::ClientToScreen($h,[ref]$p)) { throw 'Could not locate menu background' }
      $img = [Drawing.Bitmap]::new(8,4)
      $g = [Drawing.Graphics]::FromImage($img)
      try {
        $g.CopyFromScreen($p.x,$p.y,0,0,$img.Size)
        $total = 0
        for ($y=0; $y -lt $img.Height; $y++) {
          for ($x=0; $x -lt $img.Width; $x++) {
            $c = $img.GetPixel($x,$y)
            $total += $c.R + $c.G + $c.B
          }
        }
        [int][Math]::Round($total / (3 * $img.Width * $img.Height))
      } finally { $g.Dispose(); $img.Dispose() }
    }

    function Sample-CompactTheme([string]$name) {
      if (![Stage0Ui]::MoveInside($h,[int](270 * $scale),[int](400 * $scale))) {
        throw 'Could not move the pointer off the compact menu'
      }
      Start-Sleep -Milliseconds 400
      Capture $name
      Menu-BackgroundBrightness
    }

    function Wrapped-EditorInk([string]$name) {
      # The synthetic buffer contains no line breaks. Below the first row
      # the dark editor is blank unless the long line visually wraps.
      if (![Stage0Ui]::MoveInside($h,[int](490 * $scale),[int](400 * $scale))) {
        throw 'Could not move the pointer off the compact menu'
      }
      Start-Sleep -Milliseconds 400
      Capture $name
      $p = [Stage0Ui+Point]::new()
      $p.x = [int](100 * $scale)
      $p.y = [int](130 * $scale)
      if (![Stage0Ui]::ClientToScreen($h,[ref]$p)) { throw 'Could not locate wrapped editor text region' }
      $img = [Drawing.Bitmap]::new([int](150 * $scale),[int](80 * $scale))
      $g = [Drawing.Graphics]::FromImage($img)
      try {
        $g.CopyFromScreen($p.x,$p.y,0,0,$img.Size)
        $ink = 0
        for ($y=0; $y -lt $img.Height; $y++) {
          for ($x=0; $x -lt $img.Width; $x++) {
            $c = $img.GetPixel($x,$y)
            if ($c.R -gt 100 -and $c.G -gt 100 -and $c.B -gt 100) { $ink++ }
          }
        }
        $ink
      } finally { $g.Dispose(); $img.Dispose() }
    }

    function Reader-Hash($point) {
      Client-RegionHash ($point.X - 32) ($point.Y - 10) 95 24
    }

    function Read-ReaderScroll([string]$name,[int]$afterChars,[int]$minimum=0) {
      $digest = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($name))).ToLowerInvariant()
      $pattern = '\[trob-reader-scroll\] {0} (\d+)' -f [regex]::Escape($digest)
      $wait = [Diagnostics.Stopwatch]::StartNew()
      do {
        $raw = [string](Get-Content (Join-Path $out 'app-stderr.txt') -Raw)
        $raw = $raw.Substring([Math]::Min($afterChars,$raw.Length))
        $matches = [regex]::Matches($raw,$pattern)
        if ($matches.Count) {
          $y = [int]$matches[$matches.Count-1].Groups[1].Value
          if ($y -ge $minimum) { return $y }
        }
        Start-Sleep -Milliseconds 125
      } while ($wait.ElapsedMilliseconds -lt 8000)
      Capture 'reader-scroll-missing.png'
      throw "Reader did not paint the expected scroll position for synthetic note $name"
    }

    function Neutral-WorkspacePointer {
      if (![Stage0Ui]::MoveInside($h,[int](700 * $scale),[int](400 * $scale))) {
        throw 'Could not move the pointer off the menu and vault controls'
      }
      Start-Sleep -Milliseconds 400
    }

    function Workspace-TopHash([int]$logicalY,[int]$logicalHeight) {
      Client-RegionHash ([int](5 * $scale)) ([int]($logicalY * $scale)) ([int](350 * $scale)) ([int]($logicalHeight * $scale))
    }

    function Test-PluginCloseReopen([string]$homeTabs,[string]$unboundArea) {
      Resize-Editor 960
      # In the no-project wide layout this is the visible X on the
      # sole Trobsidian tab, not a document-close command.
      Click 169 54
      Neutral-WorkspacePointer
      Capture 'action-A06-01-closed-tab.png'
      if ((Workspace-TopHash 43 20) -cne $homeTabs) {
        throw 'Closing Trobsidian did not restore the original native tab strip'
      }
      Click 359 18
      Click 379 51
      Neutral-WorkspacePointer
      Capture 'action-A06-02-reopened-unbound.png'
      if ((Workspace-TopHash 43 20) -ceq $homeTabs -or (Workspace-TopHash 68 117) -cne $unboundArea) {
        throw 'Reopened Trobsidian did not show the same unbound workspace as before the first grant'
      }
      Vault-Dialog $separateC
      $beforeReopenNote = Log-Size
      Click-Probe 'leaf' 'n:Версия.md'
      $null = Read-Probe 'heading' 'Отдельная база В' -afterChars $beforeReopenNote
      Capture 'action-A06-03-new-grant.png'
    }

    function Test-MenuReentry($point) {
      $active = Reader-Hash $point
      $barLeft = [int](5 * $scale)
      $barTop = [int](43 * $scale)
      $barWidth = [int](280 * $scale)
      $barHeight = [int](20 * $scale)
      $activeTabs = Client-RegionHash $barLeft $barTop $barWidth $barHeight
      # Real TrorPad home tab and the same top menu entry used to open
      # Trobsidian. Check the paint itself; old probe coordinates alone
      # cannot prove that the reader regained focus or kept its scroll.
      Click 31 54
      if ((Reader-Hash $point) -ceq $active) { throw 'The home tab never replaced the visible Trobsidian reader' }
      Capture 'action-A05-01-home-tab.png'
      Click 359 18
      Click 379 51
      if ((Reader-Hash $point) -cne $active) { throw 'Menu reentry did not return to the same scrolled reader' }
      if ((Client-RegionHash $barLeft $barTop $barWidth $barHeight) -cne $activeTabs) {
        throw 'Reentry changed the visible tab strip'
      }
      Capture 'action-A05-02-menu-refocus.png'
      Click 359 18
      Click 379 51
      if ((Reader-Hash $point) -cne $active) { throw 'Clicking Trobsidian again changed the scrolled reader' }
      if ((Client-RegionHash $barLeft $barTop $barWidth $barHeight) -cne $activeTabs) {
        throw 'Reentry changed the visible tab strip'
      }
      Capture 'action-A05-03-menu-repeat.png'
    }

    function Test-ReaderHistory($flags) {
      $fileA = 'Чтение А.md'
      $fileB = 'Чтение Б.md'
      $newA = Log-Size
      Click-Probe 'leaf' "n:$fileA"
      $startA = Read-ReaderScroll $fileA $newA
      if ($startA -ne 0) { throw 'New note A did not start at the top' }
      $title = Read-Probe 'heading' 'Длинная заметка А'
      $wheel = Log-Size
      if (![Stage0Ui]::Wheel($h,$title.X,($title.Y+160),-960)) { throw 'Could not scroll the active note reader' }
      Start-Sleep -Milliseconds 1200
      $offsetA = Read-ReaderScroll $fileA $wheel 160
      Capture 'history-01-scrolled-A.png'
      if ($Outline) {
        # A visible content strip away from selection, tabs and controls.
        $readerContent = [pscustomobject]@{ X=$title.X; Y=$title.Y + [int](145 * $scale) }
        Test-MenuReentry $readerContent
        $flags.MenuReentryKeepsReader = $true
      }
      $newB = Log-Size
      Click-Probe 'leaf' "n:$fileB"
      $startB = Read-ReaderScroll $fileB $newB
      if ($startB -ne 0) { throw 'New note B inherited the first note scroll offset' }
      $null = Read-Probe 'heading' 'Длинная заметка Б'
      $back = Log-Size
      Click-Probe 'button' 'note_back'
      $returned = Read-ReaderScroll $fileA $back
      if ([Math]::Abs($returned-$offsetA) -gt 2) { throw "History did not restore the scroll position: $offsetA -> $returned" }
      Capture 'history-02-A-restored.png'
      $forward = Log-Size
      # The button is above the reader and must remain usable while A is scrolled.
      Click-Probe 'button' 'note_forward'
      $returnedB = Read-ReaderScroll $fileB $forward
      if ($returnedB -ne 0) { throw 'Forward did not restore the second note offset' }
      Capture 'history-03-forward-B.png'

      # Replace the existing Forward destination (B) by opening a different
      # note after Back. Then navigate Back/Forward through the new branch.
      $beforeBranch = Log-Size
      Click-Probe 'button' 'note_back'
      $null = Read-ReaderScroll $fileA $beforeBranch
      Capture 'action-A18-branch-01-before-new-note.png'
      $branchFile = 'План.md'
      $newBranch = Log-Size
      Click-Probe 'leaf' "n:$branchFile"
      if ((Read-ReaderScroll $branchFile $newBranch) -ne 0) { throw 'New branch did not open at the top' }
      $branchHeading = Read-Probe 'heading' 'План испытаний' -afterChars $newBranch
      $branchPixels = Reader-Hash $branchHeading
      if ($Outline) {
        # The renderer records only enabled buttons that were actually drawn.
        # 1 = Back only; 2 = Forward only; 0 = neither.
        $null = Read-Probe 'history-toolbar' "${branchFile}:1" -afterChars $newBranch
        Capture 'action-A18-endpoint-03-last-has-back-only.png'
      }
      Capture 'action-A18-branch-02-new-note.png'
      $backOnBranch = Log-Size
      Click-Probe 'button' 'note_back'
      $branchOffset = Read-ReaderScroll $fileA $backOnBranch
      if ([Math]::Abs($branchOffset-$offsetA) -gt 2) { throw 'Back on new branch lost the saved reader position' }
      $forwardOnBranch = Log-Size
      Click-Probe 'button' 'note_forward'
      if ((Read-ReaderScroll $branchFile $forwardOnBranch) -ne 0 -or
          (Reader-Hash $branchHeading) -cne $branchPixels) {
        throw 'Forward did not follow the new history branch to the same note'
      }
      Capture 'action-A18-branch-03-forward-to-new-note.png'
      $flags.NewVisitReplacesForwardHistory = $true
      if ($Outline) {
        $backToA = Log-Size
        Click-Probe 'button' 'note_back'
        $null = Read-ReaderScroll $fileA $backToA
        $toFirst = Log-Size
        Click-Probe 'button' 'note_back'
        $null = Read-ReaderScroll 'Версия.md' $toFirst
        $null = Read-Probe 'history-toolbar' 'Версия.md:2' -afterChars $toFirst
        Capture 'action-A18-endpoint-02-first-has-forward-only.png'
        $fromFirst = Log-Size
        Click-Probe 'button' 'note_forward'
        $firstOffset = Read-ReaderScroll $fileA $fromFirst
        if ([Math]::Abs($firstOffset-$offsetA) -gt 2) { throw 'Forward from the first note did not return to the saved reader position' }
        $flags.HistoryEndpointControls = $true
      }
      Write-Output "Reader history offsets observed in actual native panes: $startA -> $offsetA -> $startB -> $returned -> $returnedB"
    }

    function Test-Outline($flags) {
      $file = 'Чтение А.md'
      Resize-Editor 960
      Click-Probe 'leaf' "n:$file"
      Click-Probe 'button' 'outline_toggle'
      $null = Read-Probe 'outline-entry' '2'
      $before = Log-Size
      Click-Probe 'outline-entry' '3'
      $wide = Read-ReaderScroll $file $before 1000
      $null = Read-Probe 'reader-heading' '3' -afterChars $before
      Capture 'outline-01-second-duplicate-wide.png'
      $flags.OutlineWideMouse = $true

      # Leave the reader near the first duplicate to prove the keyboard jump is new.
      $before = Log-Size
      Click-Probe 'outline-entry' '2'
      $first = Read-ReaderScroll $file $before
      if ($first -ge 400 -or $wide -lt 1000) { throw 'Duplicate headings did not target separate positions' }
      Click-Probe 'button' 'outline_toggle'
      $narrowLayout = Log-Size
      Resize-Editor 540
      $null = Read-Probe 'layout' 'narrow_reader' -afterChars $narrowLayout
      $menuGeometry.NarrowAfter = Read-MenuGap 540 $narrowLayout
      $menuGeometry | ConvertTo-Json | Set-Content (Join-Path $out 'menu-geometry.json')
      $flags.MenuGeometryMeasured = $true
      Capture 'menu-04-narrow-with-plugin.png'
      if ($menuGeometry.NarrowAfter.Gap -lt [int][Math]::Ceiling(2*$scale)) {
        throw 'Menu controls still overlap with Trobsidian open'
      }
      $before = Log-Size
      Click-Probe 'button' 'outline_toggle'
      $null = Read-Probe 'outline-entry' '3' -afterChars $before
      $null = Read-Probe 'outline-focused' '1' -timeoutMs 2200 -afterChars $before
      Capture 'outline-02-narrow-choices.png'
      foreach ($anchor in @('2','3')) {
        $focusBefore = Log-Size
        [System.Windows.Forms.SendKeys]::SendWait('{TAB}')
        $null = Read-Probe 'outline-focused' $anchor -timeoutMs 2200 -afterChars $focusBefore
      }
      $before = Log-Size
      [System.Windows.Forms.SendKeys]::SendWait('{ENTER}')
      $narrow = Read-ReaderScroll $file $before 1000
      $null = Read-Probe 'reader-heading' '3' -afterChars $before
      Capture 'outline-03-second-duplicate-keyboard.png'
      Write-Output "Outline offsets of first duplicate, wide second, narrow second: $first -> $wide -> $narrow"
      $flags.OutlineNarrowKeyboard = $true

      # In narrow mode the selected row dismisses the outline. Native Space
      # should reopen it from restored toggle focus without a mouse click.
      [System.Windows.Forms.SendKeys]::SendWait(' ')
      Start-Sleep -Milliseconds 450
      Capture 'action-A19-01-space-reopens-outline.png'
      foreach ($key in @('{TAB}','{TAB}','+{TAB}')) {
        [System.Windows.Forms.SendKeys]::SendWait($key)
        Start-Sleep -Milliseconds 300
      }
      Capture 'action-A19-02-shift-tab-returns-to-first-duplicate.png'
      $beforeSpace = Log-Size
      [System.Windows.Forms.SendKeys]::SendWait(' ')
      Start-Sleep -Milliseconds 500
      $backToFirst = Read-ReaderScroll $file $beforeSpace
      Capture 'action-A19-03-space-selects-first-duplicate.png'
      # The title anchor is near zero; the second duplicate is beyond 1000.
      # Require the known first duplicate's narrow-window neighborhood.
      if ($backToFirst -lt 25 -or $backToFirst -ge 400 -or [Math]::Abs($backToFirst-$first) -gt 75) {
        throw "Shift+Tab/Space did not select the first duplicate: expected near $first, got $backToFirst"
      }
      [ordered]@{ DPI=$dpi; MouseFirst=$first; EnterSecond=$narrow; ShiftTabSpaceFirst=$backToFirst } |
        ConvertTo-Json | Set-Content (Join-Path $out 'action-A19.json')
      $flags.OutlineNarrowReverseSpace = $true
    }

    $report = [ordered]@{ PhpDirtyBefore=$false; Bound=$false; NoteA=$false; NoteB=$false; BomCrLf=$false; InvalidEncoding=$false; PhpExactAfter=$false; DiskUnchanged=$false; StockProfileUnchanged=$false; WideSidebar=$false; NarrowNavigator=$false }
    if ($NativeVault) {
      $report.NativeFolderPicker = $false
      $report.CancelKeepsNote = $false
      $report.SwitchesIndependentFolder = $false
      $report.SeparateBytesUnchanged = $false
    }
    if ($ActionAudit) {
      $report.RefreshAfterExternalChanges = $false
      $report.NarrowManualReading = $false
      $report.ProjectReentryKeepsReaderAndDraft = $false
      $report.ProjectCloseReopenKeepsDraft = $false
      $report.FolderCollapseReopenKeepsReader = $false
      $report.RepeatedNoteDoesNotDuplicateHistory = $false
      $report.EmptyMarkdownOpensInReader = $false
      $report.RefreshRemovesDeletedNote = $false
      $report.UnavailableForwardKeepsReaderAndHistory = $false
    }
    if ($NoProject) {
      $noProjectReport = [ordered]@{ NoProject=$false; SeparateBytesUnchanged=$false; StockProfileUnchanged=$false }
      if ($InstallZip) {
        $noProjectReport.InstallFromZip = $false
        if ($Outline) {
          $noProjectReport.CancelZipPickerKeepsPlugins = $false
          $noProjectReport.MouseCancelZipPickerKeepsPlugins = $false
          $noProjectReport.CancelZipConfirmationKeepsPlugins = $false
          $noProjectReport.InstallPermissionLabels = $false
        }
      }
      if ($Outline) {
        $noProjectReport.OutlineWideMouse = $false
        $noProjectReport.HistoryEndpointControls = $false
        $noProjectReport.OutlineNarrowKeyboard = $false
        $noProjectReport.OutlineNarrowReverseSpace = $false
        $noProjectReport.MenuReentryKeepsReader = $false
        $noProjectReport.CancelBeforeFirstGrant = $false
        $noProjectReport.MouseCancelBeforeFirstGrant = $false
        $noProjectReport.MouseCancelKeepsBoundReader = $false
        $noProjectReport.CloseReopenRequiresNewGrant = $false
        $noProjectReport.RestartKeepsInstallRequiresNewGrant = $false
        $noProjectReport.PluginToggleResetsWorkspace = $false
        $noProjectReport.MenuGeometryMeasured = $false
        $noProjectReport.CompactToolbarNewTab = $false
        $noProjectReport.CompactThemeRoundTrip = $false
        $noProjectReport.CompactWrapRoundTrip = $false
        $noProjectReport.NativeMarkdownRouteMeasured = $false
      }
      if ($ReaderHistory) {
        $noProjectReport.EmptyFolderRow = $false
        $noProjectReport.ReaderHistory = $false
        $noProjectReport.NewVisitReplacesForwardHistory = $false
        $noProjectReport.ReadBoundary = $false
      }
      try {
        if ($InstallZip) { Install-ThroughMenu $noProjectReport }
        if ($Outline) {
          Neutral-WorkspacePointer
          $homeTabs = Workspace-TopHash 43 20
          Capture 'menu-01-wide-before-plugin.png'
          $menuGeometry = [ordered]@{ DPI=$ExpectedDpi; WideBefore=(Read-MenuGap 960 0) }
          if ($menuGeometry.WideBefore.Gap -lt 0) { throw 'Menu controls overlap even in the reference wide window' }
          $beforeNarrow = Log-Size
          Resize-Editor 540
          $menuGeometry.NarrowBefore = Read-MenuGap 540 $beforeNarrow
          $menuGeometry | ConvertTo-Json | Set-Content (Join-Path $out 'menu-geometry.json')
          Capture 'menu-02-narrow-before-plugin.png'
          if ($menuGeometry.NarrowBefore.Gap -lt [int][Math]::Ceiling(2*$scale)) {
            throw 'Menu controls still overlap before opening Trobsidian'
          }
          Resize-Editor 960
        }
        Write-Output 'Opening Trobsidian from the real Plugins menu.'
        Click 359 18
        Click 379 51
        $null = Read-Probe 'heading' 'Trobsidian'
        Write-Output 'Trobsidian workspace heading is visible.'
        if ($Outline) {
          Neutral-WorkspacePointer
          $unboundArea = Workspace-TopHash 68 117
          $unboundTabs = Workspace-TopHash 43 20
          Capture 'menu-03-wide-with-plugin.png'
          Vault-Dialog -Cancel
          Neutral-WorkspacePointer
          Capture 'action-A09-cancel-before-first-grant.png'
          if ((Workspace-TopHash 68 117) -cne $unboundArea) {
            throw 'Cancelling initial vault choice changed the unbound workspace'
          }
          $noProjectReport.CancelBeforeFirstGrant = $true
          Vault-Dialog -MouseCancelEvidence 'action-A09-mouse-picker-before-first-grant.png'
          Neutral-WorkspacePointer
          Capture 'action-A09-mouse-cancel-unbound.png'
          if ((Workspace-TopHash 68 117) -cne $unboundArea) {
            throw 'Clicking Cancel on the initial picker changed the unbound workspace'
          }
          $noProjectReport.MouseCancelBeforeFirstGrant = $true
        }
        Vault-Dialog $separateB
        $beforeFirstNote = Log-Size
        Click-Probe 'leaf' 'n:Версия.md'
        $boundHeading = Read-Probe 'heading' 'Отдельная база Б'
        if ($Outline) {
          $null = Read-Probe 'history-toolbar' 'Версия.md:0' -afterChars $beforeFirstNote
          Capture 'action-A18-endpoint-01-first-visit-has-no-history-buttons.png'
        }
        Capture 'no-project-vault-open.png'
        if ($Outline) {
          Neutral-WorkspacePointer
          $boundReader = Reader-Hash $boundHeading
          $boundControls = Workspace-TopHash 68 117
          Vault-Dialog -MouseCancelEvidence 'action-A09-mouse-picker-after-grant.png'
          Neutral-WorkspacePointer
          Capture 'action-A09-mouse-cancel-bound.png'
          if ((Reader-Hash $boundHeading) -cne $boundReader -or
              (Workspace-TopHash 68 117) -cne $boundControls) {
            throw 'Clicking Cancel on the bound picker changed the vault controls or current note'
          }
          $noProjectReport.MouseCancelKeepsBoundReader = $true
        }
        $noProjectReport.NoProject = $true
        if ($InstallZip) { $noProjectReport.InstallFromZip = $true }
        if ($ReaderHistory) {
          # The stock fixture contains only a PNG in this folder. In the notes
          # tree it must be a folder label, never a selectable Markdown leaf.
          $folder = Read-Probe 'empty-folder' 'd:Вложения'
          $digest = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData(
            [Text.Encoding]::UTF8.GetBytes('d:Вложения'))).ToLowerInvariant()
          if ((Get-Content (Join-Path $out 'app-stderr.txt') -Raw) -match "\[trob-tree\] leaf $digest ") {
            throw 'Folder without visible Markdown rendered as a note button'
          }
          Click-Physical $folder.X $folder.Y
          Capture 'empty-folder-row.png'
          $noProjectReport.EmptyFolderRow = $true
          Test-ReaderHistory $noProjectReport
          $noProjectReport.ReaderHistory = $true
          $treeWheel = $null
          if ($ExpectedDpi -eq 144) {
            # At 150% on the 1440x900 runner the last row is below the
            # viewport. Use the same wheel navigation a reader would use.
            $treeWheel = Read-Probe 'leaf' 'n:Версия.md'
            $beforeTreeScroll = Log-Size
            if (![Stage0Ui]::Wheel($h,$treeWheel.X,$treeWheel.Y,-960)) { throw 'Could not scroll the file tree' }
            $null = Read-Probe 'leaf' 'n:Я-превышение.md' -afterChars $beforeTreeScroll
            Capture 'boundary-00-last-tree-row-visible.png'
          }
          $boundaryWait = [Diagnostics.Stopwatch]::StartNew()
          Click-Probe 'leaf' 'n:Я-граница.MARKDOWN'
          $null = Read-Probe 'heading' 'Граница 512 КиБ'
          $null = Read-Probe 'heading' 'Конец граничной заметки'
          Write-Output "Exact-limit note displayed both headings within $($boundaryWait.ElapsedMilliseconds) ms of starting the click."
          Capture 'boundary-01-exact-size.png'
          $beforeTooLarge = Log-Size
          Click-Probe 'leaf' 'n:Я-превышение.md'
          $null = Read-Probe 'read-error' 'Не удалось открыть «Я-превышение.md». Проверьте путь, UTF-8 и размер (до 512 КБ).' -afterChars $beforeTooLarge
          $null = Read-Probe 'heading' 'Конец граничной заметки' -afterChars $beforeTooLarge
          Capture 'boundary-02-over-limit-preserves-note.png'
          $noProjectReport.ReadBoundary = $true
          if ($null -ne $treeWheel) {
            if (![Stage0Ui]::Wheel($h,$treeWheel.X,$treeWheel.Y,960)) { throw 'Could not restore the file tree scroll position' }
            Start-Sleep -Milliseconds 750
          }
        }
        if ($Outline) {
          Test-Outline $noProjectReport
          Test-PluginCloseReopen $homeTabs $unboundArea
          $noProjectReport.CloseReopenRequiresNewGrant = $true

          # Close the entire disposable Windows application normally, then
          # start the same executable with its existing preview profile.
          $pluginFilesBeforeRestart = Profile-Hashes $pluginDir
          if (!$pluginFilesBeforeRestart) { throw 'Installed plugin is missing before restart' }
          Capture 'action-A06-restart-01-old-process-bound.png'
          if ([Stage0Ui]::GetForegroundWindow() -ne $h -or [Stage0Ui]::Pid($h) -ne $app.Id) {
            throw 'Cannot close the wrong foreground window'
          }
          $originalPid = $app.Id
          [System.Windows.Forms.SendKeys]::SendWait('%{F4}')
          if (!$app.WaitForExit(15000)) { throw 'The original editor did not exit after Alt+F4' }
          if ($app.ExitCode -ne 0) { throw "Original editor exited with $($app.ExitCode)" }
          Move-Item -LiteralPath (Join-Path $out 'app-stderr.txt') -Destination (Join-Path $out 'before-restart-stderr.txt')
          $launchTime = Get-Date
          $app = Start-Process -FilePath $exe -PassThru -RedirectStandardError (Join-Path $out 'app-stderr.txt')
          if ($app.Id -eq $originalPid) { throw 'The restart did not prove a distinct editor PID' }
          Write-Output "Editor process restarted: $originalPid -> $($app.Id)."
          $h = [IntPtr]::Zero
          for ($i=0; $i -lt 35; $i++) {
            Require-EditorProcess 'waiting for the restarted window'
            $h = [Stage0Ui]::Editor($app.Id)
            if ($h -ne [IntPtr]::Zero) { break }
            Start-Sleep -Seconds 1
          }
          if ($h -eq [IntPtr]::Zero) { throw 'No interactive window in the restarted editor' }
          [Stage0Ui]::SetForegroundWindow($h) | Out-Null
          Start-Sleep -Seconds 2
          Resize-Editor 960
          if ([Stage0Ui]::GetForegroundWindow() -ne $h) {
            [Stage0Ui]::Click($h,160,-10,1)
            Start-Sleep -Milliseconds 450
          }
          Click 359 18
          Click 379 51
          $null = Read-Probe 'heading' 'Trobsidian'
          Neutral-WorkspacePointer
          Capture 'action-A06-restart-02-unbound.png'
          if ((Workspace-TopHash 43 20) -cne $unboundTabs -or
              (Workspace-TopHash 68 117) -cne $unboundArea -or
              (Profile-Hashes $pluginDir) -cne $pluginFilesBeforeRestart) {
            throw 'After restart the plugin/tab, unbound workspace or installed files differed'
          }
          Vault-Dialog $separateB
          $beforeRestartNote = Log-Size
          Click-Probe 'leaf' 'n:Версия.md'
          $null = Read-Probe 'heading' 'Отдельная база Б' -afterChars $beforeRestartNote
          Capture 'action-A06-restart-03-new-grant.png'
          $noProjectReport.RestartKeepsInstallRequiresNewGrant = $true

          # Toggle only the installed test plugin through the real manager.
          Click-Probe 'install-ui' 'plugins'
          Click-Probe 'install-ui' 'manage'
          $checked = Read-Probe 'plugin-toggle' 'enabled'
          Capture 'action-A07-toggle-01-enabled.png'
          $beforeDisable = Log-Size
          Click-Physical $checked.X $checked.Y
          $null = Read-Probe 'plugin-toggle' 'disabled' -afterChars $beforeDisable
          Capture 'action-A07-toggle-02-disabled.png'
          Click-Probe 'install-ui' 'close-manager'
          Neutral-WorkspacePointer
          if ((Workspace-TopHash 43 20) -cne $homeTabs) {
            Capture 'action-A07-toggle-panel-not-closed.png'
            throw 'Disabling the plugin left an extra tab in the host'
          }
          $beforeDisabledMenu = Log-Size
          Click-Probe 'install-ui' 'plugins'
          $null = Read-Probe 'plugin-toggle' 'menu-empty' -afterChars $beforeDisabledMenu
          Capture 'action-A07-toggle-03-menu-without-plugin.png'
          Click-Probe 'install-ui' 'manage'
          Click-Probe 'plugin-toggle' 'disabled'
          Capture 'action-A07-toggle-04-enabled-again.png'
          Click-Probe 'install-ui' 'close-manager'
          Click 359 18
          Click 379 51
          Neutral-WorkspacePointer
          Capture 'action-A07-toggle-05-reopened-unbound.png'
          if ((Workspace-TopHash 43 20) -cne $unboundTabs -or
              (Workspace-TopHash 68 117) -cne $unboundArea -or
              (Profile-Hashes $pluginDir) -cne $pluginFilesBeforeRestart) {
            throw 'Enabling the plugin changed install bytes or did not reopen one unbound tab'
          }
          Vault-Dialog $separateC
          $beforeAfterToggle = Log-Size
          Click-Probe 'leaf' 'n:Версия.md'
          $null = Read-Probe 'heading' 'Отдельная база В' -afterChars $beforeAfterToggle
          Capture 'action-A07-toggle-06-regrant.png'
          $noProjectReport.PluginToggleResetsWorkspace = $true
          Neutral-WorkspacePointer
          $boundReaderBeforeNativeOpen = Workspace-TopHash 75 110

          # Both compact theme clicks must change what Windows really paints,
          # not merely show a menu item or flip a test-only state.
          Resize-Editor 540
          $dark = Sample-CompactTheme 'menu-theme-01-dark.png'
          $readerBeforeTheme = Workspace-TopHash 75 110
          $beforeTheme = Log-Size
          Click-Probe 'compact-tools' 'menu'
          # Verify the same stock no-document items on the first opening,
          # when visibility can be proven by fresh layout trace entries.
          foreach ($command in @('new','hosts','console','wrap','theme')) {
            $null = Read-Probe 'compact-tools-item' $command -afterChars $beforeTheme
          }
          Capture 'menu-05-compact-actions.png'
          Click-Probe 'compact-tools-item' 'theme'
          $light = Sample-CompactTheme 'menu-theme-02-light.png'
          Click-Probe 'compact-tools' 'menu'
          Click-Probe 'compact-tools-item' 'theme'
          $restored = Sample-CompactTheme 'menu-theme-03-dark-restored.png'
          $sameReaderPixels = (Workspace-TopHash 75 110) -ceq $readerBeforeTheme
          [ordered]@{ DPI=$dpi; Dark=$dark; Light=$light; Restored=$restored; ReaderRestored=$sameReaderPixels } |
            ConvertTo-Json | Set-Content (Join-Path $out 'menu-theme.json')
          if ($dark -gt 85 -or $light -lt 170 -or [Math]::Abs($dark-$restored) -gt 5) {
            throw "Compact theme action did not visibly switch and restore the app theme: $dark -> $light -> $restored"
          }
          if (!$sameReaderPixels) { throw 'Changing theme twice left the vault reader in a different state' }
          $noProjectReport.CompactThemeRoundTrip = $true

          Click-Probe 'compact-tools' 'menu'
          Click-Probe 'compact-tools-item' 'new'
          for ($i=0; $i -lt 12 -and [Stage0Ui]::Title($h) -cnotmatch '^(?:● )?New 1 — TrorPad$'; $i++) {
            Start-Sleep -Milliseconds 250
          }
          Capture 'menu-06-compact-new-tab.png'
          if ([Stage0Ui]::Title($h) -cnotmatch '^(?:● )?New 1 — TrorPad$') {
            throw 'New tab in the compact menu did not create an actual native document'
          }
          $noProjectReport.CompactToolbarNewTab = $true

          # Keep the draft in the synthetic native tab; never write a file.
          $line = ('WWWW 12345 Wrap audit alphabet READY ' * 45).TrimEnd()
          Click 115 83
          Write-ClipboardText $line
          Require-FocusedText $line 'compact-wrap-before' -Exact
          [System.Windows.Forms.SendKeys]::SendWait('^{HOME}')
          $off = Wrapped-EditorInk 'menu-wrap-01-off.png'
          Click-Probe 'compact-tools' 'menu'
          Click-Probe 'compact-tools-item' 'wrap'
          $on = Wrapped-EditorInk 'menu-wrap-02-on.png'
          Click-Probe 'compact-tools' 'menu'
          Click-Probe 'compact-tools-item' 'wrap'
          $restored = Wrapped-EditorInk 'menu-wrap-03-off-restored.png'
          [ordered]@{ DPI=$dpi; Off=$off; On=$on; Restored=$restored; DraftLength=$line.Length } |
            ConvertTo-Json | Set-Content (Join-Path $out 'menu-wrap.json')
          if ($off -gt 20 -or $restored -gt 20 -or $on -lt 100) {
            throw "Compact wrap action did not visibly wrap and restore the synthetic line: $off -> $on -> $restored"
          }
          if ([Stage0Ui]::Title($h) -cne '● New 1 — TrorPad') {
            throw 'Changing wrap changed the active unsaved native tab'
          }
          Click 115 83
          Require-FocusedText $line 'compact-wrap-restored' -Exact
          $noProjectReport.CompactWrapRoundTrip = $true

          # A20: characterize how the exact current candidate distinguishes
          # a real host open from a click inside the already granted vault.
          # The raw editor is a measured gap, not the desired acceptance.
          Resize-Editor 960
          [System.Windows.Forms.SendKeys]::SendWait('^o')
          $dialog = [IntPtr]::Zero
          for ($i=0; $i -lt 35; $i++) {
            $front = [Stage0Ui]::GetForegroundWindow()
            if ($front -ne $h -and [Stage0Ui]::ClassName($front) -eq '#32770' -and [Stage0Ui]::Pid($front) -eq $app.Id) {
              $dialog = $front
              break
            }
            Start-Sleep -Milliseconds 250
          }
          if ($dialog -eq [IntPtr]::Zero) {
            Capture 'action-A20-open-dialog-missing.png'
            throw 'Ctrl+O did not open a native file picker owned by TrorPad'
          }
          Capture 'action-A20-01-native-file-picker.png' $dialog
          [System.Windows.Forms.SendKeys]::SendWait('%n')
          Write-ClipboardText ([IO.Path]::GetFullPath($nativeOpenMd))
          [System.Windows.Forms.SendKeys]::SendWait('{ENTER}')
          for ($i=0; $i -lt 30 -and [Stage0Ui]::GetForegroundWindow() -ne $h; $i++) {
            Start-Sleep -Milliseconds 250
          }
          if ([Stage0Ui]::GetForegroundWindow() -ne $h) {
            Capture 'action-A20-native-picker-not-closed.png' $dialog
            throw 'Choosing the Markdown fixture did not return to TrorPad'
          }
          $nativeTitle = 'A20-Preview.md — TrorPad'
          for ($i=0; $i -lt 12 -and [Stage0Ui]::Title($h) -cne $nativeTitle; $i++) {
            Start-Sleep -Milliseconds 250
          }
          Capture 'action-A20-02-native-open.png'
          if ([Stage0Ui]::Title($h) -cne $nativeTitle) {
            throw 'A20 characterization no longer shows the expected separate Markdown source tab; inspect before drawing a conclusion'
          }
          Click 115 83
          $raw = Require-FocusedText '# Windows A20 preview' 'native-md-source' -ReturnValue
          if (!$raw.Contains('**Distinct synthetic reader fixture**')) {
            throw 'The separate Markdown source tab did not expose raw Markdown syntax'
          }
          [System.Windows.Forms.SendKeys]::SendWait('^{HOME}')
          Click 359 18
          Click 379 51
          Neutral-WorkspacePointer
          Capture 'action-A20-03-existing-vault-note.png'
          # The host title still names the last native document even with
          # a plugin panel in the foreground. Check the live reader instead.
          if ((Workspace-TopHash 75 110) -cne $boundReaderBeforeNativeOpen) {
            throw 'Returning to Trobsidian did not restore the already bound reader'
          }
          $oldHeading = Read-Probe 'heading' 'Отдельная база В'
          $beforeTreePixels = Reader-Hash $oldHeading
          $beforeTreeA20 = Log-Size
          Click-Probe 'leaf' 'n:A20-Preview.md'
          $newHeading = Read-Probe 'heading' 'Windows A20 preview' -afterChars $beforeTreeA20
          Neutral-WorkspacePointer
          Capture 'action-A20-04-same-file-in-reader.png'
          if ((Reader-Hash $newHeading) -ceq $beforeTreePixels) {
            throw 'The verified reader heading region still shows the previous note'
          }
          [ordered]@{ DPI=$dpi; NativeRawSource=$true; SameFileRenderedFromTree=$true; AutomaticReaderAccepted=$false } |
            ConvertTo-Json | Set-Content (Join-Path $out 'action-A20.json')
          $noProjectReport.NativeMarkdownRouteMeasured = $true
        }
        if ((Profile-Hashes $separateB) + (Profile-Hashes $separateC) -cne $separateBefore) { throw 'Changed separate vault bytes' }
        $noProjectReport.SeparateBytesUnchanged = $true
        if ((Profile-Hashes $stock) -cne $stockBefore) { throw 'Changed stock TrorPad profile' }
        $noProjectReport.StockProfileUnchanged = $true
      } finally { $noProjectReport | ConvertTo-Json | Set-Content (Join-Path $out 'desktop-checks.json') }
      return
    }
    try {
      Click 318 54
      Click 360 133
      [System.Windows.Forms.SendKeys]::SendWait('^{END}')
      Write-ClipboardText ' // unsaved native probe'
      Require-DirtyPhpTitle 'before-tree'
      $phpDraft = Require-FocusedText 'unsaved native probe' 'before-tree' -ReturnValue
      if (!$phpDraft.Contains('<?php echo 42;')) { throw 'Synthetic PHP header not in edited buffer' }
      $report.PhpDirtyBefore = $true
      [System.Windows.Forms.SendKeys]::SendWait('{RIGHT}')
      Capture '01-dirty-native-php.png'
      if ($ActionAudit) {
        Neutral-WorkspacePointer
        $nativeProjectTabs = Client-RegionHash 260 43 370 20
      }
      Click 359 18
      Capture '02-plugins-menu.png'
      Click 379 51
      $null = Read-Probe 'heading' 'Trobsidian'
      if ($NativeVault) {
        if ($ActionAudit) {
          Neutral-WorkspacePointer
          $projectUnbound = Client-RegionHash 267 68 420 115
        }
        Vault-Dialog $separateB
        $report.NativeFolderPicker = $true
      } else {
        Click-Probe 'button' 'use_project'
      }
      $null = Read-Probe 'branch' 'd:Папка А'
      $null = Read-Probe 'branch' 'd:Папка Б'
      $report.Bound = $true
      Capture '03-tree-bound.png'
      Open-Note 'Папка А' 'Заметка А' '04-note-a.png'
      $report.NoteA = $true
      Open-Note 'Папка Б' 'Заметка Б' '05-note-b.png'
      $report.NoteB = $true
      $wide = Read-Probe 'layout' 'wide'
      $wideFile = Read-Probe 'leaf' 'n:Папка Б/Заметка.md'
      $wideReading = Read-Probe 'heading' 'Заметка Б'
      if ($wideFile.X -ge $wide.X -or ($wideReading.X - $wideFile.X) -lt 100) {
        throw 'Note heading is not in the reader to the right of its file row'
      }
      $report.WideSidebar = $true
      if ((Get-FileHash (Join-Path $out '04-note-a.png')).Hash -eq
          (Get-FileHash (Join-Path $out '05-note-b.png')).Hash) { throw 'Two distinct notes did not produce different frames' }
      if ($ActionAudit) {
        # Modify only the synthetic vault, then restore its original byte snapshot.
        $activeHeading = Read-Probe 'heading' 'Заметка Б'
        $activeSignature = Reader-Hash $activeHeading

        # A is open from the earlier real click and B is the selected note.
        # A's children occupy space above B. Collapsing must move the B
        # branch up, and reopening must return it without changing the note.
        $branchB = Read-Probe 'branch' 'd:Папка Б'
        $closingA = Log-Size
        Click-Probe 'branch' 'd:Папка А'
        $collapsedB = Read-Probe 'branch' 'd:Папка Б' -afterChars $closingA
        if (($branchB.Y - $collapsedB.Y) -lt 12 -or (Reader-Hash $activeHeading) -cne $activeSignature) {
          throw 'Collapsing folder A did not hide its child or changed the note'
        }
        Capture 'action-A12-01-tree-collapsed.png'
        $openingA = Log-Size
        Click-Probe 'branch' 'd:Папка А'
        $restoredB = Read-Probe 'branch' 'd:Папка Б' -afterChars $openingA
        if ([Math]::Abs($branchB.Y - $restoredB.Y) -gt 2 -or (Reader-Hash $activeHeading) -cne $activeSignature) {
          throw 'Reopening folder A did not restore its child or changed the note'
        }
        Capture 'action-A12-02-tree-reopened.png'
        $report.FolderCollapseReopenKeepsReader = $true

        # B is already selected. Repeated clicks may repaint it but may
        # not add another B entry to the Back/Forward history.
        Click-Probe 'leaf' 'n:Папка Б/Заметка.md'
        Click-Probe 'leaf' 'n:Папка Б/Заметка.md'
        if ((Reader-Hash $activeHeading) -cne $activeSignature) { throw 'Repeated file clicks changed the visible note' }
        $beforeOneBack = Log-Size
        Click-Probe 'button' 'note_back'
        $backOffset = Read-ReaderScroll 'Папка А/Заметка.md' $beforeOneBack
        if ($backOffset -ne 0) { throw 'One Back action did not restore note A at the top' }
        Capture 'action-A14-01-one-back-after-repeat.png'
        $beforeOneForward = Log-Size
        Click-Probe 'button' 'note_forward'
        $forwardOffset = Read-ReaderScroll 'Папка Б/Заметка.md' $beforeOneForward
        if ($forwardOffset -ne 0 -or (Reader-Hash $activeHeading) -cne $activeSignature) {
          throw 'One Forward action did not restore the same note B'
        }
        Capture 'action-A14-02-forward-after-repeat.png'
        $report.RepeatedNoteDoesNotDuplicateHistory = $true

        $added = Join-Path $separateB 'Действие проверки.md'
        $renamed = Join-Path $separateB 'Переименованная проверка.md'
        try {
          '# Новая внешняя заметка' | Set-Content -LiteralPath $added -Encoding utf8
          $beforeRefresh = Log-Size
          Click-Probe 'button' 'refresh_tree'
          $null = Read-Probe 'leaf' 'n:Действие проверки.md' -afterChars $beforeRefresh
          if ((Reader-Hash $activeHeading) -cne $activeSignature) { throw 'Refreshing an added note changed the open reader' }
          Move-Item -LiteralPath $added -Destination $renamed
          $beforeRename = Log-Size
          Click-Probe 'button' 'refresh_tree'
          $null = Read-Probe 'leaf' 'n:Переименованная проверка.md' -afterChars $beforeRename
          if ((Reader-Hash $activeHeading) -cne $activeSignature) { throw 'Refreshing a renamed note changed the open reader' }
          Capture 'action-A11-refreshed-and-note-preserved.png'
        } finally {
          foreach ($fixture in @($added,$renamed)) {
            if (Test-Path -LiteralPath $fixture) { Remove-Item -LiteralPath $fixture }
          }
        }
        Click-Probe 'button' 'refresh_tree'
        $report.RefreshAfterExternalChanges = $true

        # Add a genuinely zero-byte file in the existing open folder.
        # Keep the original synthetic vault snapshot for the final hash check.
        $emptyNote = Join-Path $separateB 'Папка А/Пустая.md'
        $siblingBeforeEmpty = Read-Probe 'branch' 'd:Папка Б'
        try {
          [IO.File]::WriteAllBytes($emptyNote,[byte[]]@())
          if ((Get-Item -LiteralPath $emptyNote).Length -ne 0) { throw 'Empty fixture contains bytes' }
          $beforeEmptyRefresh = Log-Size
          Click-Probe 'button' 'refresh_tree'
          $emptyLeaf = Read-Probe 'leaf' 'n:Папка А/Пустая.md' -afterChars $beforeEmptyRefresh
          $siblingWithEmpty = Read-Probe 'branch' 'd:Папка Б' -afterChars $beforeEmptyRefresh
          if (($siblingWithEmpty.Y - $siblingBeforeEmpty.Y) -lt 12) { throw 'The empty note did not add a visible row' }
          $beforeEmptyOpen = Log-Size
          Click-Physical $emptyLeaf.X $emptyLeaf.Y
          $emptyLabel = Read-Probe 'reader-empty-note' 'Пустая заметка.' -afterChars $beforeEmptyOpen
          $emptyPixels = Reader-Hash $emptyLabel
          $emptyScroll = Read-ReaderScroll 'Папка А/Пустая.md' $beforeEmptyOpen
          if ($emptyScroll -ne 0) { throw 'Empty note opened away from its top' }
          Require-DirtyPhpTitle 'empty-note'
          Capture 'action-A15-zero-byte-markdown.png'
          $report.EmptyMarkdownOpensInReader = $true
          $backFromEmpty = Log-Size
          Click-Probe 'button' 'note_back'
          $null = Read-ReaderScroll 'Папка Б/Заметка.md' $backFromEmpty
        } finally {
          if (Test-Path -LiteralPath $emptyNote) { Remove-Item -LiteralPath $emptyNote }
        }
        $beforeDeleteRefresh = Log-Size
        Click-Probe 'button' 'refresh_tree'
        $siblingAfterDelete = Read-Probe 'branch' 'd:Папка Б' -afterChars $beforeDeleteRefresh
        if ([Math]::Abs($siblingAfterDelete.Y - $siblingBeforeEmpty.Y) -gt 2 -or
            (Reader-Hash $activeHeading) -cne $activeSignature) {
          throw 'Refreshing after external deletion did not remove the row or changed the still-open note'
        }
        Capture 'action-A11-deleted-row-removed.png'
        $report.RefreshRemovesDeletedNote = $true

        # The deleted fixture is still the next history entry after Back.
        # Enter it via the actual Forward button, not through the tree.
        $beforeMissingHistory = Log-Size
        Click-Probe 'button' 'note_forward'
        $null = Read-Probe 'read-error' 'Не удалось открыть «Папка А/Пустая.md». Проверьте путь, UTF-8 и размер (до 512 КБ).' -afterChars $beforeMissingHistory
        $null = Read-Probe 'heading' 'Заметка Б' -afterChars $beforeMissingHistory
        Require-DirtyPhpTitle 'history-entry-missing'
        Capture 'action-A18-missing-history-current-reader.png'
        try {
          # Restore only this disposable fixture, without refreshing the tree.
          # A second Forward must open it from the same history position.
          [IO.File]::WriteAllBytes($emptyNote,[byte[]]@())
          $beforeHistoryRetry = Log-Size
          Click-Probe 'button' 'note_forward'
          # Equal text/geometry is logged only once. Require a fresh page
          # signal AND compare the actual currently painted label region.
          if ((Read-ReaderScroll 'Папка А/Пустая.md' $beforeHistoryRetry) -ne 0) {
            throw 'Retrying the unavailable history entry did not restore its position'
          }
          if ((Reader-Hash $emptyLabel) -cne $emptyPixels) {
            Capture 'action-A18-restored-label-mismatch.png'
            throw 'Retrying the unavailable history entry did not paint the original empty-note label'
          }
          Capture 'action-A18-restored-history-target.png'
          $beforeBackFromRetry = Log-Size
          Click-Probe 'button' 'note_back'
          $null = Read-ReaderScroll 'Папка Б/Заметка.md' $beforeBackFromRetry
          if ((Reader-Hash $activeHeading) -cne $activeSignature) {
            throw 'Back after retry kept the wrong note or did not clear the error'
          }
          Require-DirtyPhpTitle 'history-entry-restored'
          $report.UnavailableForwardKeepsReaderAndHistory = $true
        } finally {
          if (Test-Path -LiteralPath $emptyNote) { Remove-Item -LiteralPath $emptyNote }
        }
      }
      Click-Probe 'leaf' 'n:Строки CRLF.MD'
      $null = Read-Probe 'heading' 'UTF-8 BOM'
      $report.BomCrLf = $true
      Capture '07-bom-crlf.png'
      $beforeBadFile = ([string](Get-Content (Join-Path $out 'app-stderr.txt') -Raw)).Length
      Click-Probe 'leaf' 'n:Не UTF-8.md'
      $null = Read-Probe 'read-error' 'Не удалось открыть «Не UTF-8.md». Проверьте путь, UTF-8 и размер (до 512 КБ).'
      $null = Read-Probe 'heading' 'UTF-8 BOM' -afterChars $beforeBadFile
      $report.InvalidEncoding = $true
      Capture '08-invalid-encoding-with-note.png'
      $resizing = Log-Size
      Resize-Editor 540
      $null = Read-Probe 'layout' 'narrow_reader' -afterChars $resizing
      $narrowHeading = Read-Probe 'heading' 'UTF-8 BOM' -afterChars $resizing
      if ($ActionAudit) { $narrowSignature = Reader-Hash $narrowHeading }
      Capture '09-narrow-reading.png'
      $beforeFiles = Log-Size
      Click-Probe 'nav' 'files'
      $null = Read-Probe 'layout' 'narrow_files' -afterChars $beforeFiles
      $leaf = Read-Probe 'leaf' 'n:Папка А/Заметка.md' -afterChars $beforeFiles
      Capture '10-narrow-files-expanded.png'
      if ($ActionAudit) {
        if ((Reader-Hash $narrowHeading) -ceq $narrowSignature) { throw 'The files view still displays the old reader' }
        Click-Probe 'nav' 'reader'
        if ((Reader-Hash $narrowHeading) -cne $narrowSignature) { throw 'The manual reading action failed to restore the previous note' }
        Capture 'action-A16-manual-reading.png'
        Click-Probe 'nav' 'files'
        if ((Reader-Hash $narrowHeading) -ceq $narrowSignature) { throw 'The manual files action did not leave the reader' }
        $report.NarrowManualReading = $true
      }
      $beforeOpen = Log-Size
      Click-Physical $leaf.X $leaf.Y
      $null = Read-Probe 'layout' 'narrow_reader' -afterChars $beforeOpen
      $null = Read-Probe 'heading' 'Заметка А' -afterChars $beforeOpen
      Capture '11-narrow-one-click-note.png'
      $restoring = Log-Size
      Resize-Editor 960
      $null = Read-Probe 'layout' 'wide' -afterChars $restoring
      $report.NarrowNavigator = $true
      if ($NativeVault) {
        Click-Probe 'leaf' 'n:Версия.md'
        $point = Read-Probe 'heading' 'Отдельная база Б'
        $signature = Reader-Hash $point
        Vault-Dialog -Cancel
        if ((Reader-Hash $point) -cne $signature) { throw 'Cancelling the picker changed the previously visible note' }
        $report.CancelKeepsNote = $true
        Capture '12-cancel-keeps-note.png'
        $beforeSwitch = Log-Size
        Vault-Dialog $separateC
        # The old leaf may occupy the same position; reread its latest visible probe.
        Click-Probe 'leaf' 'n:Версия.md'
        $secondVaultHeading = Read-Probe 'heading' 'Отдельная база В' -afterChars $beforeSwitch
        Capture '13-switch-vault-same-name.png'
        $report.SwitchesIndependentFolder = $true
        if ((Profile-Hashes $separateB) + (Profile-Hashes $separateC) -cne $separateBefore -or
            (Get-FileHash (Join-Path $vault 'Версия.md')).Hash -cne $projectProbeHash) { throw 'Changed project or separate vault bytes' }
        $report.SeparateBytesUnchanged = $true
      }
      if ($ActionAudit) {
        Neutral-WorkspacePointer
        $previousNote = Reader-Hash $secondVaultHeading
        $activeProjectTabs = Client-RegionHash 260 43 370 20
        Click 318 54
        Require-DirtyPhpTitle 'project-menu-refocus'
        Click 360 133
        Require-FocusedText $phpDraft 'project-menu-refocus' -Exact
        Click 359 18
        Click 379 51
        Neutral-WorkspacePointer
        Capture 'action-A05-project-menu-refocus.png'
        if ((Reader-Hash $secondVaultHeading) -cne $previousNote -or
            (Client-RegionHash 260 43 370 20) -cne $activeProjectTabs) {
          throw 'Menu reentry from the dirty PHP tab changed the visible reader or project tab strip'
        }
        $report.ProjectReentryKeepsReaderAndDraft = $true

        # X on the only Trobsidian tab in the 96 DPI wide project fixture.
        # The neighbouring PHP tab is never closed or saved.
        Click 558 54
        Click 318 54
        Require-DirtyPhpTitle 'plugin-closed-project'
        Neutral-WorkspacePointer
        Capture 'action-A06-project-plugin-closed.png'
        if ((Client-RegionHash 260 43 370 20) -cne $nativeProjectTabs) {
          throw 'Closing Trobsidian did not restore the original PHP and Markdown tab strip'
        }
        Click 360 133
        Require-FocusedText $phpDraft 'plugin-closed-project' -Exact
        Click 359 18
        Click 379 51
        Neutral-WorkspacePointer
        Capture 'action-A06-project-plugin-reopened.png'
        if ((Client-RegionHash 267 68 420 115) -cne $projectUnbound) {
          throw 'Reopened Trobsidian did not return to the unbound state in the open project'
        }
        Click 318 54
        Require-DirtyPhpTitle 'plugin-reopened-project'
        Click 360 133
        Require-FocusedText $phpDraft 'plugin-reopened-project' -Exact
        $report.ProjectCloseReopenKeepsDraft = $true
      }
      Click 318 54
      Require-DirtyPhpTitle 'after-tree'
      Click 360 133
      Require-FocusedText $phpDraft 'after-tree' -Exact
      $report.PhpExactAfter = $true
      Capture '06-php-returned-dirty.png'
      node tests/reference/fixture.mjs verify $vault | Set-Content (Join-Path $out 'after.json')
      if ($LASTEXITCODE -ne 0 -or (Get-FileHash $php).Hash -ne $phpSha) { throw 'Synthetic file changed' }
      $report.DiskUnchanged = $true
      if ((Profile-Hashes $stock) -cne $stockBefore) { throw 'Preview changed the stock TrorPad profile' }
      $report.StockProfileUnchanged = $true
    } finally { $report | ConvertTo-Json | Set-Content (Join-Path $out 'desktop-checks.json') }
  } catch {
    $incident = $_
    # Keep the original assertion even if a diagnostic API is unavailable.
    try {
      $app.Refresh()
      $state = if ($app.HasExited) { 'exited 0x' + ([int]$app.ExitCode).ToString('X8') } else { 'still running' }
      $stack = $incident.ScriptStackTrace
      @("TrorPad test PID: $($app.Id) ($state)", "Failure: $incident", "Stack: $stack") |
        Set-Content (Join-Path $out 'editor-failure.txt')
      if ($app.HasExited) {
        for ($i=0; $i -lt 5; $i++) {
          # Application events refer only to this synthetic runner's test EXE.
          $events = @(Get-WinEvent -FilterHashtable @{
              LogName='Application'; ID=1000,1001; StartTime=$launchTime
            } -MaxEvents 12 -ErrorAction SilentlyContinue | Where-Object { $_.Message -match 'trorpad\.exe' })
          if ($events.Count) {
            $events | Select-Object -First 4 TimeCreated,Id,ProviderName,Message |
              Format-List | Out-File (Join-Path $out 'editor-failure.txt') -Append
            break
          }
          Start-Sleep -Milliseconds 500
        }
      }
      Get-Content (Join-Path $out 'editor-failure.txt')
    } catch { Write-Output "Additional process diagnostics unavailable: $_" }
    throw $incident
  } finally {
    if (!$app.HasExited) { Stop-Process -Id $app.Id -ErrorAction SilentlyContinue }
    if (Test-Path (Join-Path $out 'app-stderr.txt')) { Get-Content (Join-Path $out 'app-stderr.txt') }
  }
} finally { Stop-Transcript }
