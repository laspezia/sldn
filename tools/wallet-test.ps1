# wallet-test.ps1 — настоящий кошелёк sldw и настоящий майнер sldm работают с узлом на Delphi: кошелёк заводится, на него добывают, он платит другому, платёж попадает в блок.
# Рядом C++-узел: он берёт у нашего цепочку, платёж доходит и до него, и в блок его кладёт он. Пробная сеть, только 127.0.0.1, своя папка на T:, кошельки — новые, на один раз.
param(
	[string]$Bin = 'Z:\_OUT',
	[string]$Dir = 'T:\SoldoD\wallet',
	[int]$Port = 43901
)
$ErrorActionPreference = 'Stop'
$script:failed = 0
$started = New-Object System.Collections.ArrayList
$rpc = "http://127.0.0.1:$($Port + 1)"

function Test-That([bool]$Ok, [string]$What) {
	if ($Ok) { "ok    $What" } else { $script:failed++; "FAIL  $What" }
}
function Wait-Until([scriptblock]$Ready, [int]$Seconds = 60) {
	$end = (Get-Date).AddSeconds($Seconds)
	while ((Get-Date) -lt $end) { try { if (& $Ready) { return $true } } catch { }; Start-Sleep -Milliseconds 200 }
	$false
}
function Start-Quiet([string]$Exe, [string[]]$List, [string]$Log, [string]$Typed = '') {
	Set-Content "$Dir\$Log.in" $Typed -Encoding ASCII
	$p = Start-Process $Exe -ArgumentList $List -PassThru -WindowStyle Hidden -WorkingDirectory $Dir -RedirectStandardInput "$Dir\$Log.in" -RedirectStandardOutput "$Dir\$Log.out" -RedirectStandardError "$Dir\$Log.err"
	$null = $p.Handle
	[void]$started.Add($p)
	$p
}
function Invoke-Node([string]$Path, [hashtable]$Body = @{}, [string]$At = $rpc) { Invoke-RestMethod "$At/$Path" -Method Post -Body ($Body | ConvertTo-Json) -TimeoutSec 10 }
function Get-Tip([string]$At = $rpc) { (Invoke-Node 'json_rpc' @{ jsonrpc = '2.0'; id = 1; method = 'getlastblockheader'; params = @{ } } $At).result.block_header }
function Invoke-Wallet([int]$At, [string]$Method, [hashtable]$Params = @{}) {
	$answer = Invoke-RestMethod "http://127.0.0.1:$At/json_rpc" -Method Post -Body (@{ jsonrpc = '2.0'; id = 1; method = $Method; params = $Params } | ConvertTo-Json -Depth 6) -TimeoutSec 60
	if ($answer.error) { throw "$Method`: $($answer.error.message)" }
	$answer.result
}
function New-Wallet([string]$Name) {
	$p = Start-Quiet "$Dir\sldw.exe" @('--testnet', "--generate-new-wallet=$Dir\$Name", '--password=p', "--daemon-address=127.0.0.1:$($Port + 1)") "$Name-new" "exit`r`n"
	[void]$p.WaitForExit(60000)
	[regex]::Match((Get-Content "$Dir\$Name-new.out" -Raw), '\bL[1-9A-HJ-NP-Za-km-z]{90,}').Value
}
function Start-Wallet([string]$Name, [int]$At) {
	$p = Start-Quiet "$Dir\sldw.exe" @('--testnet', "--wallet-file=$Dir\$Name.wallet", '--password=p', "--daemon-address=127.0.0.1:$($Port + 1)", "--rpc-bind-port=$At") $Name
	if (-not (Wait-Until { (Invoke-Wallet $At 'get_height').height -ge (Get-Tip).height } 60)) { throw "the wallet $Name does not catch up, see $Dir\$Name.out" }
	$p
}
# -Old — блоки с часами из прошлого: между ними по десять минут, и сложность остаётся ничтожной. Но кошелёк моложе их, и смотреть в них не станет
function Add-Blocks([string]$Address, [int]$Count, [switch]$Old) {
	$list = "--address=$Address", "--daemon-rpc-port=$($Port + 1)", '--threads=1', "--limit=$Count", '--scan-time=1'
	if ($Old) { $list += "--first-block-timestamp=$([Math]::Max((Get-Tip).timestamp, 1510000000) + 600)", '--block-timestamp-interval=600' }
	$height = (Get-Tip).height + $Count
	$p = Start-Quiet "$Dir\sldm.exe" $list 'sldm'
	$ok = Wait-Until { (Get-Tip).height -ge $height } 90
	if (-not $p.WaitForExit(5000)) { $p.Kill() }
	$ok
}

