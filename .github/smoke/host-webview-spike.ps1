$ErrorActionPreference = 'Stop'
$root = (Get-Location).Path
$out = Join-Path $root '.webview-evidence'
$bin = Join-Path $env:RUNNER_TEMP 'trobsidian-webview'
$vault = Join-Path $bin 'База с пробелом'
New-Item -ItemType Directory -Force $out,$bin | Out-Null
Start-Transcript -Path (Join-Path $out 'run.txt')
$auditEnabled = $env:TROB_AUDIT_WFP -eq 'true'
$auditBackup = $null
$runtimeBlock = $auditEnabled -and $env:TROB_BLOCK_WFP -eq 'true'
$runtimeBlockGroup = $null
try {
  $release = 'https://github.com/Jozef2J/tror/releases/download/v0.54.0'
  $exe = Join-Path $bin 'trorpad.exe'
  if (![IO.File]::Exists($env:TROB_SPIKE_HOST)) { throw 'Expected an opt-in host prototype reviewed in this workflow' }
  Copy-Item $env:TROB_SPIKE_HOST $exe
  $env:TROR_WEBVIEW_SPIKE='1'
  # Published SHA256SUMS at the pinned upstream tag.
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
  [StructLayout(LayoutKind.Sequential)] struct GuiThreadInfo {
    public uint size, flags;
    public IntPtr active, focus, capture, menu, moveSize, caret;
    public Rect caretRect;
  }
  [DllImport("user32.dll")] static extern bool GetGUIThreadInfo(uint threadId, ref GuiThreadInfo info);
  public static string DescribeFocus(IntPtr expected) {
    var info=new GuiThreadInfo { size=(uint)Marshal.SizeOf<GuiThreadInfo>() };
    if (!GetGUIThreadInfo(0,ref info)) return "unavailable";
    if (info.focus==expected) return "native editor";
    return info.focus==IntPtr.Zero ? "none" : "native class "+ClassName(info.focus);
  }
  public static bool NativeEditorHasKeyboard(IntPtr expected) {
    var info=new GuiThreadInfo { size=(uint)Marshal.SizeOf<GuiThreadInfo>() };
    return GetForegroundWindow()==expected && GetGUIThreadInfo(0,ref info) && info.focus==expected;
  }
  [DllImport("user32.dll")] static extern IntPtr GetKeyboardLayout(uint threadId);
  [DllImport("user32.dll")] static extern int GetKeyboardLayoutList(int count, [Out] IntPtr[] layouts);
  [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern IntPtr LoadKeyboardLayout(string name, uint flags);
  [DllImport("user32.dll",SetLastError=true)] static extern bool PostMessage(IntPtr hwnd,uint msg,UIntPtr wParam,IntPtr lParam);
  static IntPtr FocusInside(IntPtr host) {
    var info=new GuiThreadInfo { size=(uint)Marshal.SizeOf<GuiThreadInfo>() };
    return GetForegroundWindow()==host && GetGUIThreadInfo(0,ref info) ? info.focus : IntPtr.Zero;
  }
  static int LanguageId(IntPtr layout) => (int)(layout.ToInt64() & 0xFFFF);
  public static int FocusLanguage(IntPtr host) {
    var hwnd=FocusInside(host);
    if(hwnd==IntPtr.Zero) return 0;
    uint thread=GetWindowThreadProcessId(hwnd,out uint process);
    return thread==0 ? 0 : LanguageId(GetKeyboardLayout(thread));
  }
  public static string LoadedLayoutLanguages() {
    var layouts=new IntPtr[GetKeyboardLayoutList(0,null)];
    int count=GetKeyboardLayoutList(layouts.Length,layouts);
    return String.Join(",",Array.ConvertAll(layouts,l => LanguageId(l).ToString("X4")),0,count);
  }
  public static bool RequestLanguage(IntPtr host,string klid,int lang) {
    var hwnd=FocusInside(host);
    if(hwnd==IntPtr.Zero) return false;
    var layouts=new IntPtr[GetKeyboardLayoutList(0,null)];
    GetKeyboardLayoutList(layouts.Length,layouts);
    var layout=Array.Find(layouts,l => LanguageId(l)==lang);
    if(layout==IntPtr.Zero) layout=LoadKeyboardLayout(klid,0);
    return LanguageId(layout)==lang && PostMessage(hwnd,0x0050,UIntPtr.Zero,layout);
  }
  [StructLayout(LayoutKind.Sequential)] struct KeyboardInput {
    public ushort vk,scan;
    public uint flags,time;
    public UIntPtr extra;
  }
  [StructLayout(LayoutKind.Sequential)] struct MouseInput {
    public int dx,dy;
    public uint data,flags,time;
    public UIntPtr extra;
  }
  [StructLayout(LayoutKind.Explicit)] struct DeviceInput {
    [FieldOffset(0)] public KeyboardInput keyboard;
    [FieldOffset(0)] public MouseInput mouse;
  }
  [StructLayout(LayoutKind.Sequential)] struct Input {
    public uint type;
    public DeviceInput device;
  }
  [DllImport("user32.dll",SetLastError=true)] static extern uint SendInput(uint count,Input[] inputs,int size);
  static Input Scan(ushort code,bool up) {
    return new Input { type=1,device=new DeviceInput {
      keyboard=new KeyboardInput { scan=code,flags=up ? 10u : 8u } } };
  }
  static void SendScans(IntPtr host,Input[] inputs) {
    if(FocusInside(host)==IntPtr.Zero) throw new Exception("Editor lost focus before physical key input");
    if(SendInput((uint)inputs.Length,inputs,Marshal.SizeOf<Input>())!=(uint)inputs.Length)
      throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
  }
  public static void TypePhysicalAbc(IntPtr host) {
    SendScans(host,new Input[]{Scan(0x1e,false),Scan(0x1e,true),Scan(0x30,false),Scan(0x30,true),Scan(0x2e,false),Scan(0x2e,true)});
  }
  public static void PhysicalCtrl(IntPtr host,ushort key) {
    SendScans(host,new Input[]{Scan(0x1d,false),Scan(key,false),Scan(key,true),Scan(0x1d,true)});
  }
  public static int InputSize() => Marshal.SizeOf<Input>();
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
  if ($auditEnabled) {
    . (Join-Path $PSScriptRoot 'audit-webview-startup.ps1')
    $auditBackup = Join-Path $env:RUNNER_TEMP ("trobsidian-audit-policy-$PID.csv")
    if ($runtimeBlock) {
      $runtimeBlockGroup = 'trobsidian-webview-test-' + [Guid]::NewGuid().ToString('N')
      $runtimeRules = Set-RuntimeOutboundBlock $runtimeBlockGroup
      Write-Output "Runner-only outbound block active for $runtimeRules installed Runtime binaries."
    }
    $auditStart = Start-StartupAudit $auditBackup
    $auditControls = Send-LoopbackControls
  }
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
    $expectedDpi = if ($env:TROB_EXPECT_DPI) { [int]$env:TROB_EXPECT_DPI } else { 96 }
    if ($expectedDpi -notin 96,120,144 -or $dpi -ne $expectedDpi) {
      throw "Expected actual window DPI $expectedDpi, got $dpi"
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
    if (![Stage0Ui]::SetWindowPos($h,[IntPtr]::Zero,0,0,960,700,4)) { throw "Could not size the editor window" }
    Start-Sleep -Seconds 1
    if ([Stage0Ui]::GetForegroundWindow() -ne $h) {
      [Stage0Ui]::Click($h,160,-10,1)
      Start-Sleep -Milliseconds 450
    }
    function Click($x,$y) {
      if ([Stage0Ui]::GetForegroundWindow() -ne $h) {
        Capture 'editor-not-foreground.png'
        throw "Editor lost foreground before input at $x,$y"
      }
      $scale = $dpi / 96.0
      [Stage0Ui]::Click($h,[int]($x*$scale),[int]($y*$scale),1)
      Start-Sleep -Milliseconds 650
    }
    function Count-State($state) {
      $log = [string](Get-Content (Join-Path $out 'app-stderr.txt') -Raw)
      return [regex]::Matches($log, '\[trob-webview-spike\] '+[regex]::Escape($state)+'\b').Count
    }
    function Require-State($state,$count) {
      for ($i=0; $i -lt 28; $i++) {
        if ((Count-State $state) -ge $count) { return }
        Start-Sleep -Milliseconds 350
      }
      Capture ('state-failed-'+$state+'.png')
      throw "Expected WebView transition '$state' number $count."
    }
    function Test-ProbePaint($bmp,$rect) {
      $hits = 0
      # Keep samples inside the rendered pane, not in fixed window fractions.
      # At 150%, wrapped headings can cover most of a sparse window-wide grid.
      $fractions = @(0.10,0.25,0.40,0.55,0.70,0.85)
      foreach ($x in $fractions) {
        foreach ($y in $fractions) {
          if (Is-ProbeBlue ($bmp.GetPixel($rect.L+[int]($x*$rect.W),$rect.T+[int]($y*$rect.H)))) { $hits++ }
        }
      }
      return ($hits -ge 18)
    }
    function Require-PaintedSurface($name) {
      $target = Join-Path $out $name
      for ($attempt=0; $attempt -lt 20; $attempt++) {
        $rect = Get-ProbeCaptureRect (Last-SurfaceBounds)
        Capture $name
        $bmp = [System.Drawing.Bitmap]::new($target)
        try {
          if (Test-ProbePaint $bmp $rect) { return }
        } finally { $bmp.Dispose() }
        Start-Sleep -Milliseconds 400
      }
      throw "WebView child was created but the static test page was not visible in $name"
    }
    function Last-SurfaceBounds {
      $log = [string](Get-Content (Join-Path $out 'app-stderr.txt') -Raw)
      $pattern = '\[trob-webview-spike\] (?:visible|bounds) Bounds \{ x: (\d+), y: (\d+), width: (\d+), height: (\d+) \}'
      $m = [regex]::Matches($log, $pattern)
      if ($m.Count -eq 0) { throw 'No physical WebView bounds logged' }
      $g = $m[$m.Count-1].Groups
      return [pscustomobject]@{ X=[int]$g[1].Value; Y=[int]$g[2].Value; W=[int]$g[3].Value; H=[int]$g[4].Value }
    }
    function Set-TestWindowSize($width,$height) {
      $prior = Count-State 'bounds'
      if (![Stage0Ui]::SetWindowPos($h,[IntPtr]::Zero,0,0,$width,$height,4)) {
        throw "Failed to size test editor to ${width}x${height}"
      }
      Require-State 'bounds' ($prior+1)
      Start-Sleep -Milliseconds 400
    }
    function Is-ProbeBlue($c) {
      return [Math]::Abs($c.R-24) -le 8 -and [Math]::Abs($c.G-56) -le 8 -and
             [Math]::Abs($c.B-75) -le 8
    }
    function Get-ProbeCaptureRect($bounds) {
      $client = New-Object Stage0Ui+Rect
      $outer = New-Object Stage0Ui+Rect
      $origin = New-Object Stage0Ui+Point
      if (![Stage0Ui]::GetClientRect($h,[ref]$client) -or
          ![Stage0Ui]::GetWindowRect($h,[ref]$outer) -or
          ![Stage0Ui]::ClientToScreen($h,[ref]$origin)) { throw 'No window geometry' }
      if ($bounds.X -lt 16 -or $bounds.Y -lt 16 -or
          ($bounds.X+$bounds.W) -gt $client.right -or ($bounds.Y+$bounds.H) -gt $client.bottom) {
        throw 'Child bounds extend outside the editor client area'
      }
      $dx = $origin.x - [Math]::Max($screen.Left,$outer.left)
      $dy = $origin.y - [Math]::Max($screen.Top,$outer.top)
      return [pscustomobject]@{ L=$dx+$bounds.X; T=$dy+$bounds.Y; W=$bounds.W; H=$bounds.H }
    }
    function Test-ProbeClipping($bmp,$rect) {
      $left = $rect.L
      $top = $rect.T
      $bottom = $top + $rect.H
      $insideLeft = $insideTop = $insideBottom = 0
      foreach ($f in @(0.10,0.20,0.30,0.40,0.50,0.60,0.70,0.80,0.90)) {
        $x = $left+[int]($rect.W*$f)
        $y = $top+[int]($rect.H*$f)
        if ((Is-ProbeBlue ($bmp.GetPixel($left-8,$y))) -or
            (Is-ProbeBlue ($bmp.GetPixel($x,$top-8))) -or
            (Is-ProbeBlue ($bmp.GetPixel($x,$bottom+6)))) { return $false }
        if (Is-ProbeBlue ($bmp.GetPixel($left+8,$y))) { $insideLeft++ }
        if (Is-ProbeBlue ($bmp.GetPixel($x,$top+8))) { $insideTop++ }
        if (Is-ProbeBlue ($bmp.GetPixel($x,$bottom-8))) { $insideBottom++ }
      }
      # Text may overlap the inner samples; each edge must still show at least
      # two thirds background on the inside and none at the outside samples.
      return ($insideLeft -ge 6 -and $insideTop -ge 6 -and $insideBottom -ge 6)
    }
    function Require-DockClipping($name,$bounds) {
      $rect = Get-ProbeCaptureRect $bounds
      $bmp = [System.Drawing.Bitmap]::new((Join-Path $out $name))
      try {
        if (!(Test-ProbeClipping $bmp $rect)) { throw "Rendered page does not match dock clipping in $name (pane $($rect.L),$($rect.T) $($rect.W)x$($rect.H))" }
      } finally { $bmp.Dispose() }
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
    function Test-FocusSwatch($bmp,$rect,$r,$g,$b) {
      $hits = 0
      for ($y=$rect.T+5; $y -lt ($rect.T+$rect.H-5); $y+=7) {
        for ($x=$rect.L+5; $x -lt ($rect.L+$rect.W-5); $x+=7) {
          $c = $bmp.GetPixel($x,$y)
          if ([Math]::Abs($c.R-$r) -le 3 -and [Math]::Abs($c.G-$g) -le 3 -and
              [Math]::Abs($c.B-$b) -le 3) {
            $hits++
            if ($hits -ge 10) { return $true }
          }
        }
      }
      return $false
    }
    function Require-WebFocus($stage,$expected) {
      $file = "focus-$stage.png"
      $rect = Get-ProbeCaptureRect (Last-SurfaceBounds)
      for ($n=0; $n -lt 6; $n++) {
        Capture $file
        $bmp = [System.Drawing.Bitmap]::new((Join-Path $out $file))
        try {
          $field = Test-FocusSwatch $bmp $rect 43 213 129
          $button = Test-FocusSwatch $bmp $rect 255 191 46
          if (($expected -eq 'input' -and $field -and !$button) -or
              ($expected -eq 'button' -and $button -and !$field)) {
            Write-Output "Keyboard probe ${stage}: $expected focused."
            return
          }
        } finally { $bmp.Dispose() }
        Start-Sleep -Milliseconds 250
      }
      throw "Focus probe ${stage}: expected $expected (field=$field button=$button)"
    }
    function Test-TabBoundary($stage) {
      for ($n=0; $n -lt 8; $n++) {
        if ([Stage0Ui]::NativeEditorHasKeyboard($h)) { break }
        Start-Sleep -Milliseconds 180
      }
      $native = [Stage0Ui]::NativeEditorHasKeyboard($h)
      Capture ("focus-exit-"+$stage+".png")
      Write-Host ("Keyboard boundary {0}: host={1}; {2}" -f $stage,$native,[Stage0Ui]::DescribeFocus($h))
      return $native
    }
    function Invoke-UiAccessibilityProbe($expected) {
      $helper = Join-Path $PSScriptRoot 'probe-webview-accessibility.ps1'
      $evidence = Join-Path $out "uia-$expected.json"
      $argv = "-NoProfile -MTA -NonInteractive -File `"$helper`" -EditorHandle $($h.ToInt64()) -Expected $expected -Evidence `"$evidence`""
      $proc = Start-Process -FilePath 'powershell.exe' -ArgumentList $argv -NoNewWindow -PassThru `
        -RedirectStandardOutput (Join-Path $out "uia-$expected-out.txt") `
        -RedirectStandardError (Join-Path $out "uia-$expected-error.txt")
      try {
        if (!$proc.WaitForExit(15000)) { throw "UI Automation timed out for $expected" }
        if ($proc.ExitCode -ne 0) { throw "UI Automation failed for $expected (see uia-$expected evidence)" }
        Write-Output "UI Automation confirmed focused $expected."
      } finally {
        if (!$proc.HasExited) { $proc.Kill() }
        $proc.Dispose()
      }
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
    function Switch-ProbeLayout($klid,$lang,$label) {
      if ([Stage0Ui]::FocusLanguage($h) -ne $lang) {
        if (![Stage0Ui]::RequestLanguage($h,$klid,$lang)) {
          Capture "layout-failed-$label.png"
          throw "Cannot request input layout $label (loaded LANGIDs: $([Stage0Ui]::LoadedLayoutLanguages()); focus: $([Stage0Ui]::DescribeFocus($h)))"
        }
        for ($i=0; $i -lt 12; $i++) {
          if ([Stage0Ui]::FocusLanguage($h) -eq $lang) { break }
          Start-Sleep -Milliseconds 200
        }
      }
      $actual = [Stage0Ui]::FocusLanguage($h)
      if ($actual -ne $lang) {
        Capture "layout-failed-$label.png"
        throw ('Focus layout {0}: expected 0x{1:X4}, got 0x{2:X4}' -f $label,$lang,$actual)
      }
      Write-Output ('Focused Windows input layout {0}: 0x{1:X4}' -f $label,$actual)
    }
    function Require-PhysicalInput($expected,$label) {
      Capture "layout-typed-$label.png"
      [System.Windows.Forms.Clipboard]::SetText('sentinel before physical copy')
      [Stage0Ui]::PhysicalCtrl($h,0x1e)
      [Stage0Ui]::PhysicalCtrl($h,0x2e)
      Start-Sleep -Milliseconds 250
      $actual = [System.Windows.Forms.Clipboard]::GetText()
      if ($actual -cne $expected) { throw "Physical input under $label did not match the expected characters" }
      Write-Output "Physical keys produced expected text under $label."
    }
    function Invoke-PhysicalLayoutProbe($original) {
      if ([Stage0Ui]::InputSize() -ne 40) { throw 'Expected x64 SendInput structure' }
      Require-WebFocus 'before-layout-switch' 'input'
      try {
        Switch-ProbeLayout '00000409' 0x0409 'english'
        [Stage0Ui]::PhysicalCtrl($h,0x1e)
        [Stage0Ui]::TypePhysicalAbc($h)
        Start-Sleep -Milliseconds 250
        Require-PhysicalInput 'abc' 'english'
        Switch-ProbeLayout '00000419' 0x0419 'russian'
        Require-WebFocus 'after-layout-switch-to-russian' 'input'
        [Stage0Ui]::PhysicalCtrl($h,0x1e)
        [Stage0Ui]::TypePhysicalAbc($h)
        Start-Sleep -Milliseconds 250
        Require-PhysicalInput 'фис' 'russian'
      } finally {
        Switch-ProbeLayout '00000409' 0x0409 'restored-english'
      }
      [Stage0Ui]::PhysicalCtrl($h,0x1e)
      Write-ClipboardText $original
      Require-FocusedText $original 'after-layout-switch' -Exact
    }
    function Get-ShortcutState {
      $app.Refresh()
      if ($app.HasExited) { throw 'Editor exited during shortcut probe' }
      return [pscustomobject]@{
        Foreground=[Stage0Ui]::GetForegroundWindow()
        Title=[Stage0Ui]::Title($h)
        PhpHash=(Get-FileHash -LiteralPath $php -Algorithm SHA256).Hash
        Created=(Count-State 'created')
        Closed=(Count-State 'closed')
        Hidden=(Count-State 'hidden')
        Served=(Count-State 'served embedded HTML')
      }
    }
    function Assert-ShortcutState($before,$after,$stage) {
      foreach ($property in @('Foreground','Title','PhpHash','Created','Closed','Hidden','Served')) {
        if ($before.$property -cne $after.$property) {
          throw "Shortcut ${stage} changed ${property}: $($before.$property) -> $($after.$property)"
        }
      }
    }
    function Require-IsolatedShortcut($stage,$keys) {
      Require-WebFocus ("before-"+$stage) 'input'
      $before = Get-ShortcutState
      if ($before.Foreground -ne $h -or $before.PhpHash -cne $phpSha -or
          $before.Title -cne '● Index.php — TrorPad') {
        throw "Shortcut ${stage} requires the editor in foreground with dirty PHP and original disk bytes"
      }
      [System.Windows.Forms.SendKeys]::SendWait($keys)
      Start-Sleep -Milliseconds 500
      Capture ("shortcut-after-"+$stage+".png")
      Assert-ShortcutState $before (Get-ShortcutState) $stage
      Require-WebFocus ("after-"+$stage) 'input'
      Require-FocusedText 'Проверка панели' ("after-"+$stage) -Exact
      Write-Output "Shortcut ${stage}: embedded focus, text and PHP disk hash retained; no close or reload."
    }
    function Invoke-ResizeProbe($width,$height) {
      $smallImage = "resize-${width}x${height}.png"
      $wide = Last-SurfaceBounds
      $resizeCreated = Count-State 'created'
      $resizeServed = Count-State 'served embedded HTML'
      Set-TestWindowSize $width $height
      $narrowBounds = Last-SurfaceBounds
      if (($wide.W-$narrowBounds.W) -lt 40 -or ($wide.H-$narrowBounds.H) -lt 40) {
        throw 'Shrinking the editor did not shrink both WebView dimensions'
      }
      Require-PaintedSurface $smallImage
      Require-DockClipping $smallImage $narrowBounds
      Set-TestWindowSize 960 700
      $restored = Last-SurfaceBounds
      if ([Math]::Abs($wide.W-$restored.W) -gt 3 -or [Math]::Abs($wide.H-$restored.H) -gt 3) {
        throw 'Restoring the editor did not restore the WebView size'
      }
      Require-PaintedSurface 'resize-960x700.png'
      Require-DockClipping 'resize-960x700.png' $restored
      if ((Count-State 'created') -ne $resizeCreated -or
          (Count-State 'served embedded HTML') -ne $resizeServed) { throw 'Resizing recreated or reloaded WebView' }
      Write-Output "Resize verified: $($wide.W)x$($wide.H) -> $($narrowBounds.W)x$($narrowBounds.H) -> $($restored.W)x$($restored.H)."
    }
    function Require-FixtureUnchanged {
      node tests/reference/fixture.mjs verify $vault | Set-Content (Join-Path $out 'after.json')
      if ($LASTEXITCODE -ne 0 -or (Get-FileHash $php).Hash -ne $phpSha) { throw 'Native file changed' }
    }
    if ($dpi -eq 144) {
      # Same app and geometry, before opening any plugin pane/WebView.
      if (![Stage0Ui]::SetWindowPos($h,[IntPtr]::Zero,0,0,800,580,4)) { throw 'Could not size native comparison window' }
      Start-Sleep -Milliseconds 700
      if ((Count-State 'created') -ne 0) { throw 'Native comparison requires no WebView' }
      Capture '00-native-only-800x580.png'
      if (![Stage0Ui]::SetWindowPos($h,[IntPtr]::Zero,0,0,960,700,4)) { throw 'Could not restore native comparison window' }
      Start-Sleep -Milliseconds 700
    }
    Capture '01-native.png'
    Click 359 18
    Capture '01a-plugins-menu.png'
    Click 379 51
    Capture '01b-after-menu-selection.png'
    Require-State 'created' 1
    Require-State 'visible' 1
    Require-State 'served embedded HTML' 1
    Require-PaintedSurface '02-visible-with-native-tabs.png'
    if ($auditEnabled) {
      # Allow the real, painted runtime a bounded startup observation window.
      Start-Sleep -Seconds 8
      $auditEnd = (Get-WinEvent -LogName Security -MaxEvents 1).RecordId
      $audit = Measure-StartupAudit $auditStart $auditEnd $app.Id $auditControls
      $audit | Add-Member -NotePropertyName RuntimeBlock -NotePropertyValue $runtimeBlock
      $audit | ConvertTo-Json -Depth 4 | Set-Content (Join-Path $out 'startup-network.json')
      Restore-StartupAudit $auditBackup
      $auditBackup = $null
    }
    if ($dpi -ne 96) {
      $firstInstance = Count-State 'created'
      $hidden = Count-State 'hidden'
      Click 359 18
      Require-State 'hidden' ($hidden+1)
      Capture '03-menu-hides-child.png'
      $visible = Count-State 'visible'
      [System.Windows.Forms.SendKeys]::SendWait('{ESC}')
      Require-State 'visible' ($visible+1)
      $hidden = Count-State 'hidden'
      $phpTabX = if ($dpi -eq 120) { 320 } else { 435 }
      [Stage0Ui]::Click($h,$phpTabX,[int](53*$dpi/96.0),1)
      Require-State 'hidden' ($hidden+1)
      for ($i=0; $i -lt 12; $i++) {
        if ([Stage0Ui]::Title($h) -match '^Index\.php') { break }
        Start-Sleep -Milliseconds 250
      }
      if ([Stage0Ui]::Title($h) -notmatch '^Index\.php') {
        Capture 'failed-native-php.png'
        throw "Expected native PHP at DPI $dpi, got $([Stage0Ui]::Title($h))"
      }
      Capture '05-php-hides-child.png'
      $visible = Count-State 'visible'
      Click 359 18
      Click 379 51
      Require-State 'visible' ($visible+1)
      if ((Count-State 'created') -ne $firstInstance) { throw 'Switching panes recreated the scaled child' }
      Require-PaintedSurface '06-returns-to-child.png'
      Invoke-ResizeProbe 800 580
      Require-FixtureUnchanged
      Write-Output "Actual DPI ${dpi}: scaled WebView remained inside its dock and reused the same child."
      return
    }
    Click 500 254
    Write-ClipboardText 'Проверка панели'
    Require-FocusedText 'Проверка панели' 'embedded-first' -Exact
    Write-Output ("Keyboard focus in test field: " + [Stage0Ui]::DescribeFocus($h))
    Require-WebFocus 'start' 'input'
    $uiaProblems = @()
    try { Invoke-UiAccessibilityProbe 'field' }
    catch { $uiaProblems += $_.Exception.Message; Capture 'uia-field-failed.png' }

    [System.Windows.Forms.SendKeys]::SendWait('{TAB}')
    Require-WebFocus 'tab-input-to-button' 'button'
    try { Invoke-UiAccessibilityProbe 'button' }
    catch { $uiaProblems += $_.Exception.Message; Capture 'uia-button-failed.png' }

    [System.Windows.Forms.SendKeys]::SendWait('+{TAB}')
    Require-WebFocus 'shift-tab-button-to-input' 'input'
    [System.Windows.Forms.SendKeys]::SendWait('+{TAB}')
    $backwardExit = Test-TabBoundary 'backward'
    if ($backwardExit) {
      [System.Windows.Forms.SendKeys]::SendWait('{F6}')
      Require-WebFocus 'f6-entry-after-backward' 'input'
      Require-State 'keyboard entry' 1
      if ([Stage0Ui]::NativeEditorHasKeyboard($h)) { throw 'F6 did not transfer Win32 focus' }
    } else { Click 500 254 }
    Require-WebFocus 'start-forward-exit' 'input'
    [System.Windows.Forms.SendKeys]::SendWait('{TAB}')
    Require-WebFocus 'last-before-forward-exit' 'button'
    [System.Windows.Forms.SendKeys]::SendWait('{TAB}')
    $forwardExit = Test-TabBoundary 'forward'
    if ($forwardExit) {
      [System.Windows.Forms.SendKeys]::SendWait('{F6}')
      Require-WebFocus 'f6-entry-after-forward' 'input'
      Require-State 'keyboard entry' 2
      if ([Stage0Ui]::NativeEditorHasKeyboard($h)) { throw 'F6 did not transfer Win32 focus' }
    } else { Click 500 254 }
    # Native menu occupies the child pane's screen area when open.
    $hidden = Count-State 'hidden'
    Click 359 18
    Require-State 'hidden' ($hidden+1)
    Capture '03-menu-hides-child.png'
    Write-Output ("Keyboard focus before native menu Escape: " + [Stage0Ui]::DescribeFocus($h))
    $visible = Count-State 'visible'
    [System.Windows.Forms.SendKeys]::SendWait('{ESC}')
    Require-State 'visible' ($visible+1)
    Capture '04-menu-closed.png'
    $hidden = Count-State 'hidden'
    Click 318 54
    Require-State 'hidden' ($hidden+1)
    $activeTitle = [Stage0Ui]::Title($h)
    if ($activeTitle -notmatch '^Index\.php') {
      throw "Expected native PHP to be active, got $activeTitle"
    }
    Capture '05-php-hides-child.png'
    Click 360 133
    [System.Windows.Forms.SendKeys]::SendWait('^{END}')
    Write-ClipboardText ' // unsaved native probe'
    Require-DirtyPhpTitle 'before-cycles'
    $beforeNative = Require-FocusedText 'unsaved native probe' 'native-before-cycles' -ReturnValue
    if (!$beforeNative.Contains('<?php echo 42;')) { throw 'Synthetic PHP header must remain in the edited buffer' }
    $entries = Count-State 'keyboard entry'
    $visBeforeHiddenF6 = Count-State 'visible'
    [System.Windows.Forms.SendKeys]::SendWait('{F6}')
    Start-Sleep -Milliseconds 400
    if ((Count-State 'keyboard entry') -ne $entries -or (Count-State 'visible') -ne $visBeforeHiddenF6 -or
        ![Stage0Ui]::NativeEditorHasKeyboard($h)) { throw 'F6 acted on a hidden Trobsidian panel' }
    Require-FocusedText $beforeNative 'f6-with-hidden-panel' -Exact
    Write-Output 'F6 retained native focus and exact dirty PHP when Trobsidian was hidden.'

    [System.Windows.Forms.SendKeys]::SendWait('{RIGHT}')
    $visible = Count-State 'visible'
    Click 359 18
    Click 379 51
    Require-State 'visible' ($visible+1)
    if ((Count-State 'created') -ne 1) { throw 'Switching panes unexpectedly rebuilt the child instance' }
    Require-PaintedSurface '06-returns-to-child.png'
    Click 500 254
    Require-FocusedText 'Проверка панели' 'embedded-return' -Exact
    Require-IsolatedShortcut 'ctrl-s' '^s'
    Require-IsolatedShortcut 'ctrl-w' '^w'
    if ($env:TROB_TEST_LAYOUTS -eq 'true') { Invoke-PhysicalLayoutProbe 'Проверка панели' }

    Invoke-ResizeProbe 760 560
    Click 500 254
    Require-FocusedText 'Проверка панели' 'embedded-resized' -Exact
    $initialCreated = Count-State 'created'
    $initialClosed = Count-State 'closed'
    $initialServed = Count-State 'served embedded HTML'
    for ($cycle=1; $cycle -le 30; $cycle++) {
      Click 558 54
      Require-State 'closed' ($initialClosed + $cycle)
      Click 359 18
      Click 379 51
      Require-State 'created' ($initialCreated + $cycle)
      Require-State 'served embedded HTML' ($initialServed + $cycle)
      $image = 'cycle-{0:00}.png' -f $cycle
      Require-PaintedSurface $image
      if ($cycle -notin 1,15,30) { Remove-Item -LiteralPath (Join-Path $out $image) }
    }
    if ((Count-State 'created') -ne ($initialCreated + 30) -or
        (Count-State 'closed') -ne ($initialClosed + 30)) {
      throw 'Expected exactly one child instance per close/reopen cycle'
    }
    $hidden = Count-State 'hidden'
    Click 318 54
    Require-State 'hidden' ($hidden+1)
    Require-DirtyPhpTitle 'after-cycles'
    Click 360 133
    Require-FocusedText $beforeNative 'native-after-cycles' -Exact
    Capture '07-native-unsaved-after-cycles.png'
    Write-Output 'Thirty close/reopen cycles painted one page each; unsaved native text survived.'

    Require-FixtureUnchanged
    Write-Output 'Native menu and PHP switch hid the local child; switching back reused one instance.'
    if (!$forwardExit -or !$backwardExit -or (Count-State 'keyboard exit forward') -ne 1 -or
        (Count-State 'keyboard exit backward') -ne 1) {
      throw "Expected one controller keyboard exit each way and native TrorPad focus: forward=$forwardExit backward=$backwardExit"
    }
    if ($auditEnabled) {
      Assert-StartupAudit $audit $runtimeBlock
      if ($runtimeBlock) {
        Write-Output 'Runtime deny test: blocked outbound attempts recorded, with no allowed outbound non-loopback flow observed at startup.'
      } else {
        Write-Output 'Calibrated startup trace: no outbound non-loopback event seen for the observed WebView Runtime process tree.'
      }
    }
    if ($uiaProblems.Count) { throw ('Accessibility probe: ' + ($uiaProblems -join '; ')) }
  } finally { if (Test-Path (Join-Path $out 'app-stderr.txt')) { Get-Content (Join-Path $out 'app-stderr.txt') }; if (!$app.HasExited) { Stop-Process -Id $app.Id -ErrorAction SilentlyContinue } }
} finally {
  try { if ($auditBackup) { Restore-StartupAudit $auditBackup } }
  finally {
    try { if ($runtimeBlockGroup) { Remove-RuntimeOutboundBlock $runtimeBlockGroup } }
    finally { Stop-Transcript }
  }
}
