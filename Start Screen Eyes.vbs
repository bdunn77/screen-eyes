' Screen Eyes - Hidden launcher (no CMD window)
' Launches the PowerShell script invisibly.
' The script re-launches itself as admin, also hidden.
Dim psPath, shell
psPath = CreateObject("Scripting.FileSystemObject").GetParentFolderName(WScript.ScriptFullName) & "\ScreenEyes.ps1"
Set shell = CreateObject("WScript.Shell")
shell.Run "powershell -NoProfile -ExecutionPolicy Bypass -STA -File """ & psPath & """", 0, False
