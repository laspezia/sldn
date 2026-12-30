# service-test.ps1 — два узла службами Windows на пробной сети: поставить, спросить, остановить, уронить, снять. Запускать от имени администратора.
# Настоящей цепочки и настоящей сети не касается. Если служба с таким именем уже стоит, ничего не делает.
param(
	[string]$Sldn = 'Z:\_OUT\sldn.exe',
	[int]$Port = 45911
)
$ErrorActionPreference = 'Stop'
if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'run it as administrator' }
$names = 'sldn-test1', 'sldn-test2'
if (Get-Service $names -ErrorAction SilentlyContinue) { throw 'a service with this name is there already, nothing has been touched' }

# не в папке пользователя: туда запись службы не пустят, и так же бывает у людей
$dir = Join-Path $env:ProgramData ('sldn-service-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
[void](New-Item -ItemType Directory "$dir\the program", "$dir\the settings")
Copy-Item $Sldn "$dir\the program\sldn.exe"
$exe = "$dir\the program\sldn.exe"
$script:failed = 0

function Test-That([bool]$Ok, [string]$What) { if ($Ok) { "ok    $What" } else { $script:failed++; "FAIL  $What" } }
function Wait-Until([scriptblock]$Ready, [int]$Seconds = 30) {
	$end = (Get-Date).AddSeconds($Seconds)
	while ((Get-Date) -lt $end) { try { if (& $Ready) { return $true } } catch { }; Start-Sleep -Milliseconds 500 }
	$false
}
function Set-Node([int]$Number, [string]$Name, [string]$More = '') {
	$at = $Port + 10 * $Number
	[IO.File]::WriteAllText("$dir\the settings\node$Number.ini", "[node]`r`nfolder = $dir\the chain $Number`r`n[net]`r`ntestnet = 1`r`nlisten = $at`r`n$More`r`n[rpc]`r`nlisten = $($at + 1)`r`n[service]`r`nname = $Name`r`n")
}
function Invoke-Sldn([int]$Number) { $ErrorActionPreference = 'Continue'; (& $exe --config-file "$dir\the settings\node$Number.ini" @args 2>&1 | Out-String).Trim() + " [code $LASTEXITCODE]" }
function Get-Rights([string]$Path) { @((Get-Acl $Path).Access | Where-Object { "$($_.IdentityReference)" -match 'sldn-test|S-1-5-80' }) }

try {
	Set-Node 1 $names[0]
	$said = Invoke-Sldn 1 service install
	"      $($said -replace "`r?`n", "`n      ")"
	$service = Get-CimInstance Win32_Service -Filter "Name='$($names[0])'"
	Test-That ($null -ne $service -and $service.State -eq 'Running') "installed and running: $($service.State)"
	Test-That ($service.StartName -eq "NT SERVICE\$($names[0])") "works as $($service.StartName), not as the system"
	Test-That ($service.StartMode -eq 'Auto') 'starts together with Windows'
	Test-That (Wait-Until { (Invoke-Sldn 1 status) -match 'blocks\s+1' -and (Invoke-Sldn 1 status) -match 'neighbours' }) 'answers the commands of another copy of the program'
	Test-That ((Get-Rights "$dir\the chain 1").Count -ge 1 -and (Get-Rights "$dir\the settings\node1.ini").Count -ge 1) 'has rights to its folder and to its settings'
	Test-That (@(Get-ChildItem "$dir\the chain 1\log\*.txt").Count -eq 1) 'keeps a journal'

	# второй узел: сперва хозяин забыл дать ему своё имя
	Set-Node 2 $names[0] "friends = 127.0.0.1:$($Port + 10)"
	$said = Invoke-Sldn 2 service install
	Test-That ($said -match 'belongs to another program' -and $said -match 'node1\.ini' -and $said -match 'code 2') 'a second node with the same name is refused, and it is told whose the name is'
	Test-That ((Invoke-Sldn 2 service remove) -match 'code 2' -and (Invoke-Sldn 2 service stop) -match 'code 2' -and (Get-Service $names[0]).Status -eq 'Running') 'and it cannot stop or take out the first one'
	Set-Node 2 $names[1] "friends = 127.0.0.1:$($Port + 10)"
	[void](Invoke-Sldn 2 service install)
	Test-That ((Get-Service $names[1]).Status -eq 'Running') 'with a name of its own it works'
	Test-That (Wait-Until { (Invoke-Sldn 1 status) -match 'neighbours\s+[1-9]' -and (Invoke-Sldn 2 status) -match 'neighbours\s+[1-9]' }) 'and the two services have met'

	[void](Invoke-Sldn 1 service stop)
	Test-That ((Get-Service $names[0]).Status -eq 'Stopped' -and (Get-Service $names[1]).Status -eq 'Running') 'one is stopped, the other one works'
	Test-That ([bool](Select-String "$dir\the chain 1\log\*.txt" -Pattern 'The node has stopped' -Quiet)) 'it has closed the chain before that'
	Test-That ((Invoke-Sldn 1 service status) -match 'code 1') 'its status tells that it does not work'
	[void](Invoke-Sldn 1 service start)
	Test-That ((Get-Service $names[0]).Status -eq 'Running') 'starts again'
	Test-That ((Invoke-Sldn 1 service start) -match 'works already.*code 0' -and @(Get-CimInstance Win32_Process -Filter "Name='sldn.exe'" | Where-Object ExecutablePath -eq $exe).Count -eq 2) 'what works already is not started once more'

	# просьба остановиться по HTTP — не падение: Windows не должна поднимать узел назад
	[void](Invoke-RestMethod "http://127.0.0.1:$($Port + 21)/stop_daemon" -Method Post -Body '{}' -TimeoutSec 5)
	Test-That (Wait-Until { (Get-Service $names[1]).Status -eq 'Stopped' }) 'the second one stops when it is asked by HTTP'

	# а вот падение: в течение минуты Windows поднимает узел сама
	Stop-Process -Id (Get-CimInstance Win32_Service -Filter "Name='$($names[0])'").ProcessId -Force
	Test-That (Wait-Until { (Get-Service $names[0]).Status -eq 'Running' -and (Invoke-Sldn 1 status) -match 'neighbours' } 100) 'the first one has been raised after a fall'
	Test-That ((Get-Service $names[1]).Status -eq 'Stopped') 'and the second one, which was asked to stop, has not'

	foreach ($i in 1, 2) { [void](Invoke-Sldn $i service remove) }
	Test-That (-not (Get-Service $names -ErrorAction SilentlyContinue)) 'both are taken out'
	Test-That ((Get-Rights "$dir\the chain 1").Count -eq 0 -and (Get-Rights "$dir\the settings\node1.ini").Count -eq 0 -and (Get-Rights $exe).Count -eq 0) 'and no rights are left behind'
	Test-That ((Invoke-Sldn 1 status) -match 'blocks') 'the chain is there, and the program opens it itself'
}
finally {
	foreach ($i in 1, 2) { if (Get-Service $names[$i - 1] -ErrorAction SilentlyContinue) { [void](Invoke-Sldn $i service remove) } }
	if ($script:failed) { "The folder is kept: $dir" } else { Remove-Item $dir -Recurse -Force }
}
if ($script:failed) { "$($script:failed) failures"; exit 1 }
'everything is all right'
