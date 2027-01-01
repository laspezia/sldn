//----------------------------------------------------------------------------------------------------------------------
// АБВГД - проверка кодировки
//----------------------------------------------------------------------------------------------------------------------
// z.u.firewall - правило в брандмауэре Windows своими руками.
//
// ЗАЧЕМ. Программа, которая слушает порт, при первом запуске получает от Windows окно
// «разрешить приложению связь в сети». Пока человек его не увидел и не нажал - процесс стоит.
// Для службы на чужой машине это тупик, а при разработке - потерянные часы: окно выскакивает
// на том рабочем столе, куда никто не смотрит.
//
// Поэтому правило заводим САМИ, при старте, и окно не появляется вовсе.
//
// ЧЕМ. Через COM-объект HNetCfg.FwPolicy2 - тот же способ, что в Z:\DEV\D11\Firewall.
// Нового API учить не надо, позднее связывание через OleVariant, зависимостей нет.
//
// ПРАВА. Менять брандмауэр может только администратор. Служба под LocalSystem может, обычный
// запуск из проводника - нет. Поэтому: нет прав - не падаем, а честно говорим строкой в журнал,
// что правило не заведено и окно может выскочить.
//----------------------------------------------------------------------------------------------------------------------
unit z.u.firewall;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	Winapi.Windows,
	System.SysUtils,
	System.Variants,
	System.Win.ComObj,
	Winapi.ActiveX;
//----------------------------------------------------------------------------------------------------------------------
const
	FW_DIR_IN       = 1;
	FW_DIR_OUT      = 2;
	FW_ACTION_ALLOW = 1;
	FW_ACTION_BLOCK = 0;
	FW_PROTO_TCP    = 6;
	FW_PROTO_UDP    = 17;
	FW_PROFILE_ALL  = $7FFFFFFF;   // домен, частная и публичная разом
//----------------------------------------------------------------------------------------------------------------------
type
//   Куда писать о происходящем. Юнит ничего не знает про журналы вызывающего.
	TzFwSay = reference to procedure(const _Msg: string; _Ok: Boolean);
//----------------------------------------------------------------------------------------------------------------------
// Запущены ли мы с правами администратора.
function IsElevated: Boolean;

// Убедиться, что входящее разрешение для программы есть. Правило ищется ПО ИМЕНИ, и если оно
// нашлось, но указывает на другой файл или порт - поправим. True = правило на месте.
//   _Name   - имя правила, по нему же его потом искать руками;
//   _Group  - группа в списке правил (человеку удобнее, машине всё равно);
//   _Exe    - полный путь к программе; пусто - правило только по порту;
//   _Ports  - локальные порты через запятую; пусто - любые.
function FirewallEnsureRule(const _Name, _Group, _Exe, _Ports: string; _Say: TzFwSay = nil): Boolean;

// Снять правило по имени. True = правило было и удалено.
function FirewallDeleteRule(const _Name: string): Boolean;

//NEW: 2026-09-25  (Octopus) есть ли правило с таким именем - прав не нужно, читать список может всякий.
function FirewallRuleExists(const _Name: string): Boolean;
//NEW: 2026-09-25  (Octopus) входящий БЛОК по удалённым адресам: все профили, все протоколы. _Remote - как в самом
//   брандмауэре: адреса и диапазоны «от-до» через запятую. Правило уже есть - не трогаем. Нужны права администратора.
function FirewallAddBlockRule(const _Name, _Remote: string; out _Error: string): Boolean;
//NEW: 2026-12-09  (digga, UDP ASSOCIATE) то же, что FirewallEnsureRule, но с протоколом: FW_PROTO_UDP и пустые _Ports — любой
//   порт UDP этой программы (ретранслятор берёт порт у системы на каждую связку).
function FirewallEnsureRuleProto(const _Name, _Group, _Exe, _Ports: string; _Proto: Integer; _Say: TzFwSay = nil): Boolean;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
const
	TokenElevationClass = 20;   // TokenElevation; в Winapi.Windows этой константы нет
//----------------------------------------------------------------------------------------------------------------------
function IsElevated: Boolean;
var
	token: THandle;
	elev:  DWORD;
	len:   DWORD;
begin
	Result := False;
	if not OpenProcessToken(GetCurrentProcess, TOKEN_QUERY, token) then Exit;
	try
		elev := 0;
		len  := 0;
		if GetTokenInformation(token, TTokenInformationClass(TokenElevationClass), @elev, SizeOf(elev), len) then
			Result := elev <> 0;
	finally
		CloseHandle(token);
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure Say(_Say: TzFwSay; const _Msg: string; _Ok: Boolean);
begin
	if Assigned(_Say) then _Say(_Msg, _Ok);
