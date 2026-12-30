# net-test.ps1 — узел на Delphi и два настоящих C++-узла разговаривают на этой машине. Пробная сеть, только 127.0.0.1, своя папка на T:.
#
#   A (C++) <-> N (Delphi) <-> B (C++)      A и B друг о друге не знают: всё, что дошло от одного к другому, прошло через нас
#
# Живой сети здесь нет: --testnet (другое имя сети, без посевных узлов), --p2p-bind-ip=127.0.0.1, --add-exclusive-node — только мы, --no-upnp.
param(
	[string]$Sldd = 'Z:\_OUT\sldd.exe',
	[string]$Sldn = 'Z:\_OUT\sldn.exe',
	[string]$Test = 'T:\#_Trash\soldotest.exe',
	[string]$Dir = 'T:\SoldoD\net',
	[int]$Blocks = 160
)
$ErrorActionPreference = 'Stop'
$script:failed = 0
$started = New-Object System.Collections.ArrayList
$config = Get-Content 'Z:\DEV\Soldo\src\CryptoNoteConfig.h' -Encoding UTF8 -Raw
$miner = [regex]::Match($config, 'GENESIS_WALLET_Z\[\]\s*=\s*"(\w+)"').Groups[1].Value

function Test-That([bool]$Ok, [string]$What) {
	if ($Ok) { "ok    $What" } else { $script:failed++; "FAIL  $What" }
}
function Wait-Until([scriptblock]$Ready, [int]$Seconds = 60) {
	$end = (Get-Date).AddSeconds($Seconds)
	while ((Get-Date) -lt $end) { try { if (& $Ready) { return $true } } catch { }; Start-Sleep -Milliseconds 300 }
	$false
}
# --- C++
function Start-Cpp([string]$Name, [int]$Port, [int]$Friend) {
	New-Item -ItemType Directory -Force "$Dir\$Name" | Out-Null
	$list = '--testnet', '--no-console', "--data-dir=$Dir\$Name", "--log-file=$Dir\$Name.log", '--log-level=3', '--p2p-bind-ip=127.0.0.1', "--p2p-bind-port=$Port", "--rpc-bind-port=$($Port + 1)",
		"--add-exclusive-node=127.0.0.1:$Friend", '--no-upnp', '--below-minimum'
	$p = Start-Process "$Dir\sldd.exe" -ArgumentList $list -PassThru -WindowStyle Hidden -RedirectStandardOutput "$Dir\$Name.out" -RedirectStandardError "$Dir\$Name.err"
	$null = $p.Handle
	[void]$started.Add($p)
	[pscustomobject]@{ Process = $p; Rpc = "http://127.0.0.1:$($Port + 1)" }
}
function Invoke-Cpp($Node, [string]$Path, [hashtable]$Body = @{}) {
	Invoke-RestMethod "$($Node.Rpc)/$Path" -Method Post -Body ($Body | ConvertTo-Json) -TimeoutSec 10
}
function Get-CppTip($Node) { (Invoke-Cpp $Node 'json_rpc' @{ jsonrpc = '2.0'; id = 1; method = 'getlastblockheader'; params = @{ } }).result.block_header }
# Без пауз между вопросами: лишние блоки здесь — беда, ветку глубже двенадцати никто уже не возьмёт
function Invoke-Mining($Node, [int]$Count) {
	$until = (Get-CppTip $Node).height + $Count
	[void](Invoke-Cpp $Node 'start_mining' @{ miner_address = $miner; threads_count = 1 })
	$end = (Get-Date).AddSeconds(90)
	while ((Get-CppTip $Node).height -lt $until -and (Get-Date) -lt $end) { }
	[void](Invoke-Cpp $Node 'stop_mining')
	(Get-CppTip $Node).height -ge $until
}
function Stop-Cpp($Node) { try { [void](Invoke-Cpp $Node 'stop_daemon') } catch { }; $Node.Process.WaitForExit(20000) }
# --- Delphi: команды — на ввод, ответы — в файл
function Start-Delphi([string]$Name, [string]$Net) {
	[IO.File]::WriteAllText("$Dir\INI\$Name.ini", "[chain]`r`nfolder=`r`n[node]`r`nfolder=$Dir\$Name`r`n[net]`r`ntestnet=1`r`n$Net")
	Copy-Item $Sldn "$Dir\$Name.exe" -Force
	$i = New-Object System.Diagnostics.ProcessStartInfo 'cmd.exe', "/c $Dir\$Name.exe net >> $Dir\$Name.log 2>&1"
	$i.UseShellExecute = $false; $i.RedirectStandardInput = $true; $i.CreateNoWindow = $true
	$p = [System.Diagnostics.Process]::Start($i)
	[void]$started.Add($p)
	# журнал появится, когда cmd откроет файл; на занятой машине это не сразу
	[void](Wait-Until { Test-Path "$Dir\$Name.log" } 20)
	[pscustomobject]@{ Process = $p; Log = "$Dir\$Name.log" }
}
function Read-Log($Node) {
	$f = [IO.File]::Open($Node.Log, 'Open', 'Read', 'ReadWrite'); $r = New-Object IO.StreamReader $f
	try { $r.ReadToEnd() } finally { $r.Dispose() }
}
function Get-DelphiTip($Node) {
	$before = (Read-Log $Node).Length
	$Node.Process.StandardInput.WriteLine('status')
	$text = ''
	[void](Wait-Until { $script:text = (Read-Log $Node).Substring($before); $script:text -match 'neighbours\s+\d+' } 10)
	[regex]::Match($script:text, 'its hash\s+([0-9a-f]{64})').Groups[1].Value
}
function Stop-Delphi($Node) { $Node.Process.StandardInput.WriteLine('exit'); $Node.Process.WaitForExit(20000) }

