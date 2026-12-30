# long-test.ps1 — долгий прогон: три узла на одной машине добывают, спрашивают друг друга и кошельков, пока чужаки шлют мусор, а третий узел то и дело выключают. Ищем то, чего короткие
# проверки не видят: память, которая не возвращается, и соединения, которые не закрываются. Пробная сеть, только 127.0.0.1, низший приоритет.
param(
	[string]$Sldn = 'Z:\_OUT\sldn.exe',
	[string]$Dir = 'T:\SoldoD\long',
	[string]$Miner = '',
	[int]$Port = 44011,
	[int]$Minutes = 30
)
$ErrorActionPreference = 'Stop'
$script:failed = 0
$started = New-Object System.Collections.ArrayList
if (-not $Miner) { $Miner = [regex]::Match((Get-Content 'Z:\DEV\Soldo\src\CryptoNoteConfig.h' -Encoding UTF8 -Raw), 'GENESIS_WALLET_Z\[\]\s*=\s*"(\w+)"').Groups[1].Value }
[Diagnostics.Process]::GetCurrentProcess().PriorityClass = 'BelowNormal'

function Test-That([bool]$Ok, [string]$What) { if ($Ok) { "ok    $What" } else { $script:failed++; "FAIL  $What" } }
function Start-Node([int]$Number) {
	$p = Start-Process $Sldn -ArgumentList '--config-file', "$Dir\node$Number.ini", 'run' -PassThru -WindowStyle Hidden -RedirectStandardOutput "$Dir\node$Number.out"
	[void]$p.Handle
	$p.PriorityClass = 'Idle'
	[void]$started.Add($p)
	$p
}
function Get-Url([int]$Number) { "http://127.0.0.1:$($Port + 10 * $Number + 1)" }
function Invoke-Rpc([int]$Number, [string]$Method, [string]$Params = '{}') { (Invoke-RestMethod "$(Get-Url $Number)/json_rpc" -Method Post -Body "{""jsonrpc"":""2.0"",""id"":1,""method"":""$Method"",""params"":$Params}" -TimeoutSec 20).result }
function Stop-Node([int]$Number, $Process) { try { [void](Invoke-RestMethod "$(Get-Url $Number)/stop_daemon" -Method Post -Body '{}' -TimeoutSec 10) } catch { }; $Process.WaitForExit(30000) }
function Get-Size($Process) { $Process.Refresh(); [pscustomobject]@{ Memory = [int]($Process.PrivateMemorySize64 / 1MB); Handles = $Process.HandleCount; Threads = $Process.Threads.Count } }
$random = New-Object Random 7
# мусор: случайные байты, начало настоящего конверта, соединение без единого слова, оборванный вопрос HTTP
function Send-Rubbish([int]$To) {
	try {
		$client = New-Object Net.Sockets.TcpClient
		$client.Connect('127.0.0.1', $To)
		$kind = $random.Next(4)
		$data = New-Object byte[] ($random.Next(1, 5000))
		$random.NextBytes($data)
		if ($kind -eq 1) { $data = [byte[]](1, 0x21, 1, 1, 1, 1, 1, 1) + $data }
		if ($kind -eq 2) { $data = [Text.Encoding]::ASCII.GetBytes("POST /json_rpc HTTP/1.1`r`nContent-Length: 5000`r`n`r`n{") }
		if ($kind -ne 3) { $client.GetStream().Write($data, 0, $data.Length) }
		if ($random.Next(2)) { $client.Client.LingerState = New-Object Net.Sockets.LingerOption $true, 0 }
		$client.Close()
	} catch { }
}

