//----------------------------------------------------------------------------------------------------------------------
// АБВГД - проверка кодировки
//----------------------------------------------------------------------------------------------------------------------
// z.u.winsvc - служба Windows снаружи: узнать состояние, поставить, запустить, остановить, снять;
// плюс запуск программы с правами администратора (окно UAC) с ожиданием её конца.
//
//NEW: 2026-09-23  Для менеджера Blandings: человек ставит и перезапускает службу кнопкой, а не
//   командной строкой от администратора. Про Blandings юнит ничего не знает - годится любой службе.
//
// ЧТО МОЖНО БЕЗ ПРАВ. Состояние службы и путь к её exe Windows показывает любому вошедшему
// пользователю. Ставить, запускать, останавливать и снимать - только администратору: для этого
// RunElevated, которое поднимает окно UAC.
//
// Все функции возвращают код ошибки Windows, 0 - удалось. Его же отдаёт наружу командная строка
// (код возврата процесса), и по нему же окно пишет человеку текст (SysErrorMessage).
//----------------------------------------------------------------------------------------------------------------------
unit z.u.winsvc;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	Winapi.Windows,
	System.SysUtils;
//----------------------------------------------------------------------------------------------------------------------
type
	TzSvcState = (svcUnknown, svcNotInstalled, svcStopped, svcStartPending, svcStopPending, svcRunning, svcOther);
//----------------------------------------------------------------------------------------------------------------------
// Состояние и путь к exe (как записан в службе - с кавычками). Службы нет - svcNotInstalled и 0.
function  SvcQuery(const _Name: string; out _State: TzSvcState; out _BinPath: string): DWORD;
// Поставить - или перенастроить уже стоящую на этот exe. Запуск - автоматический, после сбоя - перезапуск.
function  SvcInstall(const _Name, _Display, _Description, _BinPath: string): DWORD;
function  SvcUninstall(const _Name: string; _WaitMs: Cardinal): DWORD;
function  SvcStart(const _Name: string; _WaitMs: Cardinal): DWORD;
function  SvcStop(const _Name: string; _WaitMs: Cardinal): DWORD;
//NEW: 2026-10-27  Тип запуска: True - автоматический, False - вручную. Службу, остановленную человеком, переводят в ручной
//   запуск: иначе её поднимут снова сторож служб (TEA Zlobendog) или перезагрузка Windows, хотя человек её остановил.
function  SvcSetAutoStart(const _Name: string; _Auto: Boolean): DWORD;
//NEW: 2026-12-06  (Digger) True - перезапуск после сбоя (SvcInstall) и тогда, когда служба сама остановилась с кодом
//   ошибки (плохой ini, нет нужного файла), а не только когда её процесс упал.
function  SvcSetFailureOnError(const _Name: string; _On: Boolean): DWORD;
function  SvcStateText(_State: TzSvcState): string;
// Путь к exe из строки запуска службы: без кавычек и аргументов.
function  SvcExeOf(const _BinPath: string): string;
// Запустить программу с правами администратора и дождаться её конца. False - не запустилась
// (человек отказал в окне UAC - тогда _Code = ERROR_CANCELLED); True - _Code = её код возврата.
// _Pump зовётся, пока ждём: окну надо качать сообщения, иначе оно выглядит зависшим.
function  RunElevated(_Wnd: HWND; const _Exe, _Params: string; out _Code: DWORD; const _Pump: TProc = nil): Boolean;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
uses
	Winapi.WinSvc,
	Winapi.ShellAPI;
//----------------------------------------------------------------------------------------------------------------------
const
//   Служба VCL докладывает RUNNING ДО того, как её OnExecute поднимет работу, - и падает, если та не
//   поднялась (нет ini, занят порт). Столько ждём после RUNNING, чтобы увидеть такое падение здесь,
//   а не узнавать о нём по молчащему окну.
	SETTLE_MS = 3000;
//----------------------------------------------------------------------------------------------------------------------
function WaitState(_Svc: SC_HANDLE; _Target: DWORD; _WaitMs: Cardinal): DWORD;
// Ждать нужного состояния. Остановилась, пока ждали запуска, - это отказ: отдаём её собственный
// код выхода, а если его нет - «процесс неожиданно завершился».
var
	st:   SERVICE_STATUS;
	till: UInt64;
