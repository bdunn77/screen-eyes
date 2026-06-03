<#
.SYNOPSIS
    Screen Eyes - Windows blue-light filter using the built-in gamma-ramp API.
.DESCRIPTION
    A lightweight system-tray app that reduces blue-light emission by adjusting
    the display gamma ramp. No installers, drivers, or external dependencies.

    Features:
      - 7 filter modes from gentle warmth to strict night red (0% blue)
      - Dr. Jack Kruse auto-schedule — screen warmth follows time of day
      - Ctrl+Alt+R emergency reset restores normal colors instantly
      - Settings persist between sessions (%APPDATA%\Screen Eyes\settings.json)
      - Multi-monitor support
      - Self-elevates to administrator (required for gamma ramp access)
#>
[CmdletBinding()] param()

# Shared named mutex. A pre-elevation check prevents duplicate launches from
# showing an unnecessary UAC prompt; the real owner is acquired after elevation.
$script:MutexName = 'Global\ScreenEyes_{D3E8B2A1-5F4C-4B9A-8E7D-1F2A3B4C5D6E}'

function Exit-IfAlreadyRunning {
    try {
        $existing = [System.Threading.Mutex]::OpenExisting($script:MutexName)
        if ($existing) { $existing.Dispose() }
        try {
            $ws = New-Object -ComObject WScript.Shell
            $null = $ws.Popup("Screen Eyes is already running.`r`nCheck your system tray for the icon.", 4, 'Screen Eyes', 64)
        } catch {}
        exit 0
    } catch [System.Threading.WaitHandleCannotBeOpenedException] {
        # No existing instance — continue startup.
    } catch {
        # If the check cannot be performed, continue and let Ensure-SingleInstance handle it later.
    }
}

Exit-IfAlreadyRunning


