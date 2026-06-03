# Screen Eyes - Installer
# Creates Start Menu and Desktop shortcuts with the Screen Eyes icon.
# Run this once after downloading the repo.

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$WshShell = New-Object -ComObject WScript.Shell
$IconPath = Join-Path $ScriptDir 'ScreenEyes.ico'
$Ps1Path  = Join-Path $ScriptDir 'ScreenEyes.ps1'

# Start Menu shortcut
$StartMenu = Join-Path ([Environment]::GetFolderPath('StartMenu')) 'Programs\Screen Eyes.lnk'
$Shortcut = $WshShell.CreateShortcut($StartMenu)
$Shortcut.TargetPath = 'powershell.exe'
$Shortcut.Arguments = "-WindowStyle Hidden -NoProfile -ExecutionPolicy Bypass -STA -File `"$Ps1Path`""
$Shortcut.WorkingDirectory = $ScriptDir
$Shortcut.IconLocation = "$IconPath,0"
$Shortcut.Description = 'Screen Eyes - Blue light filter for Windows'
$Shortcut.Save()
Write-Host "Start Menu: $StartMenu"

# Desktop shortcut
$Desktop = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Screen Eyes.lnk'
$Shortcut2 = $WshShell.CreateShortcut($Desktop)
$Shortcut2.TargetPath = 'powershell.exe'
$Shortcut2.Arguments = "-WindowStyle Hidden -NoProfile -ExecutionPolicy Bypass -STA -File `"$Ps1Path`""
$Shortcut2.WorkingDirectory = $ScriptDir
$Shortcut2.IconLocation = "$IconPath,0"
$Shortcut2.Description = 'Screen Eyes - Blue light filter for Windows'
$Shortcut2.Save()
Write-Host "Desktop:    $Desktop"

Write-Host ''
Write-Host 'Done. You can now launch Screen Eyes from the Start Menu or Desktop.'
Write-Host 'Tip: right-click either shortcut and choose "Pin to taskbar" for one-click access.'