begin
	till := GetTickCount64 + _WaitMs;
	repeat
		if not QueryServiceStatus(_Svc, st) then Exit(GetLastError);
		if st.dwCurrentState = _Target then Exit(0);
		if (_Target = SERVICE_RUNNING) and (st.dwCurrentState = SERVICE_STOPPED) then
			begin
				if st.dwWin32ExitCode <> 0 then Exit(st.dwWin32ExitCode);
				Exit(ERROR_PROCESS_ABORTED);
			end;
		Sleep(250);
	until GetTickCount64 > till;
	Result := ERROR_SERVICE_REQUEST_TIMEOUT;
end;
//----------------------------------------------------------------------------------------------------------------------
function SvcQuery(const _Name: string; out _State: TzSvcState; out _BinPath: string): DWORD;
var
	scm, svc: SC_HANDLE;
	st:   SERVICE_STATUS;
	need: DWORD;
	cfg:  LPQUERY_SERVICE_CONFIG;
begin
	_State   := svcUnknown;
	_BinPath := '';
	scm := OpenSCManager(nil, nil, SC_MANAGER_CONNECT);
	if scm = 0 then Exit(GetLastError);
	try
		svc := OpenService(scm, PChar(_Name), SERVICE_QUERY_STATUS or SERVICE_QUERY_CONFIG);
		if svc = 0 then
			begin
				Result := GetLastError;
				if Result = ERROR_SERVICE_DOES_NOT_EXIST then
					begin
						_State := svcNotInstalled;
						Result := 0;
					end;
				Exit;
			end;
		try
			if not QueryServiceStatus(svc, st) then Exit(GetLastError);
			case st.dwCurrentState of
				SERVICE_STOPPED:       _State := svcStopped;
				SERVICE_START_PENDING: _State := svcStartPending;
				SERVICE_STOP_PENDING:  _State := svcStopPending;
				SERVICE_RUNNING:       _State := svcRunning;
			else
				_State := svcOther;
			end;

			need := 0;
			QueryServiceConfig(svc, nil, 0, need);
			if need > 0 then
				begin
					GetMem(cfg, need);
					try
						if QueryServiceConfig(svc, cfg, need, need) then _BinPath := cfg^.lpBinaryPathName;
					finally
						FreeMem(cfg);
					end;
				end;
			Result := 0;
		finally
			CloseServiceHandle(svc);
		end;
	finally
		CloseServiceHandle(scm);
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function SvcInstall(const _Name, _Display, _Description, _BinPath: string): DWORD;
// Уже стоит - перенастраиваем на этот exe, а не отказываем: папку с программой переносят, и служба,
// указывающая на старое место, просто не запустилась бы.
//
// ПОСЛЕ СБОЯ - ПЕРЕЗАПУСК через минуту. Служба бэкапа, упавшая однажды ночью, иначе молчит до
// ближайшей перезагрузки, и узнают об этом, когда копия понадобится.
var
	scm, svc: SC_HANDLE;
	desc: SERVICE_DESCRIPTION;
	fa:   SERVICE_FAILURE_ACTIONS;
	act:  array[0..2] of SC_ACTION;
	i:    Integer;
