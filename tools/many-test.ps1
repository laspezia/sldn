# many-test.ps1 — несколько узлов на одном компьютере из одной и той же программы: у каждого свой файл настроек, своя папка и свои порты. Пробная сеть, только 127.0.0.1.
#
#   1 <- 2 <- 3      первый добывает, второй соединён с первым, третий — только со вторым; с кошельками говорит каждый на своём порту
param(
	[string]$Sldn = 'Z:\_OUT\sldn.exe',
	[string]$Dir = 'T:\SoldoD\many',
	[string]$Miner = '',               # адрес Soldo, на который добывать; пусто — взять из C++-узла
	[int]$Port = 43911
)
$ErrorActionPreference = 'Stop'
$script:failed = 0
$started = New-Object System.Collections.ArrayList
if (-not $Miner) { $Miner = [regex]::Match((Get-Content 'Z:\DEV\Soldo\src\CryptoNoteConfig.h' -Encoding UTF8 -Raw), 'GENESIS_WALLET_Z\[\]\s*=\s*"(\w+)"').Groups[1].Value }

function Test-That([bool]$Ok, [string]$What) { if ($Ok) { "ok    $What" } else { $script:failed++; "FAIL  $What" } }
function Wait-Until([scriptblock]$Ready, [int]$Seconds = 40) {
	$end = (Get-Date).AddSeconds($Seconds)
	while ((Get-Date) -lt $end) { try { if (& $Ready) { return $true } } catch { }; Start-Sleep -Milliseconds 300 }
	$false
}
function Set-Node([int]$Number, [string]$Net, [string]$Folder = "$Dir\node$Number") {
	[IO.File]::WriteAllText("$Dir\node$Number.ini", "[node]`r`nfolder = $Folder`r`n[net]`r`ntestnet = 1`r`n$Net`r`n")
}
function Start-Node([int]$Number) {
	$p = Start-Process $Sldn -ArgumentList '--config-file', "$Dir\node$Number.ini", 'run' -PassThru -WindowStyle Hidden -RedirectStandardOutput "$Dir\node$Number.out"
	[void]$p.Handle                    # без этого код выхода потом не узнать
	[void]$started.Add($p)
	$p
}
# пока узел работает, написанное в окно ещё в пути, а в журнал ложится сразу
function Get-Text([int]$Number) { (Get-Content "$Dir\node$Number.out", "$Dir\node$Number\log\*.txt" -Encoding UTF8 -ErrorAction SilentlyContinue) -join "`n" }
function Get-Tip([int]$Number) { (Invoke-RestMethod "http://127.0.0.1:$($Port + 10 * $Number + 1)/json_rpc" -Method Post -Body '{"jsonrpc":"2.0","id":1,"method":"getlastblockheader","params":{}}' -TimeoutSec 5).result.block_header }
function Get-Ports([int]$Number) { "listen = $($Port + 10 * $Number)`r`n{0}`r`n[rpc]`r`nlisten = $($Port + 10 * $Number + 1)" }

try {
	if (Test-Path $Dir) { Remove-Item $Dir -Recurse -Force }
	New-Item -ItemType Directory $Dir | Out-Null

	# файла нет — программа пишет его сама и говорит, что в нём нужно
	$p = Start-Process $Sldn -ArgumentList '--config-file', "$Dir\new.ini", 'status' -PassThru -Wait -WindowStyle Hidden -RedirectStandardOutput "$Dir\new.out"
	Test-That ((Test-Path "$Dir\new.ini") -and $p.ExitCode -eq 2 -and (Get-Content "$Dir\new.out" -Raw) -match 'new\.ini: \[node\] folder=') 'a file of settings is made, and it is told what is missing'

	Set-Node 1 ((Get-Ports 1) -f '')
	Add-Content "$Dir\node1.ini" "[mine]`r`naddress = $Miner`r`nthreads = 1"
	Set-Node 2 ((Get-Ports 2) -f "friends = 127.0.0.1:$($Port + 10)")
	Set-Node 3 ((Get-Ports 3) -f "only = 127.0.0.1:$($Port + 20)")
	$n1 = Start-Node 1; $n2 = Start-Node 2; $n3 = Start-Node 3
	Test-That (Wait-Until { (Get-Tip 1).height -ge 3 -and (Get-Tip 3).height -ge 3 }) 'three nodes of one program: the first one mines, its blocks reach the third'
	Test-That (Wait-Until { $h = (Get-Tip 1).hash; $h -eq (Get-Tip 2).hash -and $h -eq (Get-Tip 3).hash }) 'and all three agree'

	Set-Node 4 ((Get-Ports 1) -f '')
	$p = Start-Node 4
	Test-That ($p.WaitForExit(15000) -and $p.ExitCode -eq 2 -and (Get-Text 4) -match "127\.0\.0\.1:$($Port + 10)") 'a node with a port that is taken stops and names the port'
	"      $((Get-Text 4).Trim().Split("`n")[-1])"
	Set-Node 5 ((Get-Ports 5) -f '') "$Dir\node2"
	$p = Start-Node 5
	Test-That ($p.WaitForExit(15000) -and $p.ExitCode -eq 2 -and (Get-Text 5) -match 'Another node is running') 'a node with a folder that is taken stops and tells so'
	"      $((Get-Text 5).Trim().Split("`n")[-1])"
	Set-Node 6 ((Get-Ports 6) -f 'lisen = 5')
	$n6 = Start-Node 6
	Test-That (Wait-Until { (Get-Text 6) -match 'no such setting: \[net\] lisen' } 10) 'a name nobody knows is noticed'

	Test-That (-not ($n1.HasExited -or $n2.HasExited -or $n3.HasExited)) 'the three have not suffered from it'
	foreach ($i in 1, 2, 3, 6) { [void](Invoke-RestMethod "http://127.0.0.1:$($Port + 10 * $i + 1)/stop_daemon" -Method Post -Body "{}" -TimeoutSec 5) }
	Test-That ($n1.WaitForExit(20000) -and $n2.WaitForExit(20000) -and $n3.WaitForExit(20000) -and $n6.WaitForExit(20000)) 'every one stops through its own port'
}
finally {
	foreach ($p in $started) { if (-not $p.HasExited) { & taskkill.exe /PID $p.Id /T /F | Out-Null } }
}
exit $script:failed
