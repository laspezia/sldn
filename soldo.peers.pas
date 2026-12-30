//----------------------------------------------------------------------------------------------------------------------
// soldo.peers — записная книжка: где в сети есть другие узлы
//----------------------------------------------------------------------------------------------------------------------
// Главного сервера у монеты нет, и спросить «кто сейчас в сети» не у кого. Поэтому узлы рассказывают друг о друге: при знакомстве и раз в пять минут
// каждый присылает адреса, которые знает. Листков в книжке два:
//
//	проверенные		с ними мы говорили сами. Только их и рассказываем другим
//	понаслышке		о них рассказали. Живы ли — неизвестно; ответит — перейдёт в проверенные
//
// Разница не для порядка. Рассказывай узлы всё, что слышали, один враль заполнил бы книжки всей сети выдуманными адресами.
//
// Домашние адреса (192.168.…, fc00:…) за пределами дома ни к чему не ведут, поэтому чужим о них не говорим и от чужих не берём.
//
// Книжка лежит в папке узла, peers.txt: строка — адрес, номер узла и когда его видели. Читается глазами, правится руками.
//----------------------------------------------------------------------------------------------------------------------
unit soldo.peers;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils,
	System.Generics.Collections,
	z.net.endpoint;
//----------------------------------------------------------------------------------------------------------------------
type
	// Адрес IPv6; IPv4 внутри него — ::ffff:1.2.3.4. Так одно сравнение годится для обоих
	TzPeerAddress = packed record
	private
		function GetIsV4: Boolean;
	public
		Ip: array[0..15] of Byte;
		Port: Word;
		class operator Equal(const _A, _B: TzPeerAddress): Boolean;
		class function FromV4(_A, _B, _C, _D: Byte; _Port: Word): TzPeerAddress; static;
		// «1.2.3.4:33711» или «[2001:db8::1]:33711»; имя узла — не адрес
		class function TryParse(const _Text: string; out _Address: TzPeerAddress): Boolean; static;
		class function FromEndpoint(const _E: TzEndpoint): TzPeerAddress; static;
		function ToEndpoint: TzEndpoint;
		function ToString: string;
		// без порта: на одном адресе может быть несколько узлов, а отвечает за них один человек
		function SameHost(const _Other: TzPeerAddress): Boolean;
		function IsNone: Boolean;          // 0.0.0.0 и ::
		function IsLoopback: Boolean;
		function IsHome: Boolean;          // домашняя сеть, сеть провайдера за NAT, адреса одного провода
		property IsV4: Boolean read GetIsV4;
	end;
	TzPeer = record
		Address: TzPeerAddress;
		Id: UInt64;                        // номер, который узел выбирает себе сам при каждом запуске
		Seen: UInt64;                      // когда его видели, секунды с 1970 года; ноль — никогда
	end;
//----------------------------------------------------------------------------------------------------------------------
	TzPeerBook = class
	private const
		KNOWN_LIMIT = 128;
		HEARD_LIMIT = 64;
	private
		FKnown: TDictionary<TzPeerAddress, TzPeer>;
		FHeard: TDictionary<TzPeerAddress, TzPeer>;
		procedure Trim(_List: TDictionary<TzPeerAddress, TzPeer>; _Limit: Integer);
		function Sorted(_List: TDictionary<TzPeerAddress, TzPeer>): TArray<TzPeer>;
	public
		constructor Create;
		destructor Destroy; override;
		// Говорили сами
		procedure Meet(const _Peer: TzPeer);
		// Рассказал узел с адресом _From
		procedure Hear(const _Peers: TArray<TzPeer>; const _From: TzPeerAddress);
		procedure Forget(const _Address: TzPeerAddress);
		// Что рассказать узлу с этим адресом
		function Tell(const _To: TzPeerAddress; _Limit: Integer): TArray<TzPeer>;
		// свежие — первыми
		function Known: TArray<TzPeer>;
		function Heard: TArray<TzPeer>;
		procedure Save(const _FileName: string);
		procedure Load(const _FileName: string);
	end;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
uses
	System.Classes,
	System.IOUtils,
	System.Generics.Defaults;
//----------------------------------------------------------------------------------------------------------------------
const
	WORD_KNOWN = 'known';
	WORD_HEARD = 'heard';
//----------------------------------------------------------------------------------------------------------------------
// TzPeerAddress
//----------------------------------------------------------------------------------------------------------------------
class operator TzPeerAddress.Equal(const _A, _B: TzPeerAddress): Boolean;
begin
	Result:=CompareMem(@_A, @_B, SizeOf(TzPeerAddress));