try {
	if (Test-Path $Dir) { Remove-Item $Dir -Recurse -Force }
	New-Item -ItemType Directory $Dir | Out-Null
	foreach ($i in 1..3) {
		$more = @{ 1 = ''; 2 = "friends = 127.0.0.1:$($Port + 10)"; 3 = "friends = 127.0.0.1:$($Port + 20)" }[$i]
		[IO.File]::WriteAllText("$Dir\node$i.ini", "[node]`r`nfolder = $Dir\node$i`r`n[net]`r`ntestnet = 1`r`nlisten = $($Port + 10 * $i)`r`n$more`r`n[rpc]`r`nlisten = $($Port + 10 * $i + 1)`r`n")
	}
	Add-Content "$Dir\node1.ini" "[mine]`r`naddress = $Miner`r`nthreads = 1"
	$n = @($null, (Start-Node 1), (Start-Node 2), (Start-Node 3))
	# узел открывается не мгновенно: считать молчание ошибкой рано
	foreach ($i in 1, 2) { foreach ($try in 1..60) { try { [void](Invoke-Rpc $i 'getblockcount'); break } catch { Start-Sleep -Milliseconds 500 } } }
	$begun = Get-Date
	$first = $null; $asked = 0; $errors = 0; $restarts = 0; $spoken = Get-Date; $restarted = Get-Date
	while (((Get-Date) - $begun).TotalMinutes -lt $Minutes) {
		foreach ($i in 1, 2) {
			try {
				$tip = (Invoke-Rpc $i 'getlastblockheader').block_header
				[void](Invoke-Rpc $i 'getblocktemplate' "{""reserve_size"":8,""wallet_address"":""$Miner""}")
				[void](Invoke-Rpc $i 'block_json' "{""hash"":""$($tip.hash)""}")
				[void](Invoke-Rpc $i 'console' '{"line":"status"}')
				$asked += 4
			} catch { $errors++; if ($errors -le 3) { "      node $i, height $($tip.height): $($_.Exception.Message)" } }
			Send-Rubbish ($Port + 10 * $i)
			Send-Rubbish ($Port + 10 * $i + 1)
		}
		if (((Get-Date) - $restarted).TotalSeconds -gt 90) {
			$restarted = Get-Date; $restarts++
			if (-not (Stop-Node 3 $n[3])) { $script:failed++; "FAIL  the third node has not stopped" }
			$n[3] = Start-Node 3
		}
		# первые две минуты память ещё набирается: берём за образец то, что после них
		if (-not $first -and ((Get-Date) - $begun).TotalMinutes -ge [Math]::Min(2, $Minutes / 3)) { $first = @($null, (Get-Size $n[1]), (Get-Size $n[2])) }
		if (((Get-Date) - $spoken).TotalMinutes -ge 5) {
			$spoken = Get-Date
			"      $([int]((Get-Date) - $begun).TotalMinutes) min: height $($tip.height), " + ((1, 2 | ForEach-Object { $s = Get-Size $n[$_]; "node $_ $($s.Memory) MB, $($s.Handles) handles, $($s.Threads) threads" }) -join '; ')
		}
		Start-Sleep -Milliseconds 150
	}
	foreach ($i in 1, 2) {
		$last = Get-Size $n[$i]
		"      node $i`: $($first[$i].Memory) -> $($last.Memory) MB, $($first[$i].Handles) -> $($last.Handles) handles, $($first[$i].Threads) -> $($last.Threads) threads"
		Test-That ($last.Memory -lt $first[$i].Memory * 1.3 + 40) "node $i does not swell"
		Test-That ($last.Handles -lt $first[$i].Handles + 60 -and $last.Threads -lt $first[$i].Threads + 20) "node $i closes what it opens"
	}
	Test-That ($errors -eq 0) "$asked questions, no answer to $errors; the third node has been started $restarts times more"
	$same = $false
	foreach ($try in 1..40) { try { $h = (Invoke-Rpc 1 'getlastblockheader').block_header.hash; if ($h -eq (Invoke-Rpc 2 'getlastblockheader').block_header.hash -and $h -eq (Invoke-Rpc 3 'getlastblockheader').block_header.hash) { $same = $true; break } } catch { }; Start-Sleep 1 }
	Test-That $same 'all three have the same chain'
	Test-That ((Stop-Node 1 $n[1]) -and (Stop-Node 2 $n[2]) -and (Stop-Node 3 $n[3])) 'and stop'
	$bad = @(Select-String -Path "$Dir\node*\log\*.txt" -Pattern 'ERROR')
	Test-That ($bad.Count -eq 0) "no errors in the journals ($($bad.Count))"
	$bad | Select-Object -First 5 | ForEach-Object { '      ' + $_.Line }
}
finally {
	foreach ($p in $started) { if (-not $p.HasExited) { & taskkill.exe /PID $p.Id /T /F | Out-Null } }
}
exit $script:failed
