$e=$null;$t=$null
$path = Join-Path $PSScriptRoot '..\Watch-DDL-Request.ps1'
[void][System.Management.Automation.Language.Parser]::ParseFile($path,[ref]$t,[ref]$e)
if($e -and $e.Count){$e|%{$_.ToString()}; exit 1}
'PARSE_OK'
$path2 = Join-Path $PSScriptRoot '..\service\Watch-DDL-Request-Service.ps1'
[void][System.Management.Automation.Language.Parser]::ParseFile($path2,[ref]$t,[ref]$e)
if($e -and $e.Count){$e|%{$_.ToString()}; exit 1}
'WRAP_OK'
$path3 = Join-Path $PSScriptRoot '..\scripts\Status.ps1'
[void][System.Management.Automation.Language.Parser]::ParseFile($path3,[ref]$t,[ref]$e)
if($e -and $e.Count){$e|%{$_.ToString()}; exit 1}
'STATUS_OK'
