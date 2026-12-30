# -----------------------------------------------
# Проверка кодировки исходников: UTF-8 BOM и CRLF (как в Agat и BlackSheep).
# Без аргументов — все .pas/.dpr/.dfm/.dproj проекта и общие юниты SoldoD в _WOW_ (список $Wow ниже — дописывать).
# Иначе — переданные файлы. Код выхода 1, если что-то не так.
# -----------------------------------------------
param([Parameter(ValueFromRemainingArguments=$true)][string[]]$Files)

# общие юниты SoldoD в _WOW_ — маски; новый общий юнит — сюда
$Wow = @('z.crypto.keccak*', 'z.crypto.groestl*', 'z.crypto.jh*', 'z.crypto.skein*', 'z.crypto.blake2b*', 'z.u.winsqlite*')

if (-not $Files -or $Files.Count -eq 0) {
    $root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
    $Files = @(Get-ChildItem -Path $root -Recurse -File -Include *.pas,*.dpr,*.dfm,*.dproj |
        Where-Object { $_.FullName -notmatch '\\(DUMP|__history|__recovery|dcu)\\' } |
        ForEach-Object { $_.FullName })
    $Files += @(Get-ChildItem -Path 'Z:\DEV\_WOW_\*' -File -Include $Wow -ErrorAction SilentlyContinue |
        ForEach-Object { $_.FullName })
}

$bad = 0
foreach ($f in $Files) {
    $b = [IO.File]::ReadAllBytes($f)
    $lf = 0
    for ($i = 0; $i -lt $b.Length; $i++) {
        if ($b[$i] -eq 10 -and ($i -eq 0 -or $b[$i-1] -ne 13)) { $lf++ }
    }
    $bom = ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF)
    # .dfm IDE пишет без BOM — для него только CRLF
    $needBom = ([IO.Path]::GetExtension($f) -ne '.dfm')
    $ok = ($lf -eq 0) -and ($bom -or -not $needBom)
    if (-not $ok) { $bad++ }
    "{0}  LFonly={1}  BOM={2}  {3}" -f $f, $lf, $bom, ($(if ($ok) {'ok'} else {'BAD'}))
}
if ($bad -gt 0) { exit 1 }
