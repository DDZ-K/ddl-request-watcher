' ============================================================================
' 双击启动：DDL Request 监控（完全隐藏窗口）
' 防多开；不弹窗。状态看 Status-Watcher.ps1 或 watch_log.txt
' 不写入开机启动（要用服务请运行 安装服务.bat）
' ============================================================================
Option Explicit

Dim fso, sh, scriptDir, ps1, cmd
Set fso = CreateObject("Scripting.FileSystemObject")
Set sh  = CreateObject("WScript.Shell")

scriptDir = fso.GetParentFolderName(WScript.ScriptFullName)
ps1 = scriptDir & "\Watch-DDL-Request.ps1"

If Not fso.FileExists(ps1) Then
  MsgBox "找不到主脚本:" & vbCrLf & ps1, vbCritical, "ddl-request-watcher"
  WScript.Quit 1
End If

If IsWatcherRunning() Then
  WScript.Quit 0
End If

cmd = "powershell.exe -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass " & _
      "-WindowStyle Hidden -File """ & ps1 & """"

sh.CurrentDirectory = scriptDir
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
