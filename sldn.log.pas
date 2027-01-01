//----------------------------------------------------------------------------------------------------------------------
// sldn.log — журнал узла: файл на каждый день в папке log
//----------------------------------------------------------------------------------------------------------------------
// Пишут сюда все потоки, поэтому на строке замок. Файл открывается и закрывается на каждую строку: их десятки в минуту, зато после падения в нём есть всё до последнего слова.
// Тон строки (soldo.tone) в файле становится словом: step, ok, WARN, ERROR. По нему беду находят поиском, не читая всего.
//
// Журнал не имеет права уронить узел: диск полон или файл занят — строка пропадёт, а узел работает дальше.
//----------------------------------------------------------------------------------------------------------------------
unit sldn.log;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SyncObjs;
//----------------------------------------------------------------------------------------------------------------------
type
	TzNodeLog = class
	private
		FFolder: string;
		FIsEcho: Boolean;
		FDays: Integer;
		FDay: string;                      // сегодняшнее имя файла: сменилось — пора убрать старые
		FLock: TCriticalSection;
		procedure Prune;
	public
		// _IsEcho — и в окно тоже. _Days — сколько дней хранить; ноль — всегда
		constructor Create(const _Folder: string; _IsEcho: Boolean; _Days: Integer);
		destructor Destroy; override;
		procedure Write(const _Text: string);
		property Folder: string read FFolder;
	end;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils,
	System.IOUtils,
	soldo.tone,
	sldn.screen;
//----------------------------------------------------------------------------------------------------------------------
const
	NAME_FORMAT = 'yyyy-mm-dd';
	MARKS: array[TzTone] of string = ('', 'step', 'ok', '', 'WARN', 'ERROR', 'ok', 'branch', '', '', '', '', '');
//----------------------------------------------------------------------------------------------------------------------
constructor TzNodeLog.Create(const _Folder: string; _IsEcho: Boolean; _Days: Integer);
begin
	inherited Create;
	FFolder:=_Folder;
	FIsEcho:=_IsEcho;
	FDays:=_Days;
	FLock:=TCriticalSection.Create;
	TDirectory.CreateDirectory(_Folder);
end;
//----------------------------------------------------------------------------------------------------------------------
destructor TzNodeLog.Destroy;
begin
	FLock.Free;
	inherited;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNodeLog.Write(const _Text: string);
var
	now_: TDateTime;
	line, day, stamp, topic, text: string;
	tone: TzTone;
	attempt: Integer;
begin
	now_:=Now;
	stamp:=FormatDateTime('yyyy-mm-dd hh:nn:ss.zzz', now_);
	ReadTold(_Text, tone, topic, text);
	line:=stamp+'  '+MARKS[tone].PadRight(7)+topic.PadRight(7)+text;
	FLock.Enter;
	try
		day:=FormatDateTime(NAME_FORMAT, now_);
		if day<>FDay
		then
			begin
				FDay:=day;
				Prune;
			end;
		// файл бывает занят мгновение: антивирус или человек, который его читает
		for attempt:=1 to 3 do
			try
				TFile.AppendAllText(TPath.Combine(FFolder, day+'.txt'), line+#13#10, TEncoding.UTF8);
				Break;
			except
				if attempt<3 then Sleep(5);
			end;
		if not FIsEcho then Exit;
		try
			ScreenWrite(ScreenLine(stamp, _Text)+#13#10);
		except
			FIsEcho:=False;                // писать больше некуда
		end;
	finally
		FLock.Leave;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// Только свои файлы, по имени: в папке может лежать и чужое
procedure TzNodeLog.Prune;
var
	name: string;
	settings: TFormatSettings;
	day: TDateTime;
begin
	if FDays<=0 then Exit;
	settings:=TFormatSettings.Invariant;
	settings.DateSeparator:='-';
	settings.ShortDateFormat:=NAME_FORMAT;
	for name in TDirectory.GetFiles(FFolder, '????-??-??.txt') do
		if TryStrToDate(TPath.GetFileNameWithoutExtension(name), day, settings) and (day<Date-FDays)
		then
			try
				TFile.Delete(name);
			except
				on EInOutError do ;        // занят: уйдёт завтра
			end;
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
