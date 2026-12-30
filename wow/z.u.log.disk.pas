//----------------------------------------------------------------------------------------------------------------------
// АБВГД - проверка кодировки
//----------------------------------------------------------------------------------------------------------------------
// z.u.log.disk - файловый лог для служб и консольных хостов.
//
// Зачем: TZRichEditLog пишет в TRichEdit, а у службы окна нет вовсе. Интерфейс сделан таким,
// чтобы подписываться на то же событие протокола (OnStringOut) — тогда источник строк один,
// а куда они лягут, решает хост.
//
// ДВА УРОВНЯ, НЕ ОДИН: файл и консоль фильтруются отдельно. В консоли обычно нужно всё
// (её для того и открывают), в файле — только существенное, иначе за сутки набегает мусор,
// в котором не найти ошибку.
//
// ИМЯ ФАЙЛА — маска со strftime-подстановками (%Y %m %d %H %M %S, %% — сам процент).
// Период обнуления задаётся отдельно (H/D/W/M/Y/N): по нему считается ключ периода, и как только
// ключ сменился, имя пересчитывается заново. Маска и период должны быть согласованы — маска
// без %d при суточном периоде даст один и тот же файл, и обнуления не будет; это выбор
// пишущего, а не ошибка логгера.
//
// Файл открывается и закрывается на каждую строку: поток редкий (десятки строк в минуту),
// зато после падения в файле остаётся всё, что успело записаться, а не то, что уцелело в буфере.
//----------------------------------------------------------------------------------------------------------------------
unit z.u.log.disk;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils,
	System.Classes,
	System.SyncObjs,
	System.DateUtils,
	System.IOUtils,
	z.u.log.richedit;   // TOutputLevel — тип уровня общий с оконным логом
//----------------------------------------------------------------------------------------------------------------------
type
//   Период обнуления файла. lrNone — не обнулять никогда (имя без временных масок).
	TzLogRotate = (lrNone, lrHour, lrDay, lrWeek, lrMonth, lrYear);
//----------------------------------------------------------------------------------------------------------------------
type TzFileLog = class
private
	FLock:      TCriticalSection;   // строки приходят из потока сокетов, файл один
	FMask:      string;             // путь с масками, как задан в ini
	FFileName:  string;             // он же, раскрытый на текущий период
	FPeriodKey: string;             // ключ периода: сменился — сменился файл
	FRotate:    TzLogRotate;
	FLevelFile: TOutputLevel;
	FLevelEcho: TOutputLevel;
	procedure EnsureFile;
	procedure DoWrite(const _Msg: string; _Level: TOutputLevel; _Echo: Boolean);
	function  PeriodKey: string;
	function  LevelTag(_Level: TOutputLevel): string;
public
//   _Mask — путь с масками; относительный считается от папки exe.
	constructor Create(const _Mask: string; _Rotate: TzLogRotate = lrDay);
	destructor Destroy; override;

	procedure Write(const _Msg: string; _Level: TOutputLevel = olInfo);
//NEW: 2026-12-05  ТОЛЬКО В ФАЙЛ (digga): строка, которую уже показал в консоли другой лог, — сюда без эха, иначе в окне
//   она вышла бы дважды (ошибки туннеля пишутся и в его лог, и в общий).
	procedure WriteFile(const _Msg: string; _Level: TOutputLevel = olInfo);
	// подписка на TzProtocolGeneralCS.OnStringOut — сигнатура обязана совпадать
	procedure StringOut(Sender: TObject; const _Str: string; _Level: TOutputLevel);

//   Уровень: пишем то, что не подробнее заданного (перечисление идёт от olCmd к olTrace).
//   oLNone гасит канал целиком.
	property LevelFile: TOutputLevel read FLevelFile write FLevelFile;
	property LevelEcho: TOutputLevel read FLevelEcho write FLevelEcho;
	property FileName:  string read FFileName;
end;
//----------------------------------------------------------------------------------------------------------------------
// Разбор значений из ini — рядом с логгером, чтобы хосты не повторяли это каждый у себя.
//   Уровень: 0=тишина 1=cmd 2=+ok 3=+err 4=+info 5=+debug 6=+trace
function  LogLevelFromInt(_Value: Integer; _Default: TOutputLevel = olInfo): TOutputLevel;
//   Период: H D W M Y, всё прочее (в т.ч. N и пусто) — не обнулять
function  LogRotateFromStr(const _S: string; _Default: TzLogRotate = lrDay): TzLogRotate;
//   Раскрыть strftime-маски по указанному времени
function  ExpandLogMask(const _Mask: string; _When: TDateTime): string;
//NEW: 2026-12-09  (digga, этап 12) СРОК ХРАНЕНИЯ. TzFileLog старые файлы не удаляет, и у службы, которая живёт годами, папка
//   логов растёт без конца. Удаляются файлы той же маски (имя должно подходить к маске целиком: %Y — 4 цифры, %m %d %H %M %S —
//   по 2, прочее — как написано, без учёта регистра), изменённые раньше _KeepDays дней назад; _Current (файл, который пишется
//   сейчас) — никогда. Маска с подстановкой в имени папки — не трогаем вовсе (обходить дерево ради лога незачем). _KeepDays<=0 —
//   ничего. Результат — сколько удалено; что не удалилось (занят) — уйдёт в следующий раз.
function  zLogPrune(const _Mask: string; _KeepDays: Integer; const _Current: string = ''): Integer;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
uses
	System.RegularExpressions,
	z.u.env;