begin
	scm := OpenSCManager(nil, nil, SC_MANAGER_CREATE_SERVICE or SC_MANAGER_CONNECT);
	if scm = 0 then Exit(GetLastError);
	try
		svc := CreateService(scm, PChar(_Name), PChar(_Display), SERVICE_ALL_ACCESS,
			SERVICE_WIN32_OWN_PROCESS, SERVICE_AUTO_START, SERVICE_ERROR_NORMAL,
			PChar(_BinPath), nil, nil, nil, nil, nil);
		if svc = 0 then
			begin
				Result := GetLastError;
				if Result <> ERROR_SERVICE_EXISTS then Exit;
				svc := OpenService(scm, PChar(_Name), SERVICE_ALL_ACCESS);
				if svc = 0 then Exit(GetLastError);
				if not ChangeServiceConfig(svc, SERVICE_WIN32_OWN_PROCESS, SERVICE_AUTO_START, SERVICE_ERROR_NORMAL,
					PChar(_BinPath), nil, nil, nil, nil, nil, PChar(_Display)) then
					begin
						Result := GetLastError;
						CloseServiceHandle(svc);
						Exit;
					end;
			end;
		try
			desc.lpDescription := PChar(_Description);
			ChangeServiceConfig2(svc, SERVICE_CONFIG_DESCRIPTION, @desc);

			for i := 0 to High(act) do
				begin
					act[i].&Type := SC_ACTION_RESTART;
					act[i].Delay := 60 * 1000;
				end;
			fa.dwResetPeriod := 24 * 60 * 60;   // сутки без сбоев - счётчик сбоев с нуля
			fa.lpRebootMsg   := nil;
			fa.lpCommand     := nil;
			fa.cActions      := Length(act);
			fa.lpsaActions   := @act[0];
			ChangeServiceConfig2(svc, SERVICE_CONFIG_FAILURE_ACTIONS, @fa);

			Result := 0;
		finally
			CloseServiceHandle(svc);
		end;
	finally
		CloseServiceHandle(scm);
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function SvcStart(const _Name: string; _WaitMs: Cardinal): DWORD;
// Уже работает - это успех, а не ошибка: кнопку можно жать не глядя.
var
	scm, svc: SC_HANDLE;
	st:  SERVICE_STATUS;
	arg: LPCWSTR;
begin
	scm := OpenSCManager(nil, nil, SC_MANAGER_CONNECT);
	if scm = 0 then Exit(GetLastError);
	try
		svc := OpenService(scm, PChar(_Name), SERVICE_START or SERVICE_QUERY_STATUS);
		if svc = 0 then Exit(GetLastError);
		try
			arg := nil;
			if not StartService(svc, 0, arg) then
				begin
					Result := GetLastError;
					if Result <> ERROR_SERVICE_ALREADY_RUNNING then Exit;
				end;
			Result := WaitState(svc, SERVICE_RUNNING, _WaitMs);
			if Result <> 0 then Exit;

			Sleep(SETTLE_MS);
			if QueryServiceStatus(svc, st) and (st.dwCurrentState <> SERVICE_RUNNING) then
				if st.dwWin32ExitCode <> 0 then Result := st.dwWin32ExitCode else Result := ERROR_PROCESS_ABORTED;
		finally
			CloseServiceHandle(svc);
		end;
	finally
		CloseServiceHandle(scm);
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function SvcStop(const _Name: string; _WaitMs: Cardinal): DWORD;
// Уже стоит - успех, по той же причине.
var
	scm, svc: SC_HANDLE;
	st: SERVICE_STATUS;
begin
	scm := OpenSCManager(nil, nil, SC_MANAGER_CONNECT);
	if scm = 0 then Exit(GetLastError);
	try
		svc := OpenService(scm, PChar(_Name), SERVICE_STOP or SERVICE_QUERY_STATUS);
		if svc = 0 then Exit(GetLastError);
		try
			if not ControlService(svc, SERVICE_CONTROL_STOP, st) then
				begin
					Result := GetLastError;
					if Result = ERROR_SERVICE_NOT_ACTIVE then Result := 0;
					Exit;
				end;
			Result := WaitState(svc, SERVICE_STOPPED, _WaitMs);
		finally
			CloseServiceHandle(svc);
		end;
	finally
		CloseServiceHandle(scm);
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
//NEW: 2026-10-27
function SvcSetAutoStart(const _Name: string; _Auto: Boolean): DWORD;
var
	scm, svc: SC_HANDLE;
	kind: DWORD;
