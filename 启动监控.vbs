' 同 Start-Silent.vbs（中文文件名入口）
Option Explicit
Dim sh, fso, here, target
Set fso = CreateObject("Scripting.FileSystemObject")
Set sh  = CreateObject("WScript.Shell")
here = fso.GetParentFolderName(WScript.ScriptFullName)
target = here & "\Start-Silent.vbs"
If Not fso.FileExists(target) Then
  MsgBox "缺少 Start-Silent.vbs", vbCritical, "ddl-request-watcher"
  WScript.Quit 1
End If
sh.Run "wscript.exe //B //Nologo """ & target & """", 0, False
