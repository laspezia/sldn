# firewall-test.ps1 - the node opens its own port in the Windows firewall before Windows asks about it. Test network; the rules it makes are taken away at the end.
#
# From an ordinary window it checks the silent elevation (only where Windows is set not to ask), from the one of an administrator - writing the rules directly.
param(
	[string]$Sldn = 'Z:\_OUT\sldn.exe',
	[string]$Dir = 'T:\SoldoD\gate',
	[int]$Port = 43991
)
$ErrorActionPreference = 'Stop'
$script:failed = 0
function Test-That([bool]$Ok, [string]$What) { if ($Ok) { "ok    $What" } else { $script:failed++; "FAIL  $What" } }
function Get-Rules { @(Get-NetFirewallRule -Group Soldo -ErrorAction SilentlyContinue | Where-Object DisplayName -like "Soldo sldn, port *, $Dir") }
# what the node says at the start; then it is stopped
function Get-Start([string]$Net) {
	[IO.File]::WriteAllText("$Dir\n.ini", "[node]`r`nfolder = $Dir\node`r`n[net]`r`ntestnet = 1`r`n$Net`r`n")
	$p = Start-Process "$Dir\sldn.exe" -ArgumentList '--config-file', "$Dir\n.ini", 'run' -PassThru -WindowStyle Hidden -RedirectStandardOutput "$Dir\n.out"
	try { $end = (Get-Date).AddSeconds(25); do { Start-Sleep -Milliseconds 300; $text = Get-Content "$Dir\n.out" -Encoding UTF8 -Raw } while ($text -notmatch 'answered on' -and -not $p.HasExited -and (Get-Date) -lt $end) }
	finally { if (-not $p.HasExited) { & taskkill.exe /PID $p.Id /T /F | Out-Null; $p.WaitForExit() } }
	$text
}
try {
	if (Test-Path $Dir) { Remove-Item $Dir -Recurse -Force }
	New-Item -ItemType Directory $Dir | Out-Null
	Copy-Item $Sldn "$Dir\sldn.exe"
	$rpc = $Port + 1

	$text = Get-Start "listen = 127.0.0.1:$Port`r`n[rpc]`r`nlisten = $rpc"
	Test-That ($text -notmatch 'firewall' -and @(Get-Rules).Count -eq 0) 'ports for this computer only need no rule'
	$text = Get-Start "listen = 0.0.0.0:$Port`r`n[rpc]`r`nlisten = $rpc"
	Test-That ($text -match "Port $Port is open" -and $text.IndexOf('is open for') -lt $text.IndexOf('answered on')) 'a port for others is opened, and before the node listens'
	$rules = @(Get-Rules)
	$filter = $rules | Get-NetFirewallPortFilter
	$program = $rules | Get-NetFirewallApplicationFilter
	Test-That ($rules.Count -eq 1 -and $rules[0].Action -eq 'Allow' -and $rules[0].Enabled -eq 'True' -and $filter.LocalPort -eq $Port -and $filter.Protocol -eq 'TCP' -and $program.Program -eq "$Dir\sldn.exe") 'the rule is for this program and this port only'
	$text = Get-Start "listen = 0.0.0.0:$Port`r`n[rpc]`r`nlisten = 0.0.0.0:$rpc"
	Test-That ($text -match "Port $rpc is open" -and @(Get-Rules).Count -eq 2) 'the port for wallets is opened when others may come to it, and the first rule is not written again'
	$text = Get-Start "listen = 0.0.0.0:$Port`r`n[rpc]`r`nlisten = 0.0.0.0:$rpc"
	Test-That ($text -notmatch 'firewall' -and @(Get-Rules).Count -eq 2) 'the next start has nothing to do'
	# the last one, when the program has a rule already: a program without any would make Windows open its window
	$text = Get-Start "listen = 0.0.0.0:$Port`r`nnofirewall = 1`r`n[rpc]`r`nlisten = 0.0.0.0:$($Port + 2)"
	Test-That ($text -notmatch 'is open for' -and @(Get-Rules).Count -eq 2) 'told not to write a rule, it does not'
	# the rules that Windows itself makes are found by the program as well
	$others = @(Get-NetFirewallApplicationFilter -Program "$Dir\sldn.exe" -ErrorAction SilentlyContinue)
	Test-That ($others.Count -eq 2) 'and Windows has asked nothing and added nothing of its own'
}
finally {
	if (@(Get-Rules).Count) { Start-Process powershell -Verb RunAs -WindowStyle Hidden -Wait -ArgumentList '-NoProfile', '-Command', "Get-NetFirewallRule -Group Soldo | Where-Object DisplayName -like 'Soldo sldn, port *, $Dir' | Remove-NetFirewallRule" }
	"      rules left: $(@(Get-Rules).Count)"
}
exit $script:failed
