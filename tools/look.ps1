# look.ps1 — окно узла как оно есть, вместе с цветами: для того, кто не может на него посмотреть. Печатает текст, где кусок одного цвета стоит в {номер:скобках}, и кладёт рядом страницу
# для браузера. Узел — по своим настройкам, команды — через точку с запятой: look.ps1 -Ini T:\SoldoD\try\own.ini -Type "stat;connects"
param([string]$Ini, [string[]]$Type = "stat", [int]$Wait = 12, [string]$Sldn = "Z:\_OUT\sldn.exe", [string]$Html = "T:\SoldoD\look.html")
$text = Get-Content "$PSScriptRoot\console-test.ps1" -Encoding UTF8 -Raw
$code = [regex]::Match($text, "(?s)Add-Type -TypeDefinition @'\r?\n(.*?)\r?\n'@").Groups[1].Value
if ($code -notmatch 'Coloured') {
	$code = $code -replace 'static IntPtr input, output;', @'
static IntPtr input, output;
	public static string Coloured() {
		Info info; if (!GetConsoleScreenBufferInfo(output, out info)) return "";
		StringBuilder all = new StringBuilder(), text = new StringBuilder(info.w + 1); short[] c = new short[info.w];
		for (int y = 0; y <= info.cy; ++y) { int done; text.Length = 0; ReadConsoleOutputCharacterW(output, text, info.w, y << 16, out done); ReadConsoleOutputAttribute(output, c, info.w, y << 16, out done);
			string s = text.ToString(0, Math.Min(info.w, text.Length)); int end = s.TrimEnd().Length, last = -1;
			for (int x = 0; x < end; ++x) { if ((c[x] & 15) != last) { if (last != -1) all.Append("</b>"); last = c[x] & 15; all.Append("<b class=c" + last + ">"); } all.Append(s[x] == '<' ? "&lt;" : s[x].ToString()); }
			if (last != -1) all.Append("</b>"); all.Append('\n'); }
		return all.ToString();
	}
'@
}
Add-Type -TypeDefinition $code
$id = [Screen]::Start("`"$Sldn`" --config-file `"$Ini`"", (Split-Path $Ini))
$p = Get-Process -Id $id
Start-Sleep $Wait
foreach ($t in ($Type -join ";" -split ";")) { [Screen]::Type("$t`r"); Start-Sleep -Milliseconds 1500 }
$seen = [Screen]::Coloured()
[Screen]::Type("exit`r"); [void]$p.WaitForExit(15000); [Screen]::Leave()
$css = 'body{background:#0c0c0c;margin:12px}pre{font:14px Consolas;color:#ccc}b{font-weight:normal}.c7{color:#ccc}.c15{color:#fff}.c10{color:#16c60c}.c8{color:#767676}.c14{color:#f9f1a5}.c12{color:#e74856}.c6{color:#c19c00}.c11{color:#61d6d6}.c3{color:#3a96dd}'
[IO.File]::WriteAllText($Html, "<!doctype html><meta charset=utf-8><title>look</title><style>$css</style><pre>$seen</pre>", (New-Object Text.UTF8Encoding $false))
$seen -replace '<b class=c(\d+)>', '{$1:' -replace '</b>', '}'
