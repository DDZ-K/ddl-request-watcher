
function Normalize-FsPath {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $Path }
    $p = $Path.Trim().Trim('"')
    $bs = [string][char]92
    $p = $p.Replace('/', $bs)
    if ($p.Length -ge 2 -and $p[0] -eq [char]92 -and $p[1] -ne [char]92) {
        $p = $bs + $p
    }
    if ($p.StartsWith($bs + $bs)) {
        $serverAndRest = $p.Substring(2)
        while ($serverAndRest.Contains($bs + $bs)) {
            $serverAndRest = $serverAndRest.Replace($bs + $bs, $bs)
        }
        $p = $bs + $bs + $serverAndRest.TrimEnd([char]92)
        return $p
    }
    try { return [System.IO.Path]::GetFullPath($p) } catch { return $p }
}
$cases = @(
  '\10.179.248.16\alr\logfiles\DirectDataLink_Underfill\XML_Sorted\Line_192',
  '\10.179.248.16\alr\logfiles\Line_192',
  '//10.179.248.16/alr/logfiles/Line_192',
  'C:/VI/VIxml',
  'Y:\logfiles\Line_192'
)
# careful with PS strings - build with char
$bs=[string][char]92
$c1 = $bs+$bs+'10.179.248.16'+$bs+'alr'+$bs+'logfiles'+$bs+'Line_192'
$c2 = $bs+'10.179.248.16'+$bs+'alr'+$bs+'Line_192'
$c3 = '//10.179.248.16/alr/logfiles/Line_192'
$c4 = 'C:/VI/VIxml'
foreach($c in @($c1,$c2,$c3,$c4)){
  $r = Normalize-FsPath $c
  Write-Host ("IN=[$c] OUT=[$r] startsUNC=$($r.StartsWith($bs+$bs))")
}
