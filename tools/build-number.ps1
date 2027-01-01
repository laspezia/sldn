# build-number.ps1 — номер сборки в проекте: следующий или названный, -Show — только показать.
#
# Номер лежит в sldn.dproj (Version Info), и каждая сборка, в IDE и через msbuild, поднимает его сама. Но только у той настройки, которую собирает, поэтому Debug и Release расходятся; а если у
# настройки своего номера нет, счёт начинается с единицы. Здесь номер ставится один на всех.
param([int]$Number = 0, [switch]$Show)
$ErrorActionPreference = 'Stop'
$file = Join-Path $PSScriptRoot '..\sldn.dproj'
$utf8 = New-Object Text.UTF8Encoding $true
$text = [IO.File]::ReadAllText($file, $utf8)
$found = @([regex]::Matches($text, 'FileVersion=0\.0\.0\.(\d+)|<VerInfo_Build>(\d+)<') | ForEach-Object { [int]($_.Groups[1].Value + $_.Groups[2].Value) })
$last = ($found | Measure-Object -Maximum).Maximum
if ($Show) { $last; exit 0 }
if ($Number -eq 0) { $Number = $last + 1 }
# у Release и у Debug — свой номер и своя строка Version Info: в программу попадает номер из строки, а поднимает сборка оба
$keys = [regex]::Match($text, "(?s)'`\$\(Base_Win64\)'!=''.*?(<VerInfo_Keys>[^<]*</VerInfo_Keys>)").Groups[1].Value
if (-not $keys) { throw 'there is no Version Info for Win64 in the project' }
foreach ($group in 'Cfg_1_Win64', 'Cfg_2_Win64') {
	$text = [regex]::Replace($text, "(?s)(<PropertyGroup Condition=`"'\`$\($group\)'!=''`">)(.*?)(\s*</PropertyGroup>)", {
		param($m)
		$inside = [regex]::Replace($m.Groups[2].Value, '\s*<VerInfo_(Build|Keys)>[^<]*</VerInfo_\1>', '')
		$m.Groups[1].Value + $inside + "`r`n    <VerInfo_Build>0</VerInfo_Build>`r`n    $keys" + $m.Groups[3].Value
	})
}
$text = [regex]::Replace($text, '(FileVersion=0\.0\.0\.)\d+', "`${1}$Number")
$text = [regex]::Replace($text, '(<VerInfo_Build>)\d+(<)', "`${1}$Number`${2}")
[IO.File]::WriteAllText($file, $text, $utf8)
"build $Number"