end;
//----------------------------------------------------------------------------------------------------------------------
class function TzPeerAddress.FromV4(_A, _B, _C, _D: Byte; _Port: Word): TzPeerAddress;
begin
	FillChar(Result, SizeOf(Result), 0);
	Result.Ip[10]:=$FF;
	Result.Ip[11]:=$FF;
	Result.Ip[12]:=_A;
	Result.Ip[13]:=_B;
	Result.Ip[14]:=_C;
	Result.Ip[15]:=_D;
	Result.Port:=_Port;
end;
//----------------------------------------------------------------------------------------------------------------------
class function TzPeerAddress.FromEndpoint(const _E: TzEndpoint): TzPeerAddress;
begin
	if _E.Kind=ekIPv4 then Exit(FromV4(_E.Bytes[0], _E.Bytes[1], _E.Bytes[2], _E.Bytes[3], _E.Port));
	FillChar(Result, SizeOf(Result), 0);
	if _E.Kind<>ekIPv6 then Exit;
	Move(_E.Bytes, Result.Ip, SizeOf(Result.Ip));
	Result.Port:=_E.Port;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzPeerAddress.ToEndpoint: TzEndpoint;
begin
	Result:=Default(TzEndpoint);
	Result.Port:=Port;
	if IsV4
	then
		begin
			Result.Kind:=ekIPv4;
			Move(Ip[12], Result.Bytes, 4);
			Result.Host:=zIPv4ToStr(Result.Bytes);
		end
	else
		begin
			Result.Kind:=ekIPv6;
			Move(Ip, Result.Bytes, SizeOf(Ip));
			Result.Host:=zIPv6ToStr(Result.Bytes);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
class function TzPeerAddress.TryParse(const _Text: string; out _Address: TzPeerAddress): Boolean;
var
	e: TzEndpoint;
	error: string;
begin
	Result:=zParseEndpoint(_Text, [], e, error);
	if Result then _Address:=FromEndpoint(e) else FillChar(_Address, SizeOf(_Address), 0);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzPeerAddress.ToString: string;
begin
	Result:=ToEndpoint.ToString;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzPeerAddress.GetIsV4: Boolean;
var
	i: Integer;
begin
	for i:=0 to 9 do
		if Ip[i]<>0 then Exit(False);
	Result:=(Ip[10]=$FF) and (Ip[11]=$FF);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzPeerAddress.SameHost(const _Other: TzPeerAddress): Boolean;
begin
	Result:=CompareMem(@Ip, @_Other.Ip, SizeOf(Ip));
end;
//----------------------------------------------------------------------------------------------------------------------
function TzPeerAddress.IsNone: Boolean;
begin
	Result:=SameHost(Default(TzPeerAddress)) or SameHost(FromV4(0, 0, 0, 0, 0));
end;
//----------------------------------------------------------------------------------------------------------------------
function TzPeerAddress.IsLoopback: Boolean;
var
	one: TzPeerAddress;
begin
	if IsV4 then Exit(Ip[12]=127);
	one:=Default(TzPeerAddress);
	one.Ip[15]:=1;
	Result:=SameHost(one);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzPeerAddress.IsHome: Boolean;
begin
	if IsV4
	then
		Result:=(Ip[12]=10)                                        // 10.0.0.0/8
			or (Ip[12]=172) and (Ip[13] and $F0=16)                // 172.16.0.0/12
			or (Ip[12]=192) and (Ip[13]=168)                       // 192.168.0.0/16
			or (Ip[12]=100) and (Ip[13] and $C0=64)                // 100.64.0.0/10, сеть провайдера за NAT
			or (Ip[12]=169) and (Ip[13]=254)                       // 169.254.0.0/16, один провод
	else
		Result:=(Ip[0] and $FE=$FC)                                // fc00::/7
			or (Ip[0]=$FE) and (Ip[1] and $C0=$80);                // fe80::/10, один провод
end;
//----------------------------------------------------------------------------------------------------------------------
// TzPeerBook
//----------------------------------------------------------------------------------------------------------------------
constructor TzPeerBook.Create;
begin
	inherited;
	FKnown:=TDictionary<TzPeerAddress, TzPeer>.Create;
	FHeard:=TDictionary<TzPeerAddress, TzPeer>.Create;
end;
//----------------------------------------------------------------------------------------------------------------------
destructor TzPeerBook.Destroy;
begin
	FHeard.Free;
	FKnown.Free;
	inherited;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzPeerBook.Sorted(_List: TDictionary<TzPeerAddress, TzPeer>): TArray<TzPeer>;
