//----------------------------------------------------------------------------------------------------------------------
// sldn.service — узел без человека: в окне без приглашения или службой Windows
//----------------------------------------------------------------------------------------------------------------------
// Узел полезен, пока работает, а работать он должен и тогда, когда никто не вошёл в Windows. Для этого есть службы.
//
//	sldn run				сеть и всё остальное из ini, но без приглашения; Ctrl+C — закончить
//	sldn service install	поставить службой и запустить. Нужны права администратора, как и для следующих двух
//	sldn service remove		остановить и снять
//	sldn service start, stop
//	sldn service status
//	sldn service run		так её запускает сама Windows
//
// УЧЁТНАЯ ЗАПИСЬ. Узел весь день слушает чужих, и если в нём найдётся дыра, получить через неё весь компьютер было бы слишком дорого. Поэтому служба работает не от имени
// системы, а под своей записью NT SERVICE\sldn. Windows заводит её сама, войти под ней нельзя, а права у неё только на папку узла.
//
// ЖУРНАЛ — в папке узла, log\ГОД-МЕСЯЦ-ДЕНЬ.txt.
//----------------------------------------------------------------------------------------------------------------------
unit sldn.service;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
// False — слова не об этом. _Code — код выхода программы
function RunWithoutPrompt(const _Words: TArray<string>; out _Code: Integer): Boolean;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
uses
	Winapi.Windows,
	Winapi.WinSvc,
	System.SysUtils,
	System.IOUtils,
	sldn.console,
	z.u.exec,
	z.u.log.richedit,
	z.u.log.disk,
	z.u.winsvc;
//----------------------------------------------------------------------------------------------------------------------
const
	SERVICE_NAME = 'sldn';
	ACCOUNT = 'NT SERVICE\sldn';
	LOG_MASK = 'log\%Y-%m-%d.txt';
	START_MS = 10*60*1000;                 // базу прежнего вида один раз пересчитывают, а это минуты
	STOP_MS = 2*60*1000;
	WAIT_MS = 30000;
	ERROR_NOT_BY_WINDOWS = 1063;           // ERROR_FAILED_SERVICE_CONTROLLER_CONNECT, в Delphi её нет
//----------------------------------------------------------------------------------------------------------------------
resourcestring
	S_TITLE = 'Soldo node (Delphi)';
	S_TEXT = 'Keeps the chain of the Soldo coin and talks to other nodes';
	S_USAGE = 'sldn service install | remove | start | stop | status';
	S_STARTED = 'The node starts';
	S_STOPPED = 'The node has stopped';
	S_FAILED = 'ERROR %s: %s';
	S_BY_WINDOWS = 'It is Windows who starts it so. In a window: sldn run';
	S_NEED_ADMIN = 'Run it as administrator';
	S_NO_NODE = 'Write the folder of the node into the settings first: [node] folder=';
	S_NO_RIGHTS = 'The service has no rights to the folder %s: %s';
	S_STATE = 'Service %s: %s';
	S_ERROR = '%s: %s';
	S_LOG = 'Its log is in %s';
//----------------------------------------------------------------------------------------------------------------------
var
	Stop: THandle;                         // пора заканчивать
	Handle: SERVICE_STATUS_HANDLE;
//----------------------------------------------------------------------------------------------------------------------
// Работать, пока не попросят остановиться. _Ready — узел поднялся
procedure Work(_IsEcho: Boolean; const _Ready: TProc);
var
	console: TzNodeConsole;
	log: TzFileLog;
begin
	log:=nil;
	console:=TzNodeConsole.Create;
	try
		if console.NodeFolder='' then raise Exception.Create(S_NO_NODE);
		TDirectory.CreateDirectory(TPath.Combine(console.NodeFolder, 'log'));
		log:=TzFileLog.Create(TPath.Combine(console.NodeFolder, LOG_MASK));
		// у службы окна нет, и писать в него — ошибка
		if not _IsEcho then log.LevelEcho:=oLNone;
		log.Write(S_STARTED);
		try
			console.OnLine:=
				procedure(_Line: string)
				begin
					log.Write(_Line);
				end;
			console.OnStop:=
				procedure
				begin
					SetEvent(Stop);
				end;
			console.OpenNet;
			if Assigned(_Ready) then _Ready();
			WaitForSingleObject(Stop, INFINITE);
		except
			on e: Exception do
				begin
					log.Write(Format(S_FAILED, [e.ClassName, e.Message]), olErr);
					raise;
				end;
		end;
	finally
		console.Free;
		if log<>nil then log.Write(S_STOPPED);
		log.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// В ОКНЕ
