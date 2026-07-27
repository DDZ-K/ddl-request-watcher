$e=$null;$t=$null
$path = Join-Path $PSScriptRoot '..\Watch-DDL-Request.ps1'
[void][System.Management.Automation.Language.Parser]::ParseFile($path,[ref]$t,[ref]$e)
if($e -and $e.Count){$e|%{$_.ToString()}; exit 1}
'PARSE_OK'
