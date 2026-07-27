' Silent start (no console window). For Task Scheduler only.
' Status: scripts\Status.ps1 or watch_log.txt
Option Explicit

Dim fso, sh, root, ps1, cmd
Set fso = CreateObject("Scripting.FileSystemObject")
Set sh  = CreateObject("WScript.Shell")

root = fso.GetParentFolderName(fso.GetParentFolderName(WScript.ScriptFullName))
ps1 = root & "\Watch-DDL-Request.ps1"

If Not fso.FileExists(ps1) Then
  MsgBox "Missing main script:" & vbCrLf & ps1, vbCritical, "ddl-request-watcher"
  WScript.Quit 1
End If

If IsWatcherRunning() Then
  WScript.Quit 0
End If

cmd = "powershell.exe -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass " & _
      "-WindowStyle Hidden -File """ & ps1 & """"

sh.CurrentDirectory = root
sh.Run cmd, 0, False
WScript.Quit 0

Function IsWatcherRunning()
  On Error Resume Next
  Dim wmi, procs, p, cl
  IsWatcherRunning = False
  Set wmi = GetObject("winmgmts:\\.\root\cimv2")
  Set procs = wmi.ExecQuery( _
    "SELECT ProcessId, CommandLine FROM Win32_Process " & _
    "WHERE Name = 'powershell.exe' OR Name = 'pwsh.exe'")
  For Each p In procs
    cl = LCase("" & p.CommandLine)
    If InStr(cl, "watch-ddl-request.ps1") > 0 Then
      IsWatcherRunning = True
      Exit Function
    End If
  Next
End Function
