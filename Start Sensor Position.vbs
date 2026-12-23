Option Explicit

Dim fso, scriptDir, ps1Path, shell, cmd
Set fso = CreateObject("Scripting.FileSystemObject")
scriptDir = fso.GetParentFolderName(WScript.ScriptFullName)
ps1Path = fso.BuildPath(scriptDir, "SensorPosition.ps1")

Set shell = CreateObject("WScript.Shell")
cmd = "powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File """ & ps1Path & """"
shell.Run cmd, 0, False
