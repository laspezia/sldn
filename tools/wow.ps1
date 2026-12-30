# wow.ps1 - the units z.* are shared by several projects of the author and live in a folder of their own, %WOW%. Here, in the folder wow, are copies of those the node needs:
# without them nobody else could build it. The script renews the copies; -Check only tells whether they are the same.
param([switch]$Check)
$ErrorActionPreference = 'Stop'
if (-not $env:WOW) { throw 'WOW is not set: there is nothing to copy from' }
$here = Join-Path $PSScriptRoot '..\wow'
$units = 'z.net.tcp', 'z.net.endpoint', 'z.crypto.random', 'z.crypto.keccak', 'z.crypto.skein', 'z.crypto.jh', 'z.crypto.groestl', 'z.crypto.blake256', 'z.crypto.blake2b', 'z.crypto.ed25519',
	'z.u.winsqlite', 'z.u.json', 'z.u.exec', 'z.u.winsvc', 'z.u.env', 'z.u.log.disk', 'z.u.log.richedit'
[void](New-Item -ItemType Directory -Force $here)
$old = 0
foreach ($unit in $units) {
	$from = Join-Path $env:WOW "$unit.pas"; $to = Join-Path $here "$unit.pas"
	if ((Test-Path $to) -and (Get-FileHash $from).Hash -eq (Get-FileHash $to).Hash) { continue }
	$old++
	if ($Check) { "differs: $unit" } else { Copy-Item $from $to; "copied: $unit" }
}
if ($Check -and $old) { exit 1 }
"$($units.Count) units, " + $(if ($Check -or -not $old) { 'all the same' } else { "$old renewed" })
