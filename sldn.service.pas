//----------------------------------------------------------------------------------------------------------------------
// sldn.service — узел без человека: в окне без приглашения или службой Windows
//----------------------------------------------------------------------------------------------------------------------
// Узел полезен, пока работает, а работать он должен и тогда, когда никто не вошёл в Windows. Для этого есть службы.
//
//	sldn run				тот же узел, что и без аргументов, но без приглашения; Ctrl+C — закончить
//	sldn service install	поставить службой и запустить. Нужны права администратора, как и для следующих двух
//	sldn service remove		остановить и снять
//	sldn service start, stop
//	sldn service status
//	sldn service run		так её запускает сама Windows
//
// УЧЁТНАЯ ЗАПИСЬ. Узел весь день слушает чужих, и если в нём найдётся дыра, получить через неё весь компьютер было бы слишком дорого. Поэтому служба работает не от имени
// системы, а под своей записью NT SERVICE\sldn. Windows заводит её сама, войти под ней нельзя, а права у неё только на папку узла.
//
// НЕСКОЛЬКО УЗЛОВ на одном компьютере: у каждого свой файл настроек, а в нём своё имя службы, [service] name=. По имени и запись.
//
//	sldn --config-file D:\Soldo\node2.ini service install
//
// ЖУРНАЛ — в папке узла, log\ГОД-МЕСЯЦ-ДЕНЬ.txt.
//----------------------------------------------------------------------------------------------------------------------
unit sldn.service;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	sldn.settings;
//----------------------------------------------------------------------------------------------------------------------
// False — слова не об этом. _Code — код выхода программы
function RunWithoutPrompt(_Settings: TzSettings; const _Words: TArray<string>; out _Code: Integer): Boolean;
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
	sldn.firewall,
	sldn.log,
	sldn.screen,
	soldo.tone,
	z.u.exec,
	z.u.winsvc;
//----------------------------------------------------------------------------------------------------------------------
const
	USUAL_NAME = 'sldn';
	ACCOUNTS = 'NT SERVICE\';
	START_MS = 10*60*1000;                 // базу прежнего вида один раз пересчитывают, а это минуты
	STOP_MS = 2*60*1000;
	WAIT_MS = 30000;
	ERROR_NOT_BY_WINDOWS = 1063;           // ERROR_FAILED_SERVICE_CONTROLLER_CONNECT, в Delphi её нет
//----------------------------------------------------------------------------------------------------------------------
resourcestring
	S_TITLE = 'Soldo node (Delphi)';
	S_TEXT = 'Keeps the chain of the Soldo coin and talks to other nodes';
	S_USAGE = 'sldn service install | remove | start | stop | status';
	S_STOPPED = 'The node has stopped';
	S_FAILED = '%s: %s';
	S_BY_WINDOWS = 'It is Windows who starts it so. In a window: sldn run';
	S_NEED_ADMIN = 'Run it as administrator';
	S_NO_NODE = 'Write the folder of the node into the settings first: [node] folder=';
	S_NO_RIGHTS = 'The service has no rights to %s: %s';
	S_STATE = 'Service %s: %s';
	S_ERROR = '%s: %s';
	S_LOG = 'Its log is in %s';
	S_WORKS_ALREADY = 'The service %s works already';
	S_FOREIGN = 'The service %s belongs to another program or to other settings: %s. Give this node a name of its own in its settings: [service] name=';
//----------------------------------------------------------------------------------------------------------------------
var
	Stop: THandle;                         // пора заканчивать
	Settings: TzSettings;                  // Windows зовёт ServiceMain сама и передать ему их не может
	ServiceName: string;
	Handle: SERVICE_STATUS_HANDLE;
//----------------------------------------------------------------------------------------------------------------------
// Работать, пока не попросят остановиться. _Ready — узел поднялся
procedure Work(_IsEcho: Boolean; const _Ready: TProc);
var
	console: TzNodeConsole;
	log: TzNodeLog;
begin
	log:=nil;
	console:=TzNodeConsole.Create(Settings);
	try
		if console.NodeFolder='' then raise Exception.Create(S_NO_NODE);
		// у службы окна нет, и писать в него — ошибка
		log:=console.NewLog(_IsEcho);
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
			if console.Trouble<>'' then raise Exception.Create(console.Trouble);
		except
			on e: Exception do
				begin
					log.Write(Told(tnError, 'node', Format(S_FAILED, [e.ClassName, e.Message])));
					raise;
				end;
		end;
	finally
		console.Free;
		if log<>nil then log.Write(Told(tnStep, 'node', S_STOPPED));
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
	// Окно закрывают: стоит вернуться, и Windows снимет программу, не дожидаясь главного потока. Пусть закончит сам, на это есть пять секунд
	if _Kind<>CTRL_C_EVENT then Sleep(INFINITE);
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
	Handle:=RegisterServiceCtrlHandler(PChar(ServiceName), @OnControl);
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
	table[0].lpServiceName:=PChar(ServiceName);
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
	if manager=0 then CheckCode(ServiceName, GetLastError);
	service:=OpenService(manager, PChar(ServiceName), SERVICE_CHANGE_CONFIG);
	code:=0;
	if (service=0) or not ChangeServiceConfig(service, SERVICE_NO_CHANGE, SERVICE_NO_CHANGE, SERVICE_NO_CHANGE, nil, nil, nil, nil, PChar(ACCOUNTS+ServiceName), nil, nil) then code:=GetLastError;
	if service<>0 then CloseServiceHandle(service);
	CloseServiceHandle(manager);
	CheckCode(ACCOUNTS+ServiceName, code);
