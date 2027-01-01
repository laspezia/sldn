# console-test.ps1 — узел в настоящем окне, а не с файлами вместо клавиатуры: запуск без слов, команды, строки поверх приглашения, Ctrl+C и закрытое окно. Окна невидимы, нажатия кладутся
# прямо в них. Пробная сеть, только 127.0.0.1.
param(
	[string]$Sldn = 'Z:\_OUT\sldn.exe',
	[string]$Dir = 'T:\SoldoD\console',
	[string]$Miner = '',               # адрес Soldo, на который добывать; пусто — взять из C++-узла
	[int]$Port = 44111
)
$ErrorActionPreference = 'Stop'
if (-not $Miner) { $Miner = [regex]::Match((Get-Content 'Z:\DEV\Soldo\src\CryptoNoteConfig.h' -Encoding UTF8 -Raw), 'GENESIS_WALLET_Z\[\]\s*=\s*"(\w+)"').Groups[1].Value }
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class Screen {
	[StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct StartupInfo { public int cb; public string a, b, c; public int x, y, w, h, cw, ch, f, flags; public short show, r; public IntPtr r2, i, o, e; }
	[StructLayout(LayoutKind.Sequential)] struct ProcessInfo { public IntPtr process, thread; public int pid, tid; }
	[StructLayout(LayoutKind.Explicit, CharSet = CharSet.Unicode, Size = 20)] struct Input { [FieldOffset(0)] public short type; [FieldOffset(4)] public int down; [FieldOffset(8)] public short repeat; [FieldOffset(10)] public short key; [FieldOffset(12)] public short scan; [FieldOffset(14)] public char letter; [FieldOffset(16)] public int state; }
	[StructLayout(LayoutKind.Sequential)] struct Info { public short w, h, cx, cy; public short attr; public short l, t, r, b, mw, mh; }
	[DllImport("kernel32", SetLastError = true, CharSet = CharSet.Unicode)] static extern bool CreateProcessW(string app, StringBuilder line, IntPtr a, IntPtr b, bool inherit, int flags, IntPtr env, string dir, ref StartupInfo si, out ProcessInfo pi);
	[DllImport("kernel32")] static extern bool FreeConsole();
	[DllImport("kernel32")] static extern bool AttachConsole(int pid);
	[DllImport("kernel32", CharSet = CharSet.Unicode)] static extern IntPtr CreateFileW(string name, uint access, int share, IntPtr sec, int how, int flags, IntPtr t);
	[DllImport("kernel32", SetLastError = true)] static extern bool WriteConsoleInputW(IntPtr h, Input[] input, int count, out int done);
	[DllImport("kernel32")] static extern bool GetConsoleScreenBufferInfo(IntPtr h, out Info info);
	[DllImport("kernel32", CharSet = CharSet.Unicode)] static extern bool ReadConsoleOutputCharacterW(IntPtr h, StringBuilder text, int count, int at, out int done);
	[DllImport("kernel32")] static extern bool ReadConsoleOutputAttribute(IntPtr h, [Out] short[] colours, int count, int at, out int done);
	[DllImport("kernel32")] static extern IntPtr GetConsoleWindow();
	[DllImport("user32")] static extern bool PostMessageW(IntPtr w, int m, IntPtr a, IntPtr b);
	[DllImport("kernel32")] static extern bool CloseHandle(IntPtr h);
	[DllImport("kernel32")] static extern bool SetConsoleCtrlHandler(IntPtr h, bool add);
	[DllImport("kernel32")] static extern bool GenerateConsoleCtrlEvent(int e, int group);
	static IntPtr input, output;
	public static int Start(string line, string dir) {
		StartupInfo si = new StartupInfo(); si.cb = Marshal.SizeOf(si); si.flags = 1; si.show = 0;
		SetConsoleCtrlHandler(IntPtr.Zero, false);     // иначе глухота к Ctrl+C досталась бы и узлу
		ProcessInfo pi;
		if (!CreateProcessW(null, new StringBuilder(line), IntPtr.Zero, IntPtr.Zero, false, 0x10, IntPtr.Zero, dir, ref si, out pi)) throw new Exception("start " + Marshal.GetLastWin32Error());
		CloseHandle(pi.thread); CloseHandle(pi.process);
		FreeConsole();
		for (int i = 0; i < 100 && !AttachConsole(pi.pid); ++i) System.Threading.Thread.Sleep(50);
		SetConsoleCtrlHandler(IntPtr.Zero, true);
		input = CreateFileW("CONIN$", 0xC0000000, 3, IntPtr.Zero, 3, 0, IntPtr.Zero);
		output = CreateFileW("CONOUT$", 0xC0000000, 3, IntPtr.Zero, 3, 0, IntPtr.Zero);
		return pi.pid;
	}
	public static void Leave() { CloseHandle(input); CloseHandle(output); FreeConsole(); }
	public static void Type(string text) {
		Input[] keys = new Input[text.Length * 2];
		for (int i = 0; i < text.Length; ++i) {
			keys[2 * i].type = 1; keys[2 * i].down = 1; keys[2 * i].repeat = 1; keys[2 * i].letter = text[i]; keys[2 * i].key = (short)(text[i] == '\r' ? 13 : 0);
			keys[2 * i + 1] = keys[2 * i]; keys[2 * i + 1].down = 0;
		}
		int done; if (!WriteConsoleInputW(input, keys, keys.Length, out done)) throw new Exception("type " + Marshal.GetLastWin32Error());
	}
	public static void Break() { GenerateConsoleCtrlEvent(0, 0); }
	// закрытие касается всех, кто в окне, поэтому сначала выйти самим
	public static void Close() { IntPtr window = GetConsoleWindow(); Leave(); PostMessageW(window, 0x10, IntPtr.Zero, IntPtr.Zero); }
	// цвет первой буквы этих слов: 7 — обычный, 3 — голубой, 8 — серый, 9 — синий, 10 — зелёный, 11 — бирюзовый, 12 — красный, 13 — фиолетовый, 14 — жёлтый. Берётся последнее место, где они есть
	public static int Colour(string what) {
		Info info; if (!GetConsoleScreenBufferInfo(output, out info)) return -1;
		StringBuilder text = new StringBuilder(info.w + 1); short[] one = new short[1]; int done;
		for (int y = info.cy; y >= 0; --y) {
			text.Length = 0; ReadConsoleOutputCharacterW(output, text, info.w, y << 16, out done);
			int x = text.ToString().IndexOf(what);
			if (x >= 0 && ReadConsoleOutputAttribute(output, one, 1, y << 16 | x, out done)) return one[0] & 15;
		}
		return -1;
	}
	// всё, что на экране, строками
	public static string Read() {
		Info info; if (!GetConsoleScreenBufferInfo(output, out info)) return "";
		StringBuilder all = new StringBuilder(), text = new StringBuilder(info.w + 1);
		for (int y = 0; y <= info.cy; ++y) { int done; text.Length = 0; ReadConsoleOutputCharacterW(output, text, info.w, y << 16, out done); all.Append(text.ToString(0, Math.Min(done, text.Length)).TrimEnd()).Append('\n'); }
		return all.ToString();
	}
}
'@
$script:failed = 0
$started = New-Object System.Collections.ArrayList
$out = [Console]::Out
function Test-That([bool]$Ok, [string]$What) { if ($Ok) { $out.WriteLine("ok    $What") } else { $script:failed++; $out.WriteLine("FAIL  $What`r`n" + [Screen]::Read().TrimEnd()) } }
function Wait-For([string]$Pattern, [int]$Seconds = 15) {
	$end = (Get-Date).AddSeconds($Seconds)
	while ((Get-Date) -lt $end) { if ([Screen]::Read() -match $Pattern) { return $true }; Start-Sleep -Milliseconds 50 }
	$false
}
function Start-Node([string]$Ini, [string]$Words = '') {
	$id = [Screen]::Start("`"$Sldn`" --config-file `"$Dir\$Ini.ini`" $Words", $Dir)
	$script:p = Get-Process -Id $id; [void]$script:p.Handle; [void]$started.Add($script:p)
}
function Test-Gone { $ok = $script:p.WaitForExit(15000); [Screen]::Leave(); $ok }
function Get-Log([string]$Node) { (Get-ChildItem "$Dir\$Node\log\*.txt" | ForEach-Object { Get-Content $_ -Encoding UTF8 -Raw }) -join '' }
function Set-Node([int]$Number, [string]$Friends) {
	$at = $Port + 10 * $Number
	[IO.File]::WriteAllText("$Dir\n$Number.ini", "[node]`r`nfolder=$Dir\node$Number`r`n[net]`r`ntestnet=1`r`nlisten=$at`r`n$Friends`r`n[rpc]`r`nlisten=$($at + 1)`r`n")
}

try {
	if (Test-Path $Dir) { Remove-Item $Dir -Recurse -Force }
	[void](New-Item -ItemType Directory $Dir)
	Set-Node 1 ''
	Set-Node 2 "friends=127.0.0.1:$($Port + 10)"

	Start-Node 'new'
	Test-That ((Wait-For 'Where may this node keep its chain') -and (Wait-For '(?m)^>')) 'without a folder it tells what is missing and stays'
	[Screen]::Type("exit`r")
	Test-That ((Test-Gone) -and (Test-Path "$Dir\new.ini")) 'and leaves'

	# папка, где лежит цепочка sldd: первое, что туда просится
	[void](New-Item -ItemType Directory "$Dir\theirs")
	[IO.File]::WriteAllText("$Dir\theirs\chain.data", 'x')
	[IO.File]::WriteAllText("$Dir\theirs.ini", "[node]`r`nfolder=$Dir\theirs`r`n[net]`r`ntestnet=1`r`n")
	Start-Node 'theirs'
	Test-That ((Wait-For 'theirs is the folder of sldd') -and (Wait-For 'theirs\\sldn is empty yet') -and (Wait-For '(?m)^>') -and @(Get-ChildItem "$Dir\theirs").Count -eq 2) 'in the folder of sldd the node keeps to a folder of its own'
	[Screen]::Type("exit`r"); [void](Test-Gone)

	Start-Node 'n1'
	Test-That (Wait-For 'is empty yet') 'without words the node starts: it tells of its chain'
	Test-That ([Screen]::Read() -match '^sldn \d+\.\d+\.\d+, built 20\d\d-') 'the first line tells what program it is'
	Test-That ((Wait-For "Listening on 127\.0\.0\.1:$($Port + 10)") -and (Wait-For "Wallets are answered on 127\.0\.0\.1:$($Port + 11)")) 'the network is on, wallets are answered'
	[Screen]::Type("mine $Miner 1`r")
	Test-That ((Wait-For 'A new block of our own, 4' 60) -and (Wait-For '(?m)^>\s*\z')) 'it mines, and what it tells does not wipe the prompt away'
	Test-That ([Screen]::Colour('A new block of our own') -eq 13 -and [Screen]::Colour('Listening on') -eq 10 -and [Screen]::Colour('It is the test') -eq 14 -and [Screen]::Colour('Settings:') -eq 3) 'a step is light blue, what has come off is green, a block of our own is violet, what is worth a look is yellow'
	[Screen]::Type("mine off`r"); [Screen]::Type("status`r")
	Test-That (Wait-For 'payments wait\s+0') 'it answers commands meanwhile'
	[Screen]::Type("connects`r")
	Test-That (Wait-For 'way  alive') 'connects shows the neighbours'
	[Screen]::Type("nonsense`r")
	Test-That ((Wait-For 'Unknown command') -and [Screen]::Colour('Unknown command') -eq 12) 'a mistake is red'
	# вторая копия с теми же настройками: окно одно, поэтому у неё вместо клавиатуры — строка
	$second = "status`r`nexit`r`n" | & $Sldn --config-file "$Dir\n1.ini" | Out-String
	Test-That ($second -match 'Another node is running' -and $second -match 'go to that node' -and $second -match 'payments wait') 'the second copy tells that the node works already, and its commands go there'
	[Screen]::Type("exit`r")
	Test-That ((Test-Gone) -and $script:p.ExitCode -eq 0 -and (Get-Log 'node1') -match 'sldn \d+\.\d+\.\d+, built [\s\S]*Settings:[\s\S]*ok     block  A new block of our own, 4[\s\S]*The node stops') 'exit stops it, and the journal has it all'

	Start-Node 'n1'
	Test-That (Wait-For 'The chain: \d+ blocks, the last one is of 20') 'the next start goes on with the chain'
	# пока сеть не включена, закрывать нечего, и Windows снимает программу сама
	[void](Wait-For 'Wallets are answered')
	[Screen]::Break()
	Test-That ((Test-Gone) -and ([regex]::Matches((Get-Log 'node1'), 'The node stops')).Count -eq 2) 'Ctrl+C stops it properly'

	Start-Node 'n1'
	[void](Wait-For 'Wallets are answered')
	$at = Get-Date
	[Screen]::Close()
	Test-That ($script:p.WaitForExit(15000) -and ((Get-Date) - $at).TotalSeconds -lt 5 -and ([regex]::Matches((Get-Log 'node1'), 'The node stops')).Count -eq 3) 'so does closing the window'

	Start-Node 'n1' 'run'
	[void](Wait-For 'Wallets are answered')
	[Screen]::Close()
	Test-That ($script:p.WaitForExit(15000) -and (Get-Log 'node1') -match 'The node has stopped\s*\z') 'and without a prompt too'

	# в окне — первый узел, а второй приходит к нему гостем
	$guest = Start-Process $Sldn -ArgumentList '--config-file', "$Dir\n2.ini", 'run' -PassThru -WindowStyle Hidden -RedirectStandardOutput "$Dir\n2.out"
	[void]$started.Add($guest)
	Start-Node 'n1'
	[void](Wait-For 'came to us'); [Screen]::Type("connects`r")
	Test-That ((Wait-For 'in   \d') -and [Screen]::Colour('in   ') -eq 11) 'who has come by himself is of another colour'
	[Screen]::Type("exit`r"); [void](Test-Gone)
	$guest.Kill(); [void]$guest.WaitForExit(5000)

	$first = Start-Process $Sldn -ArgumentList '--config-file', "$Dir\n1.ini", 'run' -PassThru -WindowStyle Hidden -RedirectStandardOutput "$Dir\n1.out"
	[void]$started.Add($first)
	Start-Node 'n2'
	Test-That ((Wait-For 'Caught up with 127\.0\.0\.1' 30) -and (Wait-For '(?m)^>\s*\z')) 'another node finds the first one and takes its chain by itself'
	[Screen]::Type("connects`r")
	Test-That ((Wait-For 'out  \d') -and [Screen]::Colour('out  ') -eq 10) 'than who has been called'
	[Screen]::Type("net off`r")
	Test-That (Wait-For 'The node stops') 'the network can be switched off'
	[Screen]::Type("net`r")
	Test-That (Wait-For 'The node stops[\s\S]*Listening') 'and on again'
	[Screen]::Type("exit`r"); [void](Test-Gone)

	Start-Node 'n2' 'offline'
	[void](Wait-For '(?m)^>'); [Screen]::Type("info`r")
	Test-That ((Wait-For 'blocks\s+\d') -and [Screen]::Read() -notmatch 'Listening') 'offline is the prompt without the network'
	[Screen]::Break()
	Test-That (Test-Gone) 'Ctrl+C leaves it too'
}
catch { $script:failed++; $out.WriteLine("$_ $($_.ScriptStackTrace)") }
finally { foreach ($x in $started) { if (-not $x.HasExited) { & taskkill.exe /PID $x.Id /T /F | Out-Null } } }
exit $script:failed
