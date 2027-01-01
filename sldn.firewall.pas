//----------------------------------------------------------------------------------------------------------------------
// sldn.firewall — порт узла в брандмауэре Windows
//----------------------------------------------------------------------------------------------------------------------
// Программа, которая ждёт гостей с других компьютеров, при первом запуске получает от Windows окно «разрешить ей связь?», и пока его не закрыли, гости не приходят. У службы окна нет вовсе.
// Поэтому правило для своих портов узел пишет сам и раньше, чем начнёт слушать.
//
// Писать правила может только администратор. Обычно программа запущена без его прав, но на части компьютеров Windows настроена повышать их молча: тогда узел на мгновение запускает вторую
// свою копию, и правило пишет она (HELPER). Если Windows стала бы спрашивать, её об этом не просим: вместо одного окна человек увидел бы другое. Узел говорит, что порт закрыт, и работает дальше.
//
// Правило, которым программе что-то запретил человек, сильнее: его не трогаем, только говорим о нём. Порт, который слышен только этому компьютеру, в правиле не нуждается.
//----------------------------------------------------------------------------------------------------------------------
unit sldn.firewall;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils;
//----------------------------------------------------------------------------------------------------------------------
type
	TzGatePort = record
		Number: Word;
		// Дверь для кошельков. Человек мог открыть этот порт сам и не всем, а только некоторым адресам: если такое правило есть, своего не пишем
		IsLeftToHands: Boolean;
	end;
//----------------------------------------------------------------------------------------------------------------------
procedure OpenGates(const _Ports: TArray<TzGatePort>; const _OnLog: TProc<string>);
procedure ShutGates(const _Ports: TArray<TzGatePort>);
// Программу запустила она сама, только чтобы написать правила. _Code — код выхода
function IsGateHelper(out _Code: Integer): Boolean;
// Есть ли порт в списке, как его пишет брандмауэр: «33711,33720-33729» или «*»
function IsPortIn(const _List: string; _Port: Word): Boolean;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
uses
	Winapi.Windows,
	soldo.tone,
	Winapi.ActiveX,
	Winapi.ShellAPI,
	System.Variants,
	System.Win.ComObj,
	System.Win.Registry,
	z.u.firewall;
//----------------------------------------------------------------------------------------------------------------------
const
	HELPER = '--write-firewall-rules';
	GROUP = 'Soldo';                       // та же, что у программ на C++
	HELPER_MS = 20000;
	PROTO_ANY = 256;
//----------------------------------------------------------------------------------------------------------------------
resourcestring
	S_OPENED = 'Port %s is open for this program in the Windows firewall now';
	S_SHUT = 'Port %s is not open for this program in the Windows firewall, Windows may ask about it. Started once as administrator, the program opens it itself';
	S_FORBIDDEN = 'The Windows firewall does not let others connect to this program, the rule "%s" forbids it. Delete the rule if this is not what you want';
	S_TROUBLE = 'Port %s is not open in the Windows firewall by the program: %s';
//----------------------------------------------------------------------------------------------------------------------
// Правила ищут и снимают по имени, поэтому у двух копий программы имена должны быть разные
function RuleName(_Port: Word): string;
begin
	Result:=Format('Soldo %s, port %d, %s', [ChangeFileExt(ExtractFileName(ParamStr(0)), ''), _Port, ExcludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0)))]);
end;
//----------------------------------------------------------------------------------------------------------------------
function Listed(const _Ports: TArray<TzGatePort>): string;
var
	port: TzGatePort;
begin
	Result:='';
	for port in _Ports do
		begin
			if Result<>'' then Result:=Result+', ';
			Result:=Result+IntToStr(port.Number);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
function IsPortIn(const _List: string; _Port: Word): Boolean;
var
	part: string;
	ends: TArray<string>;
	first, last: Integer;