//----------------------------------------------------------------------------------------------------------------------
function LogLevelFromInt(_Value: Integer; _Default: TOutputLevel = olInfo): TOutputLevel;
begin
	if (_Value < Ord(Low(TOutputLevel))) or (_Value > Ord(High(TOutputLevel)))
		then Result := _Default
		else Result := TOutputLevel(_Value);
end;
//----------------------------------------------------------------------------------------------------------------------
function LogRotateFromStr(const _S: string; _Default: TzLogRotate = lrDay): TzLogRotate;
var c: Char;
begin
	if Trim(_S) = '' then Exit(_Default);
	c := UpCase(Trim(_S)[1]);
	case c of
		'H': Result := lrHour;
		'D': Result := lrDay;
		'W': Result := lrWeek;
		'M': Result := lrMonth;
		'Y': Result := lrYear;
		'N': Result := lrNone;
	else
		Result := _Default;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function ExpandLogMask(const _Mask: string; _When: TDateTime): string;
// Свой разбор, а не FormatDateTime: в маске из ini живут strftime-обозначения (%Y-%m-%d),
// и переучивать пользователя на дельфийские шаблоны ради одной строки конфига незачем.
// Всё, что не является известной парой, остаётся как есть — путь не должен портиться молча.
var
	i: Integer;
	ch: Char;
	y, mo, d, h, mi, s, ms: Word;
begin
	DecodeDate(_When, y, mo, d);
	DecodeTime(_When, h, mi, s, ms);

	Result := '';
	i := 1;
	while i <= Length(_Mask) do
		begin
			if (_Mask[i] = '%') and (i < Length(_Mask)) then
				begin
					ch := _Mask[i + 1];
					case ch of
						'Y': begin Result := Result + Format('%.4d', [y]);  Inc(i, 2); Continue; end;
						'm': begin Result := Result + Format('%.2d', [mo]); Inc(i, 2); Continue; end;
						'd': begin Result := Result + Format('%.2d', [d]);  Inc(i, 2); Continue; end;
						'H': begin Result := Result + Format('%.2d', [h]);  Inc(i, 2); Continue; end;
						'M': begin Result := Result + Format('%.2d', [mi]); Inc(i, 2); Continue; end;
						'S': begin Result := Result + Format('%.2d', [s]);  Inc(i, 2); Continue; end;
						'%': begin Result := Result + '%';                  Inc(i, 2); Continue; end;
					end;
				end;
			Result := Result + _Mask[i];
			Inc(i);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
constructor TzFileLog.Create(const _Mask: string; _Rotate: TzLogRotate = lrDay);
begin
	inherited Create;
	FLock      := TCriticalSection.Create;
	FRotate    := _Rotate;
	FLevelFile := olInfo;
	FLevelEcho := oLNone;   // молчим, пока хост не попросит: у службы экрана нет
	FPeriodKey := '';

	FMask := Trim(_Mask);
	if FMask = '' then FMask := TPath.Combine(TzEnv.LogFolder, TzEnv.ExeBaseName + '-%Y-%m-%d.log');
//   относительный путь считаем от папки exe: у службы текущий каталог — system32
	if not TPath.IsPathRooted(FMask) then FMask := TPath.Combine(TzEnv.ExeFolder, FMask);
end;
//----------------------------------------------------------------------------------------------------------------------
destructor TzFileLog.Destroy;
begin
	FLock.Free;
	inherited;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzFileLog.PeriodKey: string;
var
	n: TDateTime;
	y, mo, d, h, mi, s, ms: Word;
begin
	n := Now;
	DecodeDate(n, y, mo, d);
	DecodeTime(n, h, mi, s, ms);
	case FRotate of
		lrHour:  Result := Format('%.4d%.2d%.2d%.2d', [y, mo, d, h]);
		lrDay:   Result := Format('%.4d%.2d%.2d', [y, mo, d]);
		lrWeek:  Result := Format('%.4dW%.2d', [YearOf(n), WeekOfTheYear(n)]);
		lrMonth: Result := Format('%.4d%.2d', [y, mo]);
		lrYear:  Result := Format('%.4d', [y]);
	else
		Result := 'none';
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzFileLog.EnsureFile;
var key, dir: string;
begin
	key := PeriodKey;
	if (key = FPeriodKey) and (FFileName <> '') then Exit;

	FPeriodKey := key;
	FFileName  := ExpandLogMask(FMask, Now);

	dir := ExtractFilePath(FFileName);
	if (dir <> '') and (not TDirectory.Exists(dir)) then
		try TDirectory.CreateDirectory(dir); except end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzFileLog.LevelTag(_Level: TOutputLevel): string;