//----------------------------------------------------------------------------------------------------------------------
function OnCtrl(_Kind: DWORD): BOOL; stdcall;
begin
	SetEvent(Stop);
	Result:=True;
end;
//----------------------------------------------------------------------------------------------------------------------
function RunInWindow: Integer;
begin
	Result:=0;
	SetConsoleCtrlHandler(@OnCtrl, True);
	try
		Work(True, nil);
	except
		on e: Exception do
			begin
				Writeln(e.Message);
				Result:=2;
			end;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// СЛУЖБОЙ
//----------------------------------------------------------------------------------------------------------------------
procedure Report(_State, _WaitMs, _Code: DWORD);
var
	status: SERVICE_STATUS;
begin
	status:=Default(SERVICE_STATUS);
	status.dwServiceType:=SERVICE_WIN32_OWN_PROCESS;
	status.dwCurrentState:=_State;
	status.dwWaitHint:=_WaitMs;
	status.dwWin32ExitCode:=_Code;
	if _State=SERVICE_RUNNING then status.dwControlsAccepted:=SERVICE_ACCEPT_STOP or SERVICE_ACCEPT_SHUTDOWN;
	SetServiceStatus(Handle, status);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure OnControl(_Code: DWORD); stdcall;
begin
	if (_Code<>SERVICE_CONTROL_STOP) and (_Code<>SERVICE_CONTROL_SHUTDOWN) then Exit;
	Report(SERVICE_STOP_PENDING, STOP_MS, 0);
	SetEvent(Stop);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure ServiceMain(_Count: DWORD; _Words: Pointer); stdcall;
begin
	Handle:=RegisterServiceCtrlHandler(SERVICE_NAME, @OnControl);
	if Handle=0 then Exit;
	Report(SERVICE_START_PENDING, START_MS, 0);
	try
		Work(False,
			procedure
			begin
				Report(SERVICE_RUNNING, 0, 0);
			end);
		Report(SERVICE_STOPPED, 0, 0);
	except
		// причина уже в журнале; ненулевой код — чтобы Windows запустила ещё раз
		on Exception do Report(SERVICE_STOPPED, 0, ERROR_SERVICE_SPECIFIC_ERROR);
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function RunByWindows: Integer;
var
	table: array[0..1] of SERVICE_TABLE_ENTRY;
begin
	FillChar(table, SizeOf(table), 0);
	table[0].lpServiceName:=SERVICE_NAME;
	table[0].lpServiceProc:=@ServiceMain;
	if StartServiceCtrlDispatcher(table[0]) then Exit(0);
	if GetLastError=ERROR_NOT_BY_WINDOWS then Writeln(S_BY_WINDOWS);
	Result:=2;
end;
//----------------------------------------------------------------------------------------------------------------------
// ПОСТАВИТЬ И СНЯТЬ
//----------------------------------------------------------------------------------------------------------------------
procedure CheckCode(const _What: string; _Code: DWORD);
var
	text: string;
begin
	if _Code=0 then Exit;
	text:=SysErrorMessage(_Code);
	if _Code=ERROR_ACCESS_DENIED then text:=text+'. '+S_NEED_ADMIN;
	raise Exception.CreateFmt(S_ERROR, [_What, text]);
end;
//----------------------------------------------------------------------------------------------------------------------
// Своя запись вместо системной. Пароля у неё нет, его и не спрашивают
procedure UseOwnAccount;
var
	manager, service: SC_HANDLE;
	code: DWORD;