begin
	Result:=(_List='') or (_List='*');
	for part in _List.Split([',']) do
		begin
			ends:=part.Split(['-']);
			// бывают и слова, например RPC: это не наши порты
			if (ends=nil) or not TryStrToInt(ends[0].Trim, first) or not TryStrToInt(ends[High(ends)].Trim, last) then Continue;
			Result:=Result or (first<=_Port) and (_Port<=last);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
function Expanded(const _Path: string): string;
var
	buffer: array[0..MAX_PATH*4] of Char;
	size: DWORD;
begin
	Result:=_Path;
	if not _Path.Contains('%') then Exit;
	size:=ExpandEnvironmentStrings(PChar(_Path), buffer, Length(buffer));
	if (size>0) and (size<=DWORD(Length(buffer))) then Result:=buffer;
end;
//----------------------------------------------------------------------------------------------------------------------
// Какие из портов ещё закрыты. _Forbidding — правило, которым программе запретили принимать гостей
function StillShut(const _Ports: TArray<TzGatePort>; out _Forbidding: string): TArray<TzGatePort>;
var
	policy, rule: OleVariant;
	list: IEnumVARIANT;
	got: Cardinal;
	port: TzGatePort;
	left: TArray<TzGatePort>;
	profiles, protocol, profile: Integer;
	isOn, isOurs, isNobodys, isAllowing: Boolean;
	ports, path: string;
begin
	_Forbidding:='';
	Result:=nil;
	policy:=CreateOleObject('HNetCfg.FwPolicy2');
	// у каждого вида сети — домашней, общественной — свой выключатель, а сетей бывает сразу несколько
	profiles:=policy.CurrentProfileTypes;
	isOn:=False;
	for profile in [1, 2, 4] do
		if profiles and profile<>0 then isOn:=isOn or Boolean(policy.FirewallEnabled[profile]);
	if not isOn then Exit;
	Result:=_Ports;
	list:=IUnknown(policy.Rules._NewEnum) as IEnumVARIANT;
	while (Result<>nil) and (list.Next(1, rule, got)=S_OK) do
		begin
			protocol:=rule.Protocol;
			if (Integer(rule.Direction)<>FW_DIR_IN) or not Boolean(rule.Enabled) or ((protocol<>FW_PROTO_TCP) and (protocol<>PROTO_ANY)) then Continue;
			path:=VarToStr(rule.ApplicationName);
			isNobodys:=path='';
			isOurs:=SameText(Expanded(path), ParamStr(0));
			if not isOurs and not isNobodys then Continue;
			ports:=VarToStr(rule.LocalPorts);
			isAllowing:=Integer(rule.Action)=FW_ACTION_ALLOW;
			profile:=Integer(rule.Profiles) and profiles;
			left:=nil;
			for port in Result do
				begin
					if isOurs and not isAllowing and (profile<>0) and IsPortIn(ports, port.Number)
					then
						begin
							_Forbidding:=VarToStr(rule.Name);
							Exit;
						end;
					// чужое правило «всем на любой порт» дверь кошельков не открывает: такое бывает у служебных программ и не о ней
					if not (isAllowing and (profile=profiles) and IsPortIn(ports, port.Number) and (isOurs or port.IsLeftToHands and (ports<>'') and (ports<>'*'))) then left:=left+[port];
				end;
			Result:=left;
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
// Свой CoInitialize здесь нужен, хотя FirewallEnsureRule зовёт его сама: последние ссылки на объекты COM она отпускает уже после своего CoUninitialize, и без внешнего падает
function WriteRules(const _Ports: TArray<TzGatePort>): Boolean;
var
	port: TzGatePort;
begin
	Result:=True;
	CoInitialize(nil);
	try
		for port in _Ports do Result:=FirewallEnsureRule(RuleName(port.Number), GROUP, ParamStr(0), IntToStr(port.Number)) and Result;
	finally
		CoUninitialize;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// Человек — администратор, и Windows велено не спрашивать его о повышении прав
