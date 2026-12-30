//----------------------------------------------------------------------------------------------------------------------
// sldn.names — узлы, названные именем, а не адресом
//----------------------------------------------------------------------------------------------------------------------
// В настройках узел можно назвать именем: node.example:33711. За именем стоит адрес, и он меняется: узел живёт дома, и провайдер даёт ему то один, то другой. Поэтому имя спрашивают у DNS
// снова и снова, а узел (soldo.node) знает только адреса — те, что за именем сейчас.
//
// Ответа DNS можно ждать и полминуты, а прервать этот вопрос Windows не даёт. Поэтому спрашивает отдельный поток, и ждать его при остановке незачем: он держит только этот справочник, а
// справочник после Close никому ничего не говорит. Последний, кто его держит, его и уничтожит, — для этого он интерфейс.
//----------------------------------------------------------------------------------------------------------------------
unit sldn.names;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils,
	soldo.peers;
//----------------------------------------------------------------------------------------------------------------------
type
	// Кому говорить: _Group — какой список назвали, _Addresses — все адреса за его именами, в том числе прежние, если DNS сейчас молчит
	TzOnNames = reference to procedure(_Group: Integer; const _Addresses: TArray<TzPeerAddress>);
	IzNames = interface
		// Больше не говорить. После возврата _OnNames уже не позовут
		procedure Close;
	end;
//----------------------------------------------------------------------------------------------------------------------
// _Groups — списки «имя:порт», в каждом сколько угодно. Поток пошёл сразу
function AskNames(const _Groups: TArray<TArray<string>>; const _OnNames: TzOnNames): IzNames;
// Разобрать «имя:порт» или «адрес:порт»
function IsPlace(const _Text: string): Boolean;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
uses
	Winapi.Windows,
	Winapi.Winsock2,
	System.SyncObjs,
	System.Generics.Collections,
	z.net.endpoint,
	z.net.tcp;
//----------------------------------------------------------------------------------------------------------------------
type
	TzNames = class(TInterfacedObject, IzNames)
	private const
		PAUSE_KNOWN = 600*1000;            // имена найдены — спросить снова через столько
		PAUSE_UNKNOWN = 30*1000;           // есть ненайденное: может быть, сеть ещё не поднялась
	private
		FGroups: TArray<TArray<string>>;
		FOnNames: TzOnNames;
		FLock: TCriticalSection;
		FWake: TEvent;
		FIsClosed: Boolean;
		FKnown: TDictionary<string, TArray<TzPeerAddress>>;
		procedure Run;
		function AskAll: Boolean;
		class function Ask(const _Place: string): TArray<TzPeerAddress>; static;
	public
		constructor Create(const _Groups: TArray<TArray<string>>; const _OnNames: TzOnNames);
		destructor Destroy; override;
		procedure Close;
	end;
//----------------------------------------------------------------------------------------------------------------------
function IsPlace(const _Text: string): Boolean;
var
	e: TzEndpoint;
	error: string;
begin
	Result:=zParseEndpoint(_Text, [eoAllowName], e, error);
end;
//----------------------------------------------------------------------------------------------------------------------
function AskNames(const _Groups: TArray<TArray<string>>; const _OnNames: TzOnNames): IzNames;
var
	names: TzNames;
	hold: IzNames;
begin
	names:=TzNames.Create(_Groups, _OnNames);
	hold:=names;
	Result:=hold;
	zSpawn(
		procedure
		begin
			names.Run;
			hold:=nil;                     // поток держал справочник; если больше никто — он здесь и кончится
		end, nil);
end;
//----------------------------------------------------------------------------------------------------------------------
constructor TzNames.Create(const _Groups: TArray<TArray<string>>; const _OnNames: TzOnNames);
begin
	inherited Create;
	zNetStartup;
	FGroups:=_Groups;
	FOnNames:=_OnNames;
	FLock:=TCriticalSection.Create;
	FWake:=TEvent.Create(nil, True, False, '');
	FKnown:=TDictionary<string, TArray<TzPeerAddress>>.Create;
end;
//----------------------------------------------------------------------------------------------------------------------
destructor TzNames.Destroy;
begin
	FKnown.Free;
	FWake.Free;
	FLock.Free;
	zNetCleanup;
	inherited;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNames.Close;
begin
	FLock.Enter;
	FIsClosed:=True;
	FOnNames:=nil;
	FLock.Leave;
	FWake.SetEvent;
end;
//----------------------------------------------------------------------------------------------------------------------
class function TzNames.Ask(const _Place: string): TArray<TzPeerAddress>;
var
	e: TzEndpoint;
	error: string;
	hints: TAddrInfoW;
	first, item: PAddrInfoW;
	address: TzPeerAddress;
	storage: TSockAddrStorage;
begin
	Result:=nil;
	if not zParseEndpoint(_Place, [eoAllowName], e, error) then Exit;
	if e.Kind<>ekName then Exit(TArray<TzPeerAddress>.Create(TzPeerAddress.FromEndpoint(e)));
	FillChar(hints, SizeOf(hints), 0);
	hints.ai_family:=AF_UNSPEC;
	hints.ai_socktype:=SOCK_STREAM;
	first:=nil;
	if GetAddrInfoW(PChar(e.Host), PChar(IntToStr(e.Port)), hints, first)<>0 then Exit;
	try
		item:=first;
		while item<>nil do
			begin
				if (item.ai_family=AF_INET) or (item.ai_family=AF_INET6)
				then
					begin
						FillChar(storage, SizeOf(storage), 0);
						Move(item.ai_addr^, storage, item.ai_addrlen);
						address:=TzPeerAddress.FromEndpoint(zEndpointFromSockAddr(storage));
						Result:=Result+[address];
					end;
				item:=item.ai_next;
			end;
	finally
		FreeAddrInfoW(first^);
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// False — нашлось не всё
function TzNames.AskAll: Boolean;
var
	i: Integer;
	place: string;
	found, all: TArray<TzPeerAddress>;
begin
	Result:=True;
	for i:=0 to High(FGroups) do
		begin
			if FGroups[i]=nil then Continue;
			all:=nil;
			for place in FGroups[i] do
				begin
					if FIsClosed then Exit;
					found:=Ask(place);
					// DNS молчит — узел, скорее всего, там же, где был
					if found<>nil then FKnown.AddOrSetValue(place, found)
					else if not FKnown.TryGetValue(place, found) then Result:=False;
					all:=all+found;
				end;
			FLock.Enter;
			try
				if Assigned(FOnNames) then FOnNames(i, all);
			finally
				FLock.Leave;
			end;
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNames.Run;
var
	pause: Cardinal;
begin
	while not FIsClosed do
		begin
			if AskAll then pause:=PAUSE_KNOWN else pause:=PAUSE_UNKNOWN;
			FWake.WaitFor(pause);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