end;
//----------------------------------------------------------------------------------------------------------------------
function FindRule(const _Rules: OleVariant; const _Name: string; out _Rule: OleVariant): Boolean;
// Item(имя) на отсутствующем правиле кидает исключение - другого способа спросить «есть ли»
// у этого API нет.
begin
	Result := False;
	try
		_Rule  := _Rules.Item(_Name);
		Result := not VarIsClear(_Rule);
	except
		_Rule := Unassigned;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function FirewallEnsureRule(const _Name, _Group, _Exe, _Ports: string; _Say: TzFwSay = nil): Boolean;
var
	policy: OleVariant;
	rules:  OleVariant;
	rule:   OleVariant;
	fixed:  Boolean;
begin
	Result := False;
	CoInitialize(nil);   // вложенный вызов безвреден: хост обычно уже вызвал свой
	try
		try
			policy := CreateOleObject('HNetCfg.FwPolicy2');
			rules  := policy.Rules;

			if FindRule(rules, _Name, rule) then
				begin
//   Правило с таким именем уже есть. Оно могло остаться от прежней сборки, лежащей по другому
//   пути, - тогда оно бесполезно и молча не работает. Поправим на месте.
					fixed := False;
					if (_Exe <> '') and (not SameText(VarToStr(rule.ApplicationName), _Exe)) then
						begin rule.ApplicationName := _Exe; fixed := True; end;
					if (_Ports <> '') and (VarToStr(rule.LocalPorts) <> _Ports) then
						begin rule.Protocol := FW_PROTO_TCP; rule.LocalPorts := _Ports; fixed := True; end;
					if not Boolean(rule.Enabled) then
						begin rule.Enabled := True; fixed := True; end;

					if fixed
						then Say(_Say, 'firewall: rule "' + _Name + '" corrected', True)
						else Say(_Say, 'firewall: rule "' + _Name + '" already in place', True);
					Exit(True);
				end;

//   Правила нет - заводим. Прав может не хватить, и это нормальный исход: скажем и пойдём дальше.
			if not IsElevated then
				begin
					Say(_Say, 'firewall: no rule and no admin rights - Windows may ask the user to allow the app', False);
					Exit(False);
				end;

			rule := CreateOleObject('HNetCfg.FWRule');
			rule.Name        := _Name;
			rule.Description := 'Added automatically at startup';
			rule.Direction   := FW_DIR_IN;
			rule.Action      := FW_ACTION_ALLOW;
			rule.Enabled     := True;
			rule.Profiles    := FW_PROFILE_ALL;
			rule.InterfaceTypes := 'All';
			if _Group <> '' then rule.Grouping := _Group;
			if _Exe   <> '' then rule.ApplicationName := _Exe;
//   ПОРЯДОК ВАЖЕН: протокол задаётся ДО портов, иначе присвоение портов API отвергает.
			if _Ports <> '' then
				begin
					rule.Protocol   := FW_PROTO_TCP;
					rule.LocalPorts := _Ports;
				end;

			rules.Add(rule);
			Say(_Say, 'firewall: rule "' + _Name + '" added', True);
			Result := True;
		except
			on E: EOleException do
				Say(_Say, Format('firewall: %s (%x) - rule not added', [E.Message, E.ErrorCode]), False);
			on E: Exception do
				Say(_Say, 'firewall: ' + E.ClassName + ': ' + E.Message + ' - rule not added', False);
		end;
	finally
		rule   := Unassigned;
		rules  := Unassigned;
		policy := Unassigned;
		CoUninitialize;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function FirewallDeleteRule(const _Name: string): Boolean;
var policy: OleVariant;
begin
	Result := False;
	CoInitialize(nil);
	try
		try
			policy := CreateOleObject('HNetCfg.FwPolicy2');
			policy.Rules.Remove(_Name);
			Result := True;
		except
			// нет правила или нет прав - для вызывающего это одно и то же: правила нет
		end;
	finally
		policy := Unassigned;
		CoUninitialize;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function FirewallRuleExists(const _Name: string): Boolean;
var
	policy, rule: OleVariant;