begin
	Result:=_List.Values.ToArray;
	TArray.Sort<TzPeer>(Result, TComparer<TzPeer>.Construct(
		function(const _A, _B: TzPeer): Integer
		begin
			if _A.Seen>_B.Seen then Result:=-1
			else if _A.Seen<_B.Seen then Result:=1
			else Result:=0;
		end));
end;
//----------------------------------------------------------------------------------------------------------------------
// Лишними становятся те, кого не видели дольше всех
procedure TzPeerBook.Trim(_List: TDictionary<TzPeerAddress, TzPeer>; _Limit: Integer);
var
	peers: TArray<TzPeer>;
	i: Integer;
begin
	if _List.Count<=_Limit then Exit;
	peers:=Sorted(_List);
	for i:=_Limit to High(peers) do _List.Remove(peers[i].Address);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzPeerBook.Meet(const _Peer: TzPeer);
begin
	// свой же компьютер и адрес без порта никому, кроме нас, не нужны
	if _Peer.Address.IsLoopback or _Peer.Address.IsNone or (_Peer.Address.Port=0) then Exit;
	FKnown.AddOrSetValue(_Peer.Address, _Peer);
	FHeard.Remove(_Peer.Address);
	Trim(FKnown, KNOWN_LIMIT);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzPeerBook.Hear(const _Peers: TArray<TzPeer>; const _From: TzPeerAddress);
var
	peer, old: TzPeer;
	isAtHome: Boolean;
begin
	isAtHome:=_From.IsHome or _From.IsLoopback;
	for peer in _Peers do
		begin
			if peer.Address.IsLoopback or peer.Address.IsNone or (peer.Address.Port=0) or (peer.Address.IsHome and not isAtHome) then Continue;
			if FKnown.ContainsKey(peer.Address) then Continue;
			if FHeard.TryGetValue(peer.Address, old) and (old.Seen>peer.Seen) then Continue;
			FHeard.AddOrSetValue(peer.Address, peer);
		end;
	Trim(FHeard, HEARD_LIMIT);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzPeerBook.Forget(const _Address: TzPeerAddress);
begin
	FKnown.Remove(_Address);
	FHeard.Remove(_Address);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzPeerBook.Tell(const _To: TzPeerAddress; _Limit: Integer): TArray<TzPeer>;
var
	peer: TzPeer;
	isAtHome: Boolean;
begin
	isAtHome:=_To.IsHome or _To.IsLoopback;
	Result:=nil;
	for peer in Sorted(FKnown) do
		if (peer.Seen>0) and (not peer.Address.IsHome or isAtHome)
		then
			begin
				if Length(Result)=_Limit then Exit;
				Result:=Result+[peer];
			end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzPeerBook.Known: TArray<TzPeer>;
begin
	Result:=Sorted(FKnown);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzPeerBook.Heard: TArray<TzPeer>;
begin
	Result:=Sorted(FHeard);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzPeerBook.Save(const _FileName: string);
var
	lines: TStringList;
	peer: TzPeer;
begin
	lines:=TStringList.Create;
	try
		for peer in Known do lines.Add(Format('%s %s %.16x %u', [WORD_KNOWN, peer.Address.ToString, peer.Id, peer.Seen]));
		for peer in Heard do lines.Add(Format('%s %s %.16x %u', [WORD_HEARD, peer.Address.ToString, peer.Id, peer.Seen]));
		// сперва рядом, потом на место: оборвётся питание — останется прежняя книжка, а не половина новой
		lines.SaveToFile(_FileName+'.new');
		if TFile.Exists(_FileName) then TFile.Delete(_FileName);
		TFile.Move(_FileName+'.new', _FileName);
	finally
		lines.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// Строка, которую не разобрать, пропускается: книжка — не цепочка, новые адреса расскажут соседи
procedure TzPeerBook.Load(const _FileName: string);
var
	line: string;
	words: TArray<string>;
	peer: TzPeer;
begin
	if not TFile.Exists(_FileName) then Exit;
	for line in TFile.ReadAllLines(_FileName) do
		begin
			words:=line.Split([' ', #9], TStringSplitOptions.ExcludeEmpty);
			if (Length(words)<>4) or not TzPeerAddress.TryParse(words[1], peer.Address) or not TryStrToUInt64('$'+words[2], peer.Id)
				or not TryStrToUInt64(words[3], peer.Seen)
			then
				Continue;
			if words[0]=WORD_KNOWN then FKnown.AddOrSetValue(peer.Address, peer)
			else if words[0]=WORD_HEARD then FHeard.AddOrSetValue(peer.Address, peer);
		end;
	Trim(FKnown, KNOWN_LIMIT);
	Trim(FHeard, HEARD_LIMIT);
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