function IsElevationSilent: Boolean;
const
	LIMITED = 3;                           // TokenElevationTypeLimited: права есть, но отложены
	POLICIES = '\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System';
	BEHAVIOUR = 'ConsentPromptBehaviorAdmin';
var
	token: THandle;
	kind, size: DWORD;
	registry: TRegistry;
begin
	Result:=False;
	if not OpenProcessToken(GetCurrentProcess, TOKEN_QUERY, token) then Exit;
	kind:=0;
	if not GetTokenInformation(token, TokenElevationType, @kind, SizeOf(kind), size) then kind:=0;
	CloseHandle(token);
	if kind<>LIMITED then Exit;
	registry:=TRegistry.Create(KEY_READ);
	try
		registry.RootKey:=HKEY_LOCAL_MACHINE;
		Result:=registry.OpenKeyReadOnly(POLICIES) and registry.ValueExists(BEHAVIOUR) and (registry.ReadInteger(BEHAVIOUR)=0);
	finally
		registry.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function WriteByHelper(const _Ports: TArray<TzGatePort>): Boolean;
var
	start: TShellExecuteInfo;
	words, program_: string;
	code: DWORD;
begin
	program_:=ParamStr(0);
	words:=HELPER+' '+Listed(_Ports).Replace(',', '');
	FillChar(start, SizeOf(start), 0);
	start.cbSize:=SizeOf(start);
	start.fMask:=SEE_MASK_NOCLOSEPROCESS or SEE_MASK_NOASYNC or SEE_MASK_FLAG_NO_UI;
	start.lpVerb:='runas';
	start.lpFile:=PChar(program_);
	start.lpParameters:=PChar(words);
	start.nShow:=SW_HIDE;
	if not ShellExecuteEx(@start) or (start.hProcess=0) then Exit(False);
	code:=1;
	Result:=(WaitForSingleObject(start.hProcess, HELPER_MS)=WAIT_OBJECT_0) and GetExitCodeProcess(start.hProcess, code) and (code=0);
	CloseHandle(start.hProcess);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure OpenGates(const _Ports: TArray<TzGatePort>; const _OnLog: TProc<string>);
var
	shut: TArray<TzGatePort>;
	forbidding: string;
begin
	if _Ports=nil then Exit;
	shut:=_Ports;
	CoInitialize(nil);
	try
		try
			shut:=StillShut(_Ports, forbidding);
			if forbidding<>'' then _OnLog(Told(tnWarning, 'net', Format(S_FORBIDDEN, [forbidding])))
			else if shut=nil then Exit
			else if IsElevated and WriteRules(shut) or not IsElevated and IsElevationSilent and WriteByHelper(shut) then _OnLog(Told(tnGood, 'net', Format(S_OPENED, [Listed(shut)])))
			else _OnLog(Told(tnWarning, 'net', Format(S_SHUT, [Listed(shut)])));
		except
			// узел проживёт и без правила
			on e: Exception do _OnLog(Told(tnWarning, 'net', Format(S_TROUBLE, [Listed(shut), e.Message])));
		end;
	finally
		CoUninitialize;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure ShutGates(const _Ports: TArray<TzGatePort>);
var
	port: TzGatePort;
begin
	CoInitialize(nil);
	try
		for port in _Ports do FirewallDeleteRule(RuleName(port.Number));
	finally
		CoUninitialize;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function IsGateHelper(out _Code: Integer): Boolean;
var
	i, number: Integer;
	port: TzGatePort;
	ports: TArray<TzGatePort>;
begin
	Result:=ParamStr(1)=HELPER;
	_Code:=1;
	if not Result then Exit;
	ports:=nil;
	for i:=2 to ParamCount do
		begin
			if not TryStrToInt(ParamStr(i), number) or (number<1) or (number>65535) then Exit;
			port:=Default(TzGatePort);
			port.Number:=number;
			ports:=ports+[port];
		end;
	if WriteRules(ports) then _Code:=0;
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