begin
	if _Auto then kind := SERVICE_AUTO_START else kind := SERVICE_DEMAND_START;
	scm := OpenSCManager(nil, nil, SC_MANAGER_CONNECT);
	if scm = 0 then Exit(GetLastError);
	try
		svc := OpenService(scm, PChar(_Name), SERVICE_CHANGE_CONFIG);
		if svc = 0 then Exit(GetLastError);
		try
			if ChangeServiceConfig(svc, SERVICE_NO_CHANGE, kind, SERVICE_NO_CHANGE, nil, nil, nil, nil, nil, nil, nil)
				then Result := 0
				else Result := GetLastError;
		finally
			CloseServiceHandle(svc);
		end;
	finally
		CloseServiceHandle(scm);
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function SvcUninstall(const _Name: string; _WaitMs: Cardinal): DWORD;
// Сперва остановить: снятая, но работающая служба доживает до перезагрузки, держа файлы и порт.
var scm, svc: SC_HANDLE;
begin
	Result := SvcStop(_Name, _WaitMs);
	if (Result <> 0) and (Result <> ERROR_SERVICE_DOES_NOT_EXIST) then Exit;

	scm := OpenSCManager(nil, nil, SC_MANAGER_CONNECT);
	if scm = 0 then Exit(GetLastError);
	try
		svc := OpenService(scm, PChar(_Name), _DELETE);
		if svc = 0 then
			begin
				Result := GetLastError;
				if Result = ERROR_SERVICE_DOES_NOT_EXIST then Result := 0;   // и так нет
				Exit;
			end;
		try
			if DeleteService(svc) then Result := 0 else Result := GetLastError;
		finally
			CloseServiceHandle(svc);
		end;
	finally
		CloseServiceHandle(scm);
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function SvcSetFailureOnError(const _Name: string; _On: Boolean): DWORD;
// Без флага SCM считает сбоем только упавший процесс. Служба VCL, у которой не поднялась работа, уходит
// штатно (SERVICE_STOPPED с ErrCode) - и стоит до перезагрузки, хотя ini поправили через минуту.
var
	scm, svc: SC_HANDLE;
	flag: SERVICE_FAILURE_ACTIONS_FLAG;
begin
	scm := OpenSCManager(nil, nil, SC_MANAGER_CONNECT);
	if scm = 0 then Exit(GetLastError);
	try
		svc := OpenService(scm, PChar(_Name), SERVICE_CHANGE_CONFIG);
		if svc = 0 then Exit(GetLastError);
		try
			flag.fFailureActionsOnNonCrashFailures := Ord(_On);
			if ChangeServiceConfig2(svc, SERVICE_CONFIG_FAILURE_ACTIONS_FLAG, @flag) then Result := 0 else Result := GetLastError;
		finally
			CloseServiceHandle(svc);
		end;
	finally
		CloseServiceHandle(scm);
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function SvcStateText(_State: TzSvcState): string;
begin
	case _State of
		svcNotInstalled: Result := 'not installed';
		svcStopped:      Result := 'stopped';
		svcStartPending: Result := 'starting';
		svcStopPending:  Result := 'stopping';
		svcRunning:      Result := 'running';
		svcOther:        Result := 'paused or busy';
	else
		Result := 'unknown';
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function SvcExeOf(const _BinPath: string): string;
var p: Integer;
begin
	Result := Trim(_BinPath);
	if (Result <> '') and (Result[1] = '"') then
		begin
			p := Pos('"', Result, 2);
			if p > 0 then Result := Copy(Result, 2, p - 2) else Result := Copy(Result, 2, MaxInt);
		end
	else
		begin
			p := Pos(' ', Result);
			if p > 0 then Result := Copy(Result, 1, p - 1);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
function RunElevated(_Wnd: HWND; const _Exe, _Params: string; out _Code: DWORD; const _Pump: TProc = nil): Boolean;
// Окно консоли у помощника прячем: он консольный, а человеку на него смотреть незачем - итог
// приходит кодом возврата, подробности пишутся в журнал.
var sei: TShellExecuteInfo;
begin
	_Code := 0;
	FillChar(sei, SizeOf(sei), 0);
	sei.cbSize       := SizeOf(sei);
	sei.fMask        := SEE_MASK_NOCLOSEPROCESS or SEE_MASK_NOASYNC;
	sei.Wnd          := _Wnd;
	sei.lpVerb       := 'runas';
	sei.lpFile       := PChar(_Exe);
	sei.lpParameters := PChar(_Params);
	sei.lpDirectory  := PChar(ExtractFilePath(_Exe));
	sei.nShow        := SW_HIDE;

	Result := ShellExecuteEx(@sei);
	if not Result then
		begin
			_Code := GetLastError;
			Exit;
		end;
	if sei.hProcess = 0 then Exit;

	try
		while WaitForSingleObject(sei.hProcess, 100) = WAIT_TIMEOUT do
			if Assigned(_Pump) then _Pump();
		GetExitCodeProcess(sei.hProcess, _Code);
	finally
		CloseHandle(sei.hProcess);
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
