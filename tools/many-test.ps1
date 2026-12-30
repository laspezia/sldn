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
function Get-Text([int]$Number) { Get-Content "$Dir\node$Number.out" -Encoding UTF8 -Raw }
# вторая копия программы с теми же настройками: спрашивает узел, который работает
function Invoke-Node([int]$Number, [string]$Line) { $ErrorActionPreference = 'Continue'; (& $Sldn --config-file "$Dir\node$Number.ini" @($Line -split ' ') | Out-String) + "code $LASTEXITCODE" }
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

	$status = Invoke-Node 2 'status'
	Test-That ($status -match 'neighbours\s+2' -and $status -match 'code 0') 'a running node is asked by the same command: it tells of two neighbours'
	[void](Invoke-Node 2 'block 2')
	Test-That ((Invoke-Node 2 'tx 0') -match 'reward|out ' -and (Invoke-Node 2 'peers') -match "127\.0\.0\.1:$($Port + 10)") 'it shows blocks, payments and neighbours'
	Test-That ((Invoke-Node 2 'checkpoints write') -match 'node2\\checkpoints\.txt' -and (Test-Path "$Dir\node2\checkpoints.txt")) 'and writes checkpoints'
	Test-That ((Invoke-Node 2 'rollback') -match 'code 2' -and (Invoke-Node 2 'adopt') -match 'code 2') 'what it cannot do, it says so'
	Test-That ((Invoke-Node 1 'mine off') -match 'code 0' -and (Invoke-Node 1 'status') -notmatch 'hashes a second') 'mining is switched off from outside'
	Test-That ((Invoke-Node 1 "mine $Miner 1") -match 'code 0' -and (Invoke-Node 1 'status') -match 'mining') 'and on again'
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

	# диск подвёл: новый узел догоняет остальных, а место в файле, куда ему писать, заперла чужая программа
	Set-Node 7 ((Get-Ports 7) -f "friends = 127.0.0.1:$($Port + 20)")
	New-Item -ItemType Directory "$Dir\node7" | Out-Null
	[void](Invoke-Node 7 'status')
	$file = [IO.File]::Open("$Dir\node7\blocks.data", 'Open', 'Read', 'ReadWrite')
	$file.Lock($file.Length, 1000000)
	$n7 = Start-Node 7
	Test-That ($n7.WaitForExit(30000) -and $n7.ExitCode -eq 2 -and (Get-Text 7) -match 'cannot be written, the node has to stop') 'a node whose disk has failed stops and tells why'
	$file.Dispose()
	$n7 = Start-Node 7
	Test-That (Wait-Until { (Get-Tip 7).hash -eq (Get-Tip 1).hash } 30) 'and goes on after a new start'
	Test-That (-not ($n1.HasExited -or $n2.HasExited -or $n3.HasExited)) 'the three have not suffered from it'
	foreach ($i in 1, 2, 3, 6, 7) { [void](Invoke-RestMethod "http://127.0.0.1:$($Port + 10 * $i + 1)/stop_daemon" -Method Post -Body "{}" -TimeoutSec 5) }
	Test-That ($n1.WaitForExit(20000) -and $n2.WaitForExit(20000) -and $n3.WaitForExit(20000) -and $n6.WaitForExit(20000) -and $n7.WaitForExit(20000)) 'every one stops through its own port'
}
finally {
	foreach ($p in $started) { if (-not $p.HasExited) { & taskkill.exe /PID $p.Id /T /F | Out-Null } }
}
exit $script:failed