try {
	if (Test-Path $Dir) { Remove-Item $Dir -Recurse -Force }
	New-Item -ItemType Directory "$Dir\INI" | Out-Null
	foreach ($name in 'sldn', 'sldd', 'sldw', 'sldm') { Copy-Item "$Bin\$name.exe" $Dir }
	[IO.File]::WriteAllText("$Dir\INI\sldn.ini", "[chain]`r`nfolder=`r`n[node]`r`nfolder=$Dir\node`r`n[net]`r`ntestnet=1`r`nlisten=127.0.0.1:$Port`r`n[rpc]`r`nlisten=127.0.0.1:$($Port + 1)`r`n")
	$i = New-Object System.Diagnostics.ProcessStartInfo 'cmd.exe', "/c $Dir\sldn.exe net > $Dir\sldn.log 2>&1"
	$i.UseShellExecute = $false; $i.RedirectStandardInput = $true; $i.CreateNoWindow = $true
	$node = [System.Diagnostics.Process]::Start($i)
	[void]$started.Add($node)
	Test-That (Wait-Until { (Invoke-Node 'getheight').height -eq 1 } 20) 'the Delphi node answers wallets'

	$rich = New-Wallet 'rich'; $poor = New-Wallet 'poor'
	Test-That ($rich.Length -gt 90 -and $poor.Length -gt 90 -and $rich -ne $poor) 'two wallets are made'
	Test-That (Add-Blocks $rich 115 -Old) 'sldm mines 115 blocks to get past the fork'
	# награда зреет двенадцать блоков
	Test-That (Add-Blocks $rich 16) 'and 16 more for the first wallet'
	$a = Start-Wallet 'rich' ($Port + 2)
	Test-That (Wait-Until { (Invoke-Wallet ($Port + 2) 'getbalance').available_balance -gt 0 }) 'and it sees the coins'
	$before = Invoke-Wallet ($Port + 2) 'getbalance'
	"      available $($before.available_balance), locked $($before.locked_amount)"
	$b = Start-Wallet 'poor' ($Port + 3)

	$theirs = "http://127.0.0.1:$($Port + 11)"
	$cpp = Start-Quiet "$Dir\sldd.exe" @('--testnet', '--no-console', "--data-dir=$Dir\cpp", "--log-file=$Dir\sldd.log", '--p2p-bind-ip=127.0.0.1', "--p2p-bind-port=$($Port + 10)", "--rpc-bind-port=$($Port + 11)",
		"--add-exclusive-node=127.0.0.1:$Port", '--no-upnp') 'sldd'
	Test-That (Wait-Until { (Get-Tip $theirs).hash -eq (Get-Tip).hash }) 'a C++ node takes the whole chain'

	$paid = 1230000
	$sent = Invoke-Wallet ($Port + 2) 'transfer' @{ destinations = @(@{ amount = $paid; address = $poor }); fee = 1000; mixin = 3; unlock_time = 0; payment_id = '' }
	Test-That ($sent.tx_hash.Length -eq 64) "it pays the second one, $($sent.tx_hash)"
	Test-That ((Invoke-Node 'getinfo').tx_pool_size -eq 1) 'the payment waits in the node'
	Test-That (Wait-Until { (Invoke-Node 'getinfo' @{} $theirs).tx_pool_size -eq 1 } 20) 'and in the C++ node too'
	$height = (Get-Tip).height
	[void](Invoke-Node 'start_mining' @{ miner_address = $rich; threads_count = 1 } $theirs)
	Test-That (Wait-Until { (Get-Tip).height -gt $height }) 'the C++ node mines a block, and we take it'
	[void](Invoke-Node 'stop_mining' @{} $theirs)
	Test-That ((Invoke-Node 'getinfo').tx_pool_size -eq 0) 'the payment is in it'
	Test-That (Wait-Until { $x = Invoke-Wallet ($Port + 3) 'getbalance'; $x.available_balance + $x.locked_amount -eq $paid }) 'and the second wallet has got its money'

	$address = (Get-Tip).height
	[void](Invoke-Node 'start_mining' @{ miner_address = $poor; threads_count = 1 })
	Test-That (Wait-Until { (Get-Tip).height -ge $address + 3 }) 'the node mines by itself'
	Test-That ((Invoke-Node 'stop_mining').status -eq 'OK') 'and stops'
	Test-That (Wait-Until { (Invoke-Wallet ($Port + 3) 'getbalance').locked_amount -gt $paid }) 'the second wallet sees what was mined for it'

	Test-That (Wait-Until { (Get-Tip $theirs).hash -eq (Get-Tip).hash }) 'the C++ node agrees with all of this'
	try { [void](Invoke-Node 'stop_daemon' @{} $theirs) } catch { }
	Test-That ((Invoke-Node 'stop_daemon').status -eq 'OK') 'the Delphi node is asked to stop'
	Test-That ($node.WaitForExit(15000)) 'and it does'
	$bad = @(Select-String -Path "$Dir\sldn.log" -Pattern 'ERROR', 'Exception', 'refused')
	Test-That ($bad.Count -eq 0) "it complains of nothing ($($bad.Count))"
	$bad | Select-Object -First 8 | ForEach-Object { '      ' + $_.Line }
}
finally {
	foreach ($p in $started) { if (-not $p.HasExited) { & taskkill.exe /PID $p.Id /T /F | Out-Null } }
}
exit $script:failed