# ============================================================
# AUTO-ELEVATE
# ============================================================
$IsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $IsAdmin -and $PSCommandPath) {
    Start-Process powershell -WindowStyle Hidden `
        -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-STA','-File',"`"$PSCommandPath`"" `
        -Verb RunAs
    exit
}
# Re-check STA (PowerShell ISE etc may not be STA, which is required for WinForms)
try {
    if ([System.Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA' -and $PSCommandPath) {
        Start-Process powershell -WindowStyle Hidden `
            -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-STA','-File',"`"$PSCommandPath`"" `
            -Verb RunAs
        exit
    }
} catch {}

# ============================================================
# NATIVE API BINDINGS
# ============================================================
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class NativeGdi {
    [DllImport("user32.dll")] public static extern IntPtr GetDC(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern int ReleaseDC(IntPtr hWnd, IntPtr hDC);
    [DllImport("user32.dll")] public static extern IntPtr GetDesktopWindow();
    [DllImport("user32.dll")] public static extern short GetAsyncKeyState(int vKey);
    [DllImport("gdi32.dll")] [return:MarshalAs(UnmanagedType.Bool)]
    public static extern bool SetDeviceGammaRamp(IntPtr hDC, UInt16[] ramp);
    [DllImport("gdi32.dll")] [return:MarshalAs(UnmanagedType.Bool)]
    public static extern bool GetDeviceGammaRamp(IntPtr hDC, UInt16[] ramp);
    [DllImport("gdi32.dll")]
    public static extern IntPtr CreateDC(string lpszDriver, string lpszDevice,
        string lpszOutput, IntPtr lpInitData);
    [DllImport("gdi32.dll")] [return:MarshalAs(UnmanagedType.Bool)]
    public static extern bool DeleteDC(IntPtr hDC);
}
'@

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# ============================================================
# SCRIPT-RELATIVE PATHS
# ============================================================
$ScriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $PSCommandPath }
$IconPath  = Join-Path $ScriptDir 'ScreenEyes.ico'

# ============================================================
# ENSURE WIDE GAMMA RANGE (fix for NVIDIA/Intel — see README)
# ============================================================
$script:RebootNeeded = $false
function Ensure-GammaRange {
    $key = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ICM'
    try {
        $cur = (Get-ItemProperty -Path $key -Name 'GdiICMGammaRange' -ErrorAction SilentlyContinue).GdiICMGammaRange
        if ($cur -ne 256) {
            if (-not (Test-Path $key)) { New-Item -Path $key -Force | Out-Null }
            New-ItemProperty -Path $key -Name 'GdiICMGammaRange' -PropertyType DWord -Value 256 -Force | Out-Null
            $script:RebootNeeded = $true
        }
    } catch {
        # auto-elevation handles admin rights
    }
}
Ensure-GammaRange

# ============================================================
# SETTINGS PERSISTENCE
# ============================================================
$SettingsDir  = Join-Path $env:APPDATA 'Screen Eyes'
$SettingsPath = Join-Path $SettingsDir 'settings.json'
if (-not (Test-Path $SettingsDir)) {
    New-Item -ItemType Directory -Path $SettingsDir -Force | Out-Null
}

function Save-Cfg {
    @{ mode = $script:CurMode; schedule = $script:SchedOn } |
        ConvertTo-Json | Set-Content $SettingsPath -Encoding UTF8
}

function Load-Cfg {
    if (Test-Path $SettingsPath) {
        try {
            $j = Get-Content $SettingsPath -Raw | ConvertFrom-Json
            if ($j.mode -and $script:Md[$j.mode]) { $script:CurMode = $j.mode }
            if ($null -ne $j.schedule) { $script:SchedOn = [bool]$j.schedule }
        } catch {
        # corrupt settings file — use defaults
    }
    }
}

# ============================================================
# MODE DEFINITIONS
# ============================================================
# Each entry: R, G, B = channel multipliers (1.0 = full), Br = brightness, D = description
$script:Md = [ordered]@{
    'Default / Reset'              = @{ R=1.00; G=1.00; B=1.00; Br=1.00; D='Normal screen. Turn filter off.' }
    'Gentle Warm'                  = @{ R=1.00; G=0.90; B=0.70; Br=0.98; D='Soft warm tone for daytime comfort.' }
    "Dr. Jack Kruse - Day Warm"    = @{ R=1.00; G=0.82; B=0.45; Br=0.92; D='Daytime: warmer, still readable.' }
    'Sunset Amber'                 = @{ R=1.00; G=0.70; B=0.28; Br=0.88; D='Amber for late afternoon/evening.' }
    'Deep Red'                     = @{ R=1.00; G=0.35; B=0.04; Br=0.72; D='Strong red tone for night.' }
    "Dr. Jack Kruse - Evening Red" = @{ R=1.00; G=0.30; B=0.02; Br=0.65; D='Strict evening: almost no blue.' }
    "Dr. Jack Kruse - Night Red"   = @{ R=0.85; G=0.12; B=0.00; Br=0.50; D='Strict night: blue channel is zero.' }
}

# Auto-schedule time slots (24-hour)
$script:Ks = @(
    @{ From='06:00'; To='07:59'; Mode='Gentle Warm' }
    @{ From='08:00'; To='16:59'; Mode="Dr. Jack Kruse - Day Warm" }
    @{ From='17:00'; To='19:59'; Mode='Sunset Amber' }
    @{ From='20:00'; To='21:59'; Mode="Dr. Jack Kruse - Evening Red" }
    @{ From='22:00'; To='05:59'; Mode="Dr. Jack Kruse - Night Red" }
)

# State variables
$script:CurMode        = 'Gentle Warm'
$script:SchedOn        = $false
$script:ManualOverride = $false
$script:Closing        = $false
$script:TrayIcon   = $null
$script:CtxMenu    = $null
$script:SchedTimer = $null
$script:HkTimer    = $null
$script:HkWasDown  = $false

# ============================================================
# GAMMA RAMP CORE
# ============================================================

function Make-Ramp([double]$R, [double]$G, [double]$B, [double]$Br) {
    <#
    .SYNOPSIS
        Build a 768-element UInt16 gamma ramp (256 per R/G/B channel, 0-65535).
        Each channel = identity_curve * multiplier * brightness, clamped to [0,65535].
    #>
    $ramp = New-Object UInt16[] 768
    for ($i = 0; $i -lt 256; $i++) {
        $v     = $i / 255.0
        $ramp[$i]     = [UInt16][Math]::Round([Math]::Min(65535, [Math]::Max(0, 65535 * $v * $R * $Br)))
        $ramp[$i+256] = [UInt16][Math]::Round([Math]::Min(65535, [Math]::Max(0, 65535 * $v * $G * $Br)))
        $ramp[$i+512] = [UInt16][Math]::Round([Math]::Min(65535, [Math]::Max(0, 65535 * $v * $B * $Br)))
    }
    return ,$ramp   # comma prevents array unrolling
}

function Apply-RampToMonitor([string]$DeviceName, [UInt16[]]$Ramp) {
    <#
    .SYNOPSIS
        Apply a gamma ramp to a single monitor via its DISPLAY device name.
    #>
    $dc = [IntPtr]::Zero
    $releaseHwnd = [IntPtr]::Zero

    if ($DeviceName) {
        $dc = [NativeGdi]::CreateDC("DISPLAY", $DeviceName, $null, [IntPtr]::Zero)
    } else {
        $releaseHwnd = [NativeGdi]::GetDesktopWindow()
        $dc = [NativeGdi]::GetDC($releaseHwnd)
        if ($dc -eq [IntPtr]::Zero) {
            $releaseHwnd = [IntPtr]::Zero
            $dc = [NativeGdi]::GetDC([IntPtr]::Zero)
        }
    }

    if ($dc -eq [IntPtr]::Zero) { return $false }

    try {
        return [NativeGdi]::SetDeviceGammaRamp($dc, $Ramp)
    } finally {
        if ($DeviceName) {
            [NativeGdi]::DeleteDC($dc) | Out-Null
        } else {
            [NativeGdi]::ReleaseDC($releaseHwnd, $dc) | Out-Null
        }
    }
}

function Apply-Ramp([UInt16[]]$Ramp) {
    <#
    .SYNOPSIS
        Apply a gamma ramp to all detected monitors.
    #>
    $anyOk = $false

    # 1. Primary display (covers single-monitor and most multi-monitor setups)
    if (Apply-RampToMonitor $null $Ramp) { $anyOk = $true }

    # 2. Secondary monitors — enumerate via DISPLAY device names
    for ($i = 1; $i -le 9; $i++) {
        $dev = "\\.\DISPLAY$i"
        $dc = [NativeGdi]::CreateDC("DISPLAY", $dev, $null, [IntPtr]::Zero)
        if ($dc -ne [IntPtr]::Zero) {
            [NativeGdi]::DeleteDC($dc) | Out-Null
            if (Apply-RampToMonitor $dev $Ramp) { $anyOk = $true }
        }
    }

    # 3. If primary failed, try NULL handle fallback
    if (-not $anyOk) {
        $dc2 = [NativeGdi]::GetDC([IntPtr]::Zero)
        if ($dc2 -ne [IntPtr]::Zero) {
            $anyOk = [NativeGdi]::SetDeviceGammaRamp($dc2, $Ramp)
            [NativeGdi]::ReleaseDC([IntPtr]::Zero, $dc2) | Out-Null
        }
    }
    return $anyOk
}

# ============================================================
# MODE MANAGEMENT
# ============================================================

function Set-Mode([string]$Name, [switch]$Manual) {
    if (-not $script:Md[$Name]) { return }
    $m   = $script:Md[$Name]
    $ramp = Make-Ramp $m.R $m.G $m.B $m.Br
    $ok   = Apply-Ramp $ramp

    if ($ok) {
        $script:CurMode = $Name
        # Manual override pauses auto-schedule so selection sticks
        if ($Manual -and $script:SchedOn) {
            $script:SchedOn = $false
            if ($script:SchedTimer) { $script:SchedTimer.Stop() }
            if ($script:TrayIcon) {
                $script:TrayIcon.BalloonTipTitle = 'Screen Eyes'
                $script:TrayIcon.BalloonTipText  = 'Auto-Schedule paused (manual override). Re-enable from the tray menu.'
                try { $script:TrayIcon.ShowBalloonTip(3000) } catch {}
            }
        }
        if ($Manual) { $script:ManualOverride = $true }
        Save-Cfg
        if ($script:TrayIcon) { $script:TrayIcon.Text = "Screen Eyes: $Name" }
        Update-MenuChecks
    } else {
        Show-GammaError
    }
}

function Reset-Screen([switch]$Manual, [switch]$Persist) {
    $ramp = Make-Ramp 1.0 1.0 1.0 1.0
    Apply-Ramp $ramp | Out-Null
    $script:CurMode = 'Default / Reset'

    if ($Manual -and $script:SchedOn) {
        $script:SchedOn = $false
        if ($script:SchedTimer) { $script:SchedTimer.Stop() }
        if ($script:TrayIcon) {
            $script:TrayIcon.BalloonTipTitle = 'Screen Eyes'
            $script:TrayIcon.BalloonTipText  = 'Auto-Schedule paused (manual reset). Re-enable from the tray menu.'
            try { $script:TrayIcon.ShowBalloonTip(3000) } catch {}
        }
    }
    if ($Manual) { $script:ManualOverride = $true }

    if ($Persist -or $Manual) { Save-Cfg }
    if ($script:TrayIcon) { $script:TrayIcon.Text = 'Screen Eyes: Reset' }
    Update-MenuChecks
}

function Show-GammaError {
    $gpu = try { (Get-WmiObject Win32_VideoController | Select-Object -First 1).Name } catch { 'Unknown' }
    $rebootLine = if ($script:RebootNeeded) {
        "*** A RESTART IS REQUIRED ***`r`n" +
        "Screen Eyes just enabled wide gamma support. Please RESTART your PC,`r`nthen this mode will work.`r`n`r`n"
    } else { '' }
    $msg = @"
${rebootLine}Could not apply this filter mode.

GPU detected: $gpu

Common fixes:
1. RESTART if you haven't since installing Screen Eyes.
2. Close NVIDIA Control Panel / AMD Adrenalin / Intel Graphics Command Center.
3. NVIDIA: set "Other applications control colour" in desktop colour settings.
4. Re-launch as Administrator.
5. Remote-desktop or virtual displays may not support gamma ramps.

Press Ctrl+Alt+R to reset your screen to normal.
"@
    [System.Windows.Forms.MessageBox]::Show($msg, 'Screen Eyes - Gamma Error', 'OK', 'Warning') | Out-Null
}

# ============================================================
# AUTO-SCHEDULE (Dr. Jack Kruse)
# ============================================================

function Get-KruseMode {
    $now = (Get-Date).ToString('HH:mm')
    foreach ($slot in $script:Ks) {
        if ($slot.From -le $slot.To) {
            if ($now -ge $slot.From -and $now -le $slot.To) { return $slot.Mode }
        } else {
            if ($now -ge $slot.From -or $now -le $slot.To) { return $slot.Mode }
        }
    }
    return 'Gentle Warm'
}

function Tick-Schedule {
    if ($script:SchedOn -and -not $script:Closing -and -not $script:ManualOverride) {
        $target = Get-KruseMode
        if ($target -ne $script:CurMode) { Set-Mode $target }
    }
}

# ============================================================
# TRAY MENU
# ============================================================

function Update-MenuChecks {
    if (-not $script:CtxMenu) { return }
    foreach ($item in $script:CtxMenu.Items) {
        if ($item -is [System.Windows.Forms.ToolStripMenuItem]) {
            if ($item.Tag -eq 'SCHEDULE') {
                $item.Checked = $script:SchedOn
            } elseif ($item.Tag) {
                $item.Checked = ($item.Tag -eq $script:CurMode)
            }
        }
    }
}

function Build-Menu {
    $menu = New-Object System.Windows.Forms.ContextMenuStrip

    # Header
    $head = $menu.Items.Add('--- Filter Mode ---')
    $head.Enabled = $false

    # Mode items
    foreach ($key in $script:Md.Keys) {
        $m     = $script:Md[$key]
        $label = if ($m.D) { "$key  ($($m.D))" } else { $key }
        $mi    = New-Object System.Windows.Forms.ToolStripMenuItem($label)
        $mi.Tag = $key
        $mi.Add_Click({ param($sender, $e) Set-Mode $sender.Tag -Manual })
        $menu.Items.Add($mi) | Out-Null
    }

    $menu.Items.Add('-') | Out-Null

    # Auto-schedule toggle
    $schedItem = New-Object System.Windows.Forms.ToolStripMenuItem("Dr. Jack Kruse Auto-Schedule")
    $schedItem.Tag = 'SCHEDULE'
    $schedItem.Checked = $script:SchedOn
    $schedItem.Add_Click({
        param($sender, $e)
        $script:SchedOn = -not $script:SchedOn
        $sender.Checked = $script:SchedOn
        Save-Cfg
        if ($script:SchedOn) {
            $script:ManualOverride = $false
            if ($script:SchedTimer) { $script:SchedTimer.Start() }
            Tick-Schedule
        } else {
            if ($script:SchedTimer) { $script:SchedTimer.Stop() }
        }
    })
    $menu.Items.Add($schedItem) | Out-Null

    $menu.Items.Add('-') | Out-Null

    # Reset
    $resetItem = New-Object System.Windows.Forms.ToolStripMenuItem('Reset to Default  (Ctrl+Alt+R)')
    $resetItem.Add_Click({ param($sender, $e) Reset-Screen -Manual -Persist })
    $menu.Items.Add($resetItem) | Out-Null

    $menu.Items.Add('-') | Out-Null

    # Exit
    $exitItem = New-Object System.Windows.Forms.ToolStripMenuItem('Exit Screen Eyes')
    $exitItem.Add_Click({
        param($sender, $e)
        $script:Closing = $true
        Reset-Screen
        if ($script:SchedTimer) { $script:SchedTimer.Stop() }
        if ($script:HkTimer)    { $script:HkTimer.Stop() }
        Release-Mutex
        if ($script:TrayIcon)   { $script:TrayIcon.Visible = $false }
        [System.Windows.Forms.Application]::Exit()
    })
    $menu.Items.Add($exitItem) | Out-Null

    $script:CtxMenu = $menu
    return $menu
}

# ============================================================
# CTRL+ALT+R HOTKEY (300 ms polling)
# ============================================================

function Enable-Hotkey {
    $timer = New-Object System.Windows.Forms.Timer
    $timer.Interval = 200
    $timer.Add_Tick({
        if ($script:Closing) { return }

        # Ctrl+Alt+R emergency reset. Use the native Windows key-state API;
        # WinForms does not provide a reliable global hotkey state method.
        $ctrlDown = (([int][NativeGdi]::GetAsyncKeyState([int][System.Windows.Forms.Keys]::ControlKey) -band 0x8000) -ne 0)
        $altDown  = (([int][NativeGdi]::GetAsyncKeyState([int][System.Windows.Forms.Keys]::Menu)       -band 0x8000) -ne 0)
        $rDown    = (([int][NativeGdi]::GetAsyncKeyState([int][System.Windows.Forms.Keys]::R)          -band 0x8000) -ne 0)
        $down     = ($ctrlDown -and $altDown -and $rDown)

        # Debounce so holding the keys only resets once.
        if ($down -and -not $script:HkWasDown) {
            Reset-Screen -Manual -Persist
        }
        $script:HkWasDown = $down
    })
    $timer.Start()
    $script:HkTimer = $timer
}

# ============================================================
# SINGLE-INSTANCE MUTEX
# ============================================================
$script:AppMutex = $null

function Ensure-SingleInstance {
    try {
        $created = $false
        $m = [System.Threading.Mutex]::new($true, $script:MutexName, [ref]$created)
        if (-not $created) {
            $null = [System.Windows.Forms.MessageBox]::Show(
                "Screen Eyes is already running.`r`nCheck your system tray for the icon.",
                'Screen Eyes', 'OK', 'Information')
            exit 0
        }
        $script:AppMutex = $m
    } catch {}
}

function Release-Mutex {
    if ($script:AppMutex) {
        try {
            $script:AppMutex.ReleaseMutex()
            $script:AppMutex.Dispose()
            $script:AppMutex = $null
        } catch {}
    }
}

# ============================================================
# MAIN ENTRY POINT
# ============================================================

# Enforce single-instance (only one copy at a time)
Ensure-SingleInstance

# Load saved settings
Load-Cfg


# Create tray icon
$tray = New-Object System.Windows.Forms.NotifyIcon
if (Test-Path $IconPath) {
    try { $tray.Icon = [System.Drawing.Icon]::new($IconPath) } catch {
        $tray.Icon = [System.Drawing.SystemIcons]::Information
    }
} else {
    $tray.Icon = [System.Drawing.SystemIcons]::Information
}
$tray.Text               = "Screen Eyes: $($script:CurMode)"
$tray.Visible            = $true
$tray.ContextMenuStrip   = Build-Menu
$script:TrayIcon         = $tray

# Show reboot notice if gamma range was just enabled
if ($script:RebootNeeded) {
    [System.Windows.Forms.MessageBox]::Show(
        "Screen Eyes just enabled strong blue-light filtering in Windows.`r`n`r`n" +
        "Please RESTART your computer (or sign out and back in).`r`n`r`n" +
        "After that, ALL filter modes will work. Until you restart, only mild modes may apply.",
        'Screen Eyes - Restart Required', 'OK', 'Information') | Out-Null
}

# Apply mode on startup
Set-Mode $script:CurMode

# Register Ctrl+Alt+R emergency reset
Enable-Hotkey

# Schedule timer (60-second intervals)
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 60000
$timer.Add_Tick({ Tick-Schedule })
$script:SchedTimer = $timer
if ($script:SchedOn) { $timer.Start() }

# Clean up on PowerShell exit
$null = Register-EngineEvent -SourceIdentifier PowerShell.Exiting -Action {
    Release-Mutex
    # Build a TRUE identity ramp: three independent 256-entry channels (R,G,B).
    # i * 257 maps 0..255 exactly onto 0..65535 (255 * 257 = 65535).
    $ramp = New-Object UInt16[] 768
    for ($i = 0; $i -lt 256; $i++) {
        $val = [UInt16][Math]::Min(65535, $i * 257)
        $ramp[$i]       = $val
        $ramp[$i + 256] = $val
        $ramp[$i + 512] = $val
    }
    # Restore primary display
    $dc = [NativeGdi]::GetDC([IntPtr]::Zero)
    if ($dc -ne [IntPtr]::Zero) {
        [NativeGdi]::SetDeviceGammaRamp($dc, $ramp) | Out-Null
        [NativeGdi]::ReleaseDC([IntPtr]::Zero, $dc) | Out-Null
    }
    # Restore every secondary monitor too
    for ($d = 1; $d -le 9; $d++) {
        $dev = "\\.\DISPLAY$d"
        $mdc = [NativeGdi]::CreateDC('DISPLAY', $dev, $null, [IntPtr]::Zero)
        if ($mdc -ne [IntPtr]::Zero) {
            [NativeGdi]::SetDeviceGammaRamp($mdc, $ramp) | Out-Null
            [NativeGdi]::DeleteDC($mdc) | Out-Null
        }
    }
}

# Enter Windows message loop (blocks until exit)
[System.Windows.Forms.Application]::Run()