end;
//----------------------------------------------------------------------------------------------------------------------
// _Path — папка или файл; у папки права переходят и на всё внутри
procedure Allow(const _Path, _Rights: string);
var
	text, inside: string;
	code: Cardinal;
begin
	if _Path='' then Exit;
	inside:='';
	if TDirectory.Exists(_Path) then inside:='(OI)(CI)';
	if (zExec(TPath.Combine(TPath.Combine(GetEnvironmentVariable('SystemRoot'), 'System32'), 'icacls.exe'),
		Format('"%s" /grant "%s:%s%s" /Q', [ExcludeTrailingPathDelimiter(_Path), ACCOUNTS+ServiceName, inside, _Rights]), '', 600000, text, code)<>xrDone) or (code<>0)
	then
		raise Exception.CreateFmt(S_NO_RIGHTS, [_Path, text.Trim]);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure Forbid(const _Path: string);
var
	text: string;
	code: Cardinal;
begin
	if _Path<>'' then zExec(TPath.Combine(TPath.Combine(GetEnvironmentVariable('SystemRoot'), 'System32'), 'icacls.exe'),
		Format('"%s" /remove:g "%s" /Q', [ExcludeTrailingPathDelimiter(_Path), ACCOUNTS+ServiceName]), '', 600000, text, code);
end;
//----------------------------------------------------------------------------------------------------------------------
function CommandLine: string;
begin
	Result:=Format('"%s" %s "%s" service run', [ParamStr(0), Settings.OPTION, Settings.FileName]);
end;
//----------------------------------------------------------------------------------------------------------------------
// Службу с этим именем могли поставить для другого узла или для совсем другой программы. Трогать её нельзя: скажи человеку, чья она
procedure CheckOurs;
var
	state: TzSvcState;
	path: string;
begin
	CheckCode(ServiceName, SvcQuery(ServiceName, state, path));
	if (state<>svcNotInstalled) and not SameText(path, CommandLine) then raise Exception.CreateFmt(S_FOREIGN, [ServiceName, path]);
end;
//----------------------------------------------------------------------------------------------------------------------
// Папки узла и его порты — из настроек
procedure Places(out _Node, _Old: string; out _Gates: TArray<TzGatePort>);
var
	console: TzNodeConsole;
begin
	console:=TzNodeConsole.Create(Settings);
	try
		_Node:=console.NodeFolder;
		_Old:=console.OldFolder;
		_Gates:=console.Gates;
	finally
		console.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure Install;
var
	folder, old, title: string;
	gates: TArray<TzGatePort>;
begin
	Places(folder, old, gates);
	if folder='' then raise Exception.Create(S_NO_NODE);
	TDirectory.CreateDirectory(folder);
	title:='';
	if ServiceName<>USUAL_NAME then title:=', '+ServiceName;
	CheckCode(ServiceName, SvcInstall(ServiceName, S_TITLE+title, S_TEXT, CommandLine));
	UseOwnAccount;
	SvcSetFailureOnError(ServiceName, True);
	// запись появилась вместе со службой, и права ей даём только теперь
	Allow(folder, 'M');
	Allow(old, 'RX');
	Allow(Settings.FileName, 'R');
	Allow(ParamStr(0), 'RX');
	// сама служба прав на это не имеет, а окна, в котором Windows могла бы спросить, у неё нет
	OpenGates(gates,
		procedure(_Line: string)
		begin
			Writeln(Untoned(ScreenLine('', _Line)));
		end);
	CheckCode(ServiceName, SvcStart(ServiceName, WAIT_MS));
	Writeln(Format(S_LOG, [TPath.Combine(folder, 'log')]));
end;
//----------------------------------------------------------------------------------------------------------------------
// Права отбираем раньше, чем службу: вместе с ней исчезает и её запись, и безымянные права остались бы навсегда
procedure Remove;
var
	folder, old: string;
	gates: TArray<TzGatePort>;
begin
	CheckCode(ServiceName, SvcStop(ServiceName, STOP_MS));
	Places(folder, old, gates);
	ShutGates(gates);
	Forbid(folder);
	Forbid(old);
	Forbid(Settings.FileName);
	Forbid(ParamStr(0));
	CheckCode(ServiceName, SvcUninstall(ServiceName, STOP_MS));
end;
//----------------------------------------------------------------------------------------------------------------------
function ShowState: Integer;
var
	state: TzSvcState;
	path: string;
begin
	CheckCode(ServiceName, SvcQuery(ServiceName, state, path));
	Writeln(Format(S_STATE, [ServiceName, SvcStateText(state)]));
	Result:=Ord(state<>svcRunning);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure Start;
var
	state: TzSvcState;
	path: string;
begin
	CheckCode(ServiceName, SvcQuery(ServiceName, state, path));
	if state=svcRunning then Writeln(Format(S_WORKS_ALREADY, [ServiceName]))
	else CheckCode(ServiceName, SvcStart(ServiceName, WAIT_MS));
end;
//----------------------------------------------------------------------------------------------------------------------
function RunWithoutPrompt(_Settings: TzSettings; const _Words: TArray<string>; out _Code: Integer): Boolean;
var
	what: string;
begin
	_Code:=0;
	Result:=True;
	Settings:=_Settings;
	ServiceName:=Settings.Text(Settings.SERVICE, 'name');
	if ServiceName='' then ServiceName:=USUAL_NAME;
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
		if (what<>'run') and (what<>'') then CheckOurs;
		if what='run' then _Code:=RunByWindows
		else if what='install'
		then
			begin
				Install;
				_Code:=ShowState;
			end
		else if what='remove' then Remove
		else if what='start' then Start
		else if what='stop' then CheckCode(ServiceName, SvcStop(ServiceName, STOP_MS))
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