try {
	if (Test-Path $Dir) { Remove-Item $Dir -Recurse -Force }
	New-Item -ItemType Directory "$Dir\INI" | Out-Null
	Copy-Item $Sldd "$Dir\sldd.exe"          # копией: рядом с рабочей программой лежат её настройки, здесь они ни к чему
	& $Test testchain "$Dir\n" $Blocks | Select-Object -First 1
	$n = Start-Delphi 'n' "listen=127.0.0.1:43801`r`nfriends=127.0.0.1:43711`r`nonly=`r`n[rpc]`r`nlisten=127.0.0.1:43802`r`n"
	$a = Start-Cpp 'a' 43711 43801
	$b = Start-Cpp 'b' 43721 43801
	$tip = Get-DelphiTip $n
	Test-That (Wait-Until { (Get-CppTip $a).hash -eq $tip -and (Get-CppTip $b).hash -eq $tip }) "both C++ nodes have taken the $Blocks blocks of the Delphi node, $($tip.Substring(0,8))"

	# каждый быстрый блок делает следующий труднее; после сорока блок стоит уже долей секунды, и их можно считать поштучно
	& $Test rpc 43712 43802 | Where-Object { $_ } | ForEach-Object { "      $_" }
	Test-That ($LASTEXITCODE -eq 0) 'the same answers to wallets as A gives'

	Test-That (Invoke-Mining $a 40) 'A mines forty blocks'
	$tip = (Get-CppTip $a).hash
	Test-That (Wait-Until { (Get-CppTip $b).hash -eq $tip } 20) 'they reach B, and the only way is through the Delphi node'
	Test-That ((Get-DelphiTip $n) -eq $tip) 'which has them too'

	Test-That (Stop-Delphi $n) 'the Delphi node stops by itself'
	Test-That ((Invoke-Mining $a 2) -and (Invoke-Mining $b 5)) 'without it A mines two blocks and B five'
	$left = (Get-CppTip $a).hash; $right = (Get-CppTip $b).hash
	Test-That ($left -ne $right) 'the chains have parted'
	$n = Start-Delphi 'n' "listen=127.0.0.1:43801`r`nfriends=127.0.0.1:43711`r`nonly=`r`n[rpc]`r`nlisten=127.0.0.1:43802`r`n"
	$same = Wait-Until { $t = Get-DelphiTip $n; $t -eq (Get-CppTip $a).hash -and $t -eq (Get-CppTip $b).hash } 60
	Test-That $same 'the Delphi node is back, and all three agree again'
	$last = Get-DelphiTip $n
	"      A had $($left.Substring(0,8)), B had $($right.Substring(0,8)), now $($last.Substring(0,8))"

	$m = Start-Delphi 'm' "listen=`r`nfriends=`r`nonly=127.0.0.1:43711`r`n"
	Test-That (Wait-Until { (Get-DelphiTip $m) -eq $last }) 'an empty Delphi node has taken the whole chain from a C++ node'
	Test-That (Stop-Delphi $m) 'and stops'

	Test-That (Stop-Delphi $n) 'the Delphi node stops'
	Test-That (Stop-Cpp $a) 'A stops'
	Test-That (Stop-Cpp $b) 'B stops'
	$bad = @(Select-String -Path "$Dir\a.log", "$Dir\b.log" -Pattern ' ERROR ', 'is not talked to', 'dropping connection' | Where-Object Line -notmatch 'end with genesis block hash')  # об этом мы спросили нарочно
	Test-That ($bad.Count -eq 0) "the C++ nodes complain of nothing ($($bad.Count))"
	$bad | Select-Object -First 8 | ForEach-Object { '      ' + $_.Line }
	$bad = @(Select-String -Path "$Dir\n.log", "$Dir\m.log" -Pattern 'ERROR', 'is left:', 'Exception')
	Test-That ($bad.Count -eq 0) "neither do we ($($bad.Count))"
	$bad | Select-Object -First 8 | ForEach-Object { '      ' + $_.Line }
}
finally {
	foreach ($p in $started) { if (-not $p.HasExited) { & taskkill.exe /PID $p.Id /T /F | Out-Null } }
}
exit $script:failed