begin
	manager:=OpenSCManager(nil, nil, SC_MANAGER_CONNECT);
	if manager=0 then CheckCode(SERVICE_NAME, GetLastError);
	service:=OpenService(manager, SERVICE_NAME, SERVICE_CHANGE_CONFIG);
	code:=0;
	if (service=0) or not ChangeServiceConfig(service, SERVICE_NO_CHANGE, SERVICE_NO_CHANGE, SERVICE_NO_CHANGE, nil, nil, nil, nil, ACCOUNT, nil, nil) then code:=GetLastError;
	if service<>0 then CloseServiceHandle(service);
	CloseServiceHandle(manager);
	CheckCode(ACCOUNT, code);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure Allow(const _Folder, _Rights: string);
var
	text: string;
	code: Cardinal;
begin
	if _Folder='' then Exit;
	if (zExec(TPath.Combine(TPath.Combine(GetEnvironmentVariable('SystemRoot'), 'System32'), 'icacls.exe'),
		Format('"%s" /grant "%s:(OI)(CI)%s" /Q', [ExcludeTrailingPathDelimiter(_Folder), ACCOUNT, _Rights]), '', 600000, text, code)<>xrDone) or (code<>0)
	then
		raise Exception.CreateFmt(S_NO_RIGHTS, [_Folder, text.Trim]);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure Install;
var
	console: TzNodeConsole;
	folder, old: string;
begin
	console:=TzNodeConsole.Create;
	try
		folder:=console.NodeFolder;
		old:=console.OldFolder;
	finally
		console.Free;
	end;
	if folder='' then raise Exception.Create(S_NO_NODE);
	TDirectory.CreateDirectory(folder);
	CheckCode(SERVICE_NAME, SvcInstall(SERVICE_NAME, S_TITLE, S_TEXT, '"'+ParamStr(0)+'" service run'));
	UseOwnAccount;
	SvcSetFailureOnError(SERVICE_NAME, True);
	// запись появилась вместе со службой, и права ей даём только теперь
	Allow(folder, 'M');
	Allow(old, 'RX');
	Allow(ExtractFilePath(ParamStr(0))+'INI', 'RX');
	CheckCode(SERVICE_NAME, SvcStart(SERVICE_NAME, WAIT_MS));
	Writeln(Format(S_LOG, [TPath.Combine(folder, 'log')]));
end;
//----------------------------------------------------------------------------------------------------------------------
function ShowState: Integer;
var
	state: TzSvcState;
	path: string;
begin
	CheckCode(SERVICE_NAME, SvcQuery(SERVICE_NAME, state, path));
	Writeln(Format(S_STATE, [SERVICE_NAME, SvcStateText(state)]));
	Result:=Ord(state<>svcRunning);
end;
//----------------------------------------------------------------------------------------------------------------------
function RunWithoutPrompt(const _Words: TArray<string>; out _Code: Integer): Boolean;
var
	what: string;
begin
	_Code:=0;
	Result:=True;
	if (Length(_Words)=1) and SameText(_Words[0], 'run')
	then
		begin
			_Code:=RunInWindow;
			Exit;
		end;
	if (_Words=nil) or not SameText(_Words[0], 'service') then Exit(False);
	what:='';
	if Length(_Words)=2 then what:=LowerCase(_Words[1]);
	try
		if what='run' then _Code:=RunByWindows
		else if what='install'
		then
			begin
				Install;
				_Code:=ShowState;
			end
		else if what='remove' then CheckCode(SERVICE_NAME, SvcUninstall(SERVICE_NAME, STOP_MS))
		else if what='start' then CheckCode(SERVICE_NAME, SvcStart(SERVICE_NAME, WAIT_MS))
		else if what='stop' then CheckCode(SERVICE_NAME, SvcStop(SERVICE_NAME, STOP_MS))
		else if what='status' then _Code:=ShowState
		else
			begin
				Writeln(S_USAGE);
				_Code:=2;
			end;
	except
		on e: Exception do
			begin
				Writeln(e.Message);
				_Code:=2;
			end;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
initialization
	Stop:=CreateEvent(nil, True, False, nil);
//----------------------------------------------------------------------------------------------------------------------
finalization
	CloseHandle(Stop);
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