begin
	Result := False;
	CoInitialize(nil);
	try
		try
			policy := CreateOleObject('HNetCfg.FwPolicy2');
			Result := FindRule(policy.Rules, _Name, rule);
		except
			// брандмауэр недоступен - для вызывающего это «правила нет»
		end;
	finally
		rule   := Unassigned;
		policy := Unassigned;
		CoUninitialize;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function FirewallAddBlockRule(const _Name, _Remote: string; out _Error: string): Boolean;
var
	policy, rules, rule: OleVariant;
begin
	Result := False;
	_Error := '';
	CoInitialize(nil);
	try
		try
			policy := CreateOleObject('HNetCfg.FwPolicy2');
			rules  := policy.Rules;
			if FindRule(rules, _Name, rule) then Exit(True);
			if not IsElevated then
				begin
					_Error := 'no admin rights';
					Exit;
				end;
//   Протокол не задаём - по умолчанию «любой»; удалённые адреса - после создания объекта, до Add.
			rule := CreateOleObject('HNetCfg.FWRule');
			rule.Name            := _Name;
			rule.Direction       := FW_DIR_IN;
			rule.Action          := FW_ACTION_BLOCK;
			rule.Enabled         := True;
			rule.Profiles        := FW_PROFILE_ALL;
			rule.InterfaceTypes  := 'All';
			rule.RemoteAddresses := _Remote;
			rules.Add(rule);
			Result := True;
		except
			on E: EOleException do _Error := Format('%s (%x)', [E.Message, E.ErrorCode]);
			on E: Exception     do _Error := E.ClassName + ': ' + E.Message;
		end;
	finally
		rule   := Unassigned;
		rules  := Unassigned;
		policy := Unassigned;
		CoUninitialize;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
//NEW: 2026-12-09  (digga) правило с протоколом; порядок присвоений — как в FirewallEnsureRule: протокол до портов
function FirewallEnsureRuleProto(const _Name, _Group, _Exe, _Ports: string; _Proto: Integer; _Say: TzFwSay = nil): Boolean;
var
	policy, rules, rule: OleVariant;
	fixed: Boolean;
begin
	Result := False;
	CoInitialize(nil);
	try
		try
			policy := CreateOleObject('HNetCfg.FwPolicy2');
			rules  := policy.Rules;
			if FindRule(rules, _Name, rule) then
				begin
					fixed := False;
					if (_Exe <> '') and (not SameText(VarToStr(rule.ApplicationName), _Exe)) then
						begin rule.ApplicationName := _Exe; fixed := True; end;
					if Integer(rule.Protocol) <> _Proto then
						begin rule.Protocol := _Proto; fixed := True; end;
//   пустые порты у правила читаются как «*»
					if (VarToStr(rule.LocalPorts) <> _Ports) and not ((_Ports = '') and (VarToStr(rule.LocalPorts) = '*')) then
						begin
							if _Ports = '' then rule.LocalPorts := '*' else rule.LocalPorts := _Ports;
							fixed := True;
						end;
					if not Boolean(rule.Enabled) then
						begin rule.Enabled := True; fixed := True; end;
					if fixed
						then Say(_Say, 'firewall: rule "' + _Name + '" corrected', True)
						else Say(_Say, 'firewall: rule "' + _Name + '" already in place', True);
					Exit(True);
				end;
			if not IsElevated then
				begin
					Say(_Say, 'firewall: no rule "' + _Name + '" and no admin rights', False);
					Exit(False);
				end;
			rule := CreateOleObject('HNetCfg.FWRule');
			rule.Name        := _Name;
			rule.Description := 'Added automatically at startup';
			rule.Direction   := FW_DIR_IN;
			rule.Action      := FW_ACTION_ALLOW;
			rule.Enabled     := True;
			rule.Profiles    := FW_PROFILE_ALL;
			rule.InterfaceTypes := 'All';
			if _Group <> '' then rule.Grouping := _Group;
			if _Exe   <> '' then rule.ApplicationName := _Exe;
			rule.Protocol := _Proto;
			if _Ports <> '' then rule.LocalPorts := _Ports;
			rules.Add(rule);
			Say(_Say, 'firewall: rule "' + _Name + '" added', True);
			Result := True;
		except
			on E: EOleException do
				Say(_Say, Format('firewall: %s (%x) - rule not added', [E.Message, E.ErrorCode]), False);
			on E: Exception do
				Say(_Say, 'firewall: ' + E.ClassName + ': ' + E.Message + ' - rule not added', False);
		end;
	finally
		rule   := Unassigned;
		rules  := Unassigned;
		policy := Unassigned;
		CoUninitialize;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