begin
	case _Level of
		olCmd:   Result := 'CMD';
		olOk:    Result := 'OK ';
		olErr:   Result := 'ERR';
		olDebug: Result := 'DBG';
		olTrace: Result := 'TRC';
	else
		Result := 'INF';
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzFileLog.Write(const _Msg: string; _Level: TOutputLevel = olInfo);
begin
	DoWrite(_Msg, _Level, True);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzFileLog.WriteFile(const _Msg: string; _Level: TOutputLevel = olInfo);
begin
	DoWrite(_Msg, _Level, False);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzFileLog.DoWrite(const _Msg: string; _Level: TOutputLevel; _Echo: Boolean);
var
	line: string;
	toFile, toEcho: Boolean;
	attempt: Integer;
begin
//   oLNone у канала = канал выключен; oLNone у строки = служебная строка, пишем всегда
	toFile := (FLevelFile <> oLNone) and ((_Level = oLNone) or (Ord(_Level) <= Ord(FLevelFile)));
	toEcho := _Echo and (FLevelEcho <> oLNone) and ((_Level = oLNone) or (Ord(_Level) <= Ord(FLevelEcho)));
	if not (toFile or toEcho) then Exit;

//UPD: 2026-08-16  ПОЛНАЯ ДАТА В КАЖДОЙ СТРОКЕ. Одного времени мало: при LogStart=W/M/Y в файле
//   лежат разные сутки, да и вырванный кусок лога в переписке должен читаться сам по себе.
	line := FormatDateTime('yyyy-mm-dd hh:nn:ss.zzz', Now) + '  ' + LevelTag(_Level) + '  ' + _Msg;

	FLock.Enter;
	try
		if toFile then
			begin
				EnsureFile;
//UPD: 2026-12-05  ТРИ ПОПЫТКИ. Файл бывает занят мгновение (антивирус, чужое чтение лога), и строка
//   терялась молча — строка дороже 10 мс задержки (digga, пробник sockstest терял строки под нагрузкой).
				for attempt := 1 to 3 do
					try
						TFile.AppendAllText(FFileName, line + sLineBreak, TEncoding.UTF8);
						Break;
					except
						// лог не имеет права ронять сервер: диск полон, файл занят — молчим
						if attempt < 3 then Sleep(5);
					end;
			end;
//   IsConsole не спрашиваем: exe собран как GUI (служба), консоль хост выделяет сам
//   через AllocConsole и переоткрывает Output. Признак — только уровень канала.
		if toEcho then
			try System.Writeln(line); except end;
	finally
		FLock.Leave;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzFileLog.StringOut(Sender: TObject; const _Str: string; _Level: TOutputLevel);
begin
	Write(_Str, _Level);
end;
//----------------------------------------------------------------------------------------------------------------------
//NEW: 2026-12-09  срок хранения файлов лога
function zLogPrune(const _Mask: string; _KeepDays: Integer; const _Current: string = ''): Integer;
var
	mask, dir, name, pattern, rx, f: string;
	i: Integer;
	ch: Char;
	edge: TDateTime;
begin
	Result := 0;
	if _KeepDays <= 0 then Exit;
	mask := Trim(_Mask);
	if mask = '' then Exit;
	if not TPath.IsPathRooted(mask) then mask := TPath.Combine(TzEnv.ExeFolder, mask);
	dir  := ExtractFilePath(mask);
	name := ExtractFileName(mask);
	if (Pos('%', dir) > 0) or (name = '') or (not TDirectory.Exists(dir)) then Exit;
//   Шаблон для перечисления — грубый (подстановки — *), а сверка — точная, регулярным выражением: «%Y.log» иначе
//   прихватил бы любой *.log этой папки
	pattern := '';
	rx := '^';
	i := 1;
	while i <= Length(name) do
		begin
			ch := name[i];
			if (ch = '%') and (i < Length(name)) then
				begin
					case name[i + 1] of
						'Y': begin pattern := pattern + '*'; rx := rx + '\d{4}'; Inc(i, 2); Continue; end;
						'm', 'd', 'H', 'M', 'S': begin pattern := pattern + '*'; rx := rx + '\d{2}'; Inc(i, 2); Continue; end;
						'%': begin pattern := pattern + '%'; rx := rx + '%'; Inc(i, 2); Continue; end;
					end;
				end;
			pattern := pattern + ch;
			if CharInSet(ch, ['\', '.', '+', '*', '?', '(', ')', '[', ']', '{', '}', '^', '$', '|']) then rx := rx + '\' + ch
			else rx := rx + ch;
			Inc(i);
		end;
	rx := rx + '$';
//   маска без подстановок — один файл навсегда: удалять нечего
	if Pos('*', pattern) = 0 then Exit;
	edge := Now - _KeepDays;
	for f in TDirectory.GetFiles(dir, pattern) do
		begin
			if SameText(f, _Current) then Continue;
			if not TRegEx.IsMatch(ExtractFileName(f), rx, [roIgnoreCase]) then Continue;
			try
				if TFile.GetLastWriteTime(f) >= edge then Continue;
				TFile.Delete(f);
				Inc(Result);
			except
				// занят или нет прав — в следующий раз
			end;
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
