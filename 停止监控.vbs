' 停止 DDL Request 监控（隐藏执行 Stop-Watcher.ps1）
Option Explicit
Dim fso, sh, scriptDir, ps1, cmd
Set fso = CreateObject("Scripting.FileSystemObject")
Set sh  = CreateObject("WScript.Shell")
scriptDir = fso.GetParentFolderName(WScript.ScriptFullName)
ps1 = scriptDir & "\Stop-Watcher.ps1"
If Not fso.FileExists(ps1) Then
  MsgBox "找不到 Stop-Watcher.ps1", vbCritical, "ddl-request-watcher"
  WScript.Quit 1
End If
cmd = "powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File """ & ps1 & """"
sh.Run cmd, 1, True
