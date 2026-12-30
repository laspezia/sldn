//----------------------------------------------------------------------------------------------------------------------
// АБВГД - проверка кодировки
//----------------------------------------------------------------------------------------------------------------------
// z.net.endpoint — адрес «узел:порт» из настроек: IPv4, [IPv6], * и имя узла. Разбор, проверка, пересечение адресов.
//
// Без сокетов и без WSAStartup: адреса разбирают RtlIpv4StringToAddressW / RtlIpv6StringToAddressW из ntdll — это чистый
// разбор строки, Winsock для него поднимать не надо, а значит, модуль годится и для проверки ini до старта сети.
//
// IPv6 — только в квадратных скобках: «::1:1080» иначе не разобрать, где кончается адрес. Зона IPv6 — числом после %:
// [fe80::1%12]:1080. «*» — все адреса обоих семейств; слушатель сам решает, как его открыть (0.0.0.0 и [::] с IPV6_V6ONLY).
// Порт обязателен, 1..65535.
//----------------------------------------------------------------------------------------------------------------------
unit z.net.endpoint;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	Winapi.Windows,
	Winapi.Winsock2,
	System.SysUtils;
//----------------------------------------------------------------------------------------------------------------------
type
	// ekNone — адреса нет (пустое значение, Default(TzEndpoint))
	TzEndpointKind = (ekNone, ekIPv4, ekIPv6, ekAny, ekName);

	TzEndpointOption = (eoAllowName, eoAllowAny);
	TzEndpointOptions = set of TzEndpointOption;

	TzIpBytes = array[0..15] of Byte;      // IPv4 — первые 4 байта, IPv6 — все 16; порядок сетевой

	TzEndpoint = record
		Kind: TzEndpointKind;
		Host: string;                      // IP — в каноническом виде, имя — как написано; без скобок; у * — «*»
		Port: Word;
		Bytes: TzIpBytes;
		ScopeId: Cardinal;                 // зона IPv6 (%12), 0 — без зоны
		function IsEmpty: Boolean;
		function IsLoopback: Boolean;
		// 0.0.0.0, [::] или *
		function IsUnspecified: Boolean;
		function ToString: string;         // 127.0.0.1:1080, [::1]:1080, [fe80::1%12]:1080, *:1080, proxy.lan:1080
		// sockaddr для bind/connect; только для ekIPv4 и ekIPv6, иначе 0
		function ToSockAddr(out _Addr: TSockAddrStorage): Integer;
		// слушатели на этих адресах помешают друг другу: тот же порт и тот же адрес, либо один из них — «все адреса»
		// своего семейства; IPv4 и IPv6 не пересекаются (сокет IPv6 открывается с IPV6_V6ONLY)
		function Overlaps(const _Other: TzEndpoint): Boolean;
	end;
	TzEndpoints = TArray<TzEndpoint>;
//----------------------------------------------------------------------------------------------------------------------
// Один адрес. False — в _Err причина по-английски (её видит человек, правящий ini).
function zParseEndpoint(const _S: string; _Options: TzEndpointOptions; out _E: TzEndpoint; out _Err: string): Boolean;
// Список через запятую, точку с запятой или пробелы. Пустой список — ошибка. Повторы внутри списка — ошибка.
function zParseEndpointList(const _S: string; _Options: TzEndpointOptions; out _List: TzEndpoints;
	out _Err: string): Boolean;
// Имя узла: метки из букв, цифр, «-» и «_» по 1..63 (дефис не по краям), всего до 253; только цифры с точками — не имя
function zIsValidHostName(const _S: string): Boolean;
// Канонический текст адреса: 127.0.0.1, 2001:db8::10
function zIPv4ToStr(const _B: TzIpBytes): string;
function zIPv6ToStr(const _B: TzIpBytes): string;
// sockaddr от getsockname/getpeername/accept — в TzEndpoint (ekIPv4/ekIPv6; иное — ekNone)
function zEndpointFromSockAddr(const _Addr: TSockAddrStorage): TzEndpoint;
//----------------------------------------------------------------------------------------------------------------------
//NEW: 2026-12-09  СЕТИ (digga, этап 11: AllowFrom туннеля, Exempt бана). Адрес или сеть «адрес/длина»: 192.168.0.0/16, 10.1.2.3,
//   2001:db8::/32, [2001:db8::1] (скобки можно, порта тут нет), * — все. IPv4, завёрнутый в IPv6 (::ffff:a.b.c.d), сверяется с
//   сетями IPv4: так адрес клиента IPv4 отдаёт сокет с двумя стеками.
type
	TzNetRange = record
		Kind: TzEndpointKind;              // ekIPv4 или ekIPv6
		Bytes: TzIpBytes;                  // биты за длиной префикса обнулены
		Bits: Integer;                     // 0..32 или 0..128
		function Contains(const _E: TzEndpoint): Boolean;
		function ToString: string;         // 192.168.0.0/16; адрес целиком — без /32 и /128
	end;
	TzNetRanges = TArray<TzNetRange>;
// список через запятую, точку с запятой или пробелы; пустая строка — пустой список и True. Адрес с битами за префиксом
// (192.168.1.5/24) приводится к сети. False — причина в _Err
function zParseNetRanges(const _S: string; out _List: TzNetRanges; out _Err: string): Boolean;
// адрес попадает хоть в одну сеть списка (пустой список — никуда)
function zNetRangesMatch(const _List: TzNetRanges; const _E: TzEndpoint): Boolean;
function zNetRangesText(const _List: TzNetRanges): string;
// IPv4, завёрнутый в IPv6, — обычным IPv4; прочее как есть
function zPlainIp(const _E: TzEndpoint): TzEndpoint;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
resourcestring
	rsEmpty = 'empty address';
	rsNoPort = 'port is missing, expected host:port';
	rsBadPort = 'port must be a number 1..65535, got "%s"';
	rsNeedBrackets = 'IPv6 address must be in brackets, e.g. [::1]:1080';
	rsNoBracket = 'missing "]" after IPv6 address';
	rsAfterBracket = 'expected ":port" after "]"';
	rsBadIPv4 = 'invalid IPv4 address "%s"';
	rsBadIPv6 = 'invalid IPv6 address "%s"';
	rsBadScope = 'IPv6 zone after "%%" must be a number, got "%s"';
	rsNoName = 'host names are not allowed here, use an IP address';
	rsBadName = 'invalid host name "%s"';
	rsNoAny = '"*" is not allowed here';
	rsListEmpty = 'no addresses';
	rsListDup = '%s and %s overlap';
	rsBadNet = 'invalid network "%s", expected an address or address/prefix, e.g. 192.168.0.0/16 or 2001:db8::/32';
	rsBadPrefix = 'invalid prefix length in "%s", expected 0..%d';
//----------------------------------------------------------------------------------------------------------------------
// РАЗБОР IP ИЗ NTDLL
//----------------------------------------------------------------------------------------------------------------------
type
	TIp4 = array[0..3] of Byte;
	TIp6 = array[0..15] of Byte;
//----------------------------------------------------------------------------------------------------------------------
function RtlIpv4StringToAddressW(_S: PWideChar; _Strict: ByteBool; out _Terminator: PWideChar; out _Addr: TIp4): Longint;
	stdcall; external 'ntdll.dll';
function RtlIpv6StringToAddressW(_S: PWideChar; out _Terminator: PWideChar; out _Addr: TIp6): Longint;
	stdcall; external 'ntdll.dll';
// [Ref]: функции ждут указатель, а 4-байтный массив Delphi без него передал бы значением
function RtlIpv4AddressToStringW(const [Ref] _Addr: TIp4; _S: PWideChar): PWideChar; stdcall; external 'ntdll.dll';
function RtlIpv6AddressToStringW(const [Ref] _Addr: TIp6; _S: PWideChar): PWideChar; stdcall; external 'ntdll.dll';
//----------------------------------------------------------------------------------------------------------------------
// только десятичные цифры: TryStrToInt пропустил бы «0x50», «$50» и «+80»
function TryDigits(const _S: string; _Max: Int64; out _N: Int64): Boolean;
var
	c: Char;
begin
	Result:=False;
	_N:=0;
	if (_S='') or (Length(_S)>10) then Exit;
	for c in _S do
		if CharInSet(c, ['0'..'9']) then _N:=_N*10+Ord(c)-Ord('0')
		else Exit;
	Result:=_N<=_Max;
end;
//----------------------------------------------------------------------------------------------------------------------
function ParseIPv4(const _S: string; out _A: TIp4): Boolean;
var
	t: PWideChar;
begin
	// Strict — только четыре десятичные части: «10.1» или «0x7f.1» в ini — скорее опечатка, чем замысел
	Result:=(_S<>'') and (RtlIpv4StringToAddressW(PWideChar(_S), True, t, _A)=0) and (t^=#0);
end;
//----------------------------------------------------------------------------------------------------------------------
function ParseIPv6(const _S: string; out _A: TIp6): Boolean;
var
	t: PWideChar;
begin
	Result:=(_S<>'') and (RtlIpv6StringToAddressW(PWideChar(_S), t, _A)=0) and (t^=#0);
end;
//----------------------------------------------------------------------------------------------------------------------
function IPv4ToStr(const _A: TIp4): string;
var
	buf: array[0..31] of WideChar;
begin
	RtlIpv4AddressToStringW(_A, buf);
	Result:=buf;
end;
//----------------------------------------------------------------------------------------------------------------------
function IPv6ToStr(const _A: TIp6): string;
var
	buf: array[0..63] of WideChar;
begin
	RtlIpv6AddressToStringW(_A, buf);
	Result:=buf;
end;
//----------------------------------------------------------------------------------------------------------------------
function zIPv4ToStr(const _B: TzIpBytes): string;
var
	a: TIp4;
begin
	Move(_B[0], a, 4);
	Result:=IPv4ToStr(a);
end;
//----------------------------------------------------------------------------------------------------------------------
function zIPv6ToStr(const _B: TzIpBytes): string;
var
	a: TIp6;
begin
	Move(_B[0], a, 16);
	Result:=IPv6ToStr(a);
end;
//----------------------------------------------------------------------------------------------------------------------
function zEndpointFromSockAddr(const _Addr: TSockAddrStorage): TzEndpoint;
var
	p: PByte;
begin
	Result:=Default(TzEndpoint);
	p:=PByte(@_Addr);
	Result.Port:=(p+2)^ shl 8 or (p+3)^;
	case _Addr.ss_family of
		AF_INET:
			begin
				Result.Kind:=ekIPv4;
				Move((p+4)^, Result.Bytes[0], 4);
				Result.Host:=zIPv4ToStr(Result.Bytes);
			end;
		AF_INET6:
			begin
				Result.Kind:=ekIPv6;
				Move((p+8)^, Result.Bytes[0], 16);
				Move((p+24)^, Result.ScopeId, 4);
				Result.Host:=zIPv6ToStr(Result.Bytes);
				if Result.ScopeId<>0 then Result.Host:=Result.Host+'%'+IntToStr(Result.ScopeId);
			end;
	else
		Result.Port:=0;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// ИМЯ УЗЛА
//----------------------------------------------------------------------------------------------------------------------
function zIsValidHostName(const _S: string): Boolean;
var
	labels: TArray<string>;
	l: string;
	c: Char;
	onlyDigits: Boolean;
begin
	Result:=False;
	if (_S='') or (Length(_S)>253) then Exit;
	onlyDigits:=True;
	labels:=_S.Split(['.']);
	for l in labels do
		begin
			if (l='') or (Length(l)>63) or (l[1]='-') or (l[Length(l)]='-') then Exit;
			// «_» RFC 1123 в именах узлов не допускает, но DNS и hosts его держат, и Windows такое имя разрешает
			// (такие встречаются в hosts)
			for c in l do
				if not CharInSet(c, ['a'..'z', 'A'..'Z', '0'..'9', '-', '_']) then Exit
				else if not CharInSet(c, ['0'..'9']) then onlyDigits:=False;
		end;
	// «10.0.0» или «300.1.1.1» — сломанный IPv4, а не имя
	Result:=not onlyDigits;
end;
//----------------------------------------------------------------------------------------------------------------------
// ОДИН АДРЕС
//----------------------------------------------------------------------------------------------------------------------
function zParseEndpoint(const _S: string; _Options: TzEndpointOptions; out _E: TzEndpoint; out _Err: string): Boolean;
var
	s, host, port, scope: string;
	p: Integer;
	n: Int64;
	bracketed: Boolean;
	a4: TIp4;
	a6: TIp6;
begin
	Result:=False;
	_E:=Default(TzEndpoint);
	_Err:='';
	s:=Trim(_S);
	if s='' then
		begin
			_Err:=rsEmpty;
			Exit;
		end;

	bracketed:=s[1]='[';
	if bracketed then
		begin
			p:=Pos(']', s);
			if p=0 then
				begin
					_Err:=rsNoBracket;
					Exit;
				end;
			host:=Copy(s, 2, p-2);
			if (p=Length(s)) or (s[p+1]<>':') then
				begin
					_Err:=rsAfterBracket;
					Exit;
				end;
			port:=Copy(s, p+2, MaxInt);
		end
	else
		begin
			p:=s.LastIndexOf(':')+1;
			if p=0 then
				begin
					_Err:=rsNoPort;
					Exit;
				end;
			host:=Copy(s, 1, p-1);
			port:=Copy(s, p+1, MaxInt);
			// второе двоеточие без скобок — IPv6, и порт от адреса не отделить
			if Pos(':', host)>0 then
				begin
					_Err:=rsNeedBrackets;
					Exit;
				end;
		end;

	if not TryDigits(port, 65535, n) or (n<1) then
		begin
			_Err:=Format(rsBadPort, [port]);
			Exit;
		end;
	_E.Port:=n;

	if bracketed then
		begin
			p:=Pos('%', host);
			if p>0 then
				begin
					scope:=Copy(host, p+1, MaxInt);
					host:=Copy(host, 1, p-1);
					if not TryDigits(scope, High(Cardinal), n) then
						begin
							_Err:=Format(rsBadScope, [scope]);
							Exit;
						end;
					_E.ScopeId:=n;
				end;
			if not ParseIPv6(host, a6) then
				begin
					_Err:=Format(rsBadIPv6, [host]);
					Exit;
				end;
			_E.Kind:=ekIPv6;
			Move(a6, _E.Bytes, 16);
			_E.Host:=IPv6ToStr(a6);
			if _E.ScopeId<>0 then _E.Host:=_E.Host+'%'+IntToStr(_E.ScopeId);
		end
	else if host='*' then
		begin
			if not (eoAllowAny in _Options) then
				begin
					_Err:=rsNoAny;
					Exit;
				end;
			_E.Kind:=ekAny;
			_E.Host:='*';
		end
	else if ParseIPv4(host, a4) then
		begin
			_E.Kind:=ekIPv4;
			Move(a4, _E.Bytes, 4);
			_E.Host:=IPv4ToStr(a4);
		end
	else if zIsValidHostName(host) then
		begin
			if not (eoAllowName in _Options) then
				begin
					_Err:=rsNoName;
					Exit;
				end;
			_E.Kind:=ekName;
			_E.Host:=host;
		end
	else
		begin
			if (host<>'') and CharInSet(host[1], ['0'..'9']) then _Err:=Format(rsBadIPv4, [host])
			else _Err:=Format(rsBadName, [host]);
			Exit;
		end;
	Result:=True;
end;
//----------------------------------------------------------------------------------------------------------------------
function zParseEndpointList(const _S: string; _Options: TzEndpointOptions; out _List: TzEndpoints;
	out _Err: string): Boolean;
var
	parts: TArray<string>;
	part: string;
	e: TzEndpoint;
	i: Integer;
begin
	Result:=False;
	_List:=nil;
	_Err:='';
	parts:=_S.Split([',', ';', ' ', #9], TStringSplitOptions.ExcludeEmpty);
	if Length(parts)=0 then
		begin
			_Err:=rsListEmpty;
			Exit;
		end;
	for part in parts do
		begin
			if not zParseEndpoint(part, _Options, e, _Err) then
				begin
					_Err:='"'+part+'": '+_Err;
					Exit;
				end;
			for i:=0 to High(_List) do
				if _List[i].Overlaps(e) then
					begin
						_Err:=Format(rsListDup, [_List[i].ToString, e.ToString]);
						Exit;
					end;
			_List:=_List+[e];
		end;
	Result:=True;
end;
//----------------------------------------------------------------------------------------------------------------------
// TzEndpoint
//----------------------------------------------------------------------------------------------------------------------
function TzEndpoint.IsEmpty: Boolean;
begin
	Result:=Kind=ekNone;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzEndpoint.IsLoopback: Boolean;
var
	i: Integer;
begin
	case Kind of
		ekIPv4: Result:=Bytes[0]=127;
		ekIPv6:
			begin
				// ::1 или ::ffff:127.x.x.x
				Result:=True;
				for i:=0 to 14 do
					if Bytes[i]<>0 then Result:=False;
				Result:=Result and (Bytes[15]=1);
				if not Result then
					begin
						Result:=(Bytes[10]=$FF) and (Bytes[11]=$FF) and (Bytes[12]=127);
						for i:=0 to 9 do
							if Bytes[i]<>0 then Result:=False;
					end;
			end;
		ekName: Result:=SameText(Host, 'localhost');
	else
		Result:=False;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzEndpoint.IsUnspecified: Boolean;
var
	i, n: Integer;
begin
	case Kind of
		ekAny: Exit(True);
		ekIPv4: n:=4;
		ekIPv6: n:=16;
	else
		Exit(False);
	end;
	for i:=0 to n-1 do
		if Bytes[i]<>0 then Exit(False);
	Result:=True;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzEndpoint.ToString: string;
begin
	case Kind of
		ekNone: Result:='';
		ekIPv6: Result:='['+Host+']:'+IntToStr(Port);
	else
		Result:=Host+':'+IntToStr(Port);
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzEndpoint.ToSockAddr(out _Addr: TSockAddrStorage): Integer;
var
	p: PByte;
begin
	FillChar(_Addr, SizeOf(_Addr), 0);
	p:=PByte(@_Addr);
	// sin_port и sin6_port — по смещению 2, в сетевом порядке
	(p+2)^:=Hi(Port);
	(p+3)^:=Lo(Port);
	case Kind of
		ekIPv4:
			begin
				_Addr.ss_family:=AF_INET;
				Move(Bytes, (p+4)^, 4);
				Result:=16;
			end;
		ekIPv6:
			begin
				_Addr.ss_family:=AF_INET6;
				Move(Bytes, (p+8)^, 16);
				Move(ScopeId, (p+24)^, 4);
				Result:=28;
			end;
	else
		Result:=0;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzEndpoint.Overlaps(const _Other: TzEndpoint): Boolean;
begin
	Result:=False;
	if (Port<>_Other.Port) or IsEmpty or _Other.IsEmpty then Exit;
	if (Kind=ekAny) or (_Other.Kind=ekAny) then Exit(True);
	if (Kind=ekName) or (_Other.Kind=ekName) then Exit(SameText(Host, _Other.Host) and (Kind=_Other.Kind));
	if Kind<>_Other.Kind then Exit;
	if IsUnspecified or _Other.IsUnspecified then Exit(True);
	if Kind=ekIPv4 then Result:=CompareMem(@Bytes, @_Other.Bytes, 4)
	else Result:=CompareMem(@Bytes, @_Other.Bytes, 16) and (ScopeId=_Other.ScopeId);
end;
//----------------------------------------------------------------------------------------------------------------------
// СЕТИ
//----------------------------------------------------------------------------------------------------------------------
function zPlainIp(const _E: TzEndpoint): TzEndpoint;
var
	i: Integer;
	mapped: Boolean;
begin
	Result:=_E;
	if _E.Kind<>ekIPv6 then Exit;
	mapped:=(_E.Bytes[10]=$FF) and (_E.Bytes[11]=$FF);
	for i:=0 to 9 do
		if _E.Bytes[i]<>0 then mapped:=False;
	if not mapped then Exit;
	Result.Kind:=ekIPv4;
	FillChar(Result.Bytes, SizeOf(Result.Bytes), 0);
	Move(_E.Bytes[12], Result.Bytes[0], 4);
	Result.ScopeId:=0;
	Result.Host:=zIPv4ToStr(Result.Bytes);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzNetRange.Contains(const _E: TzEndpoint): Boolean;
var
	e: TzEndpoint;
	i, full, rest: Integer;
begin
	e:=zPlainIp(_E);
	if e.Kind<>Kind then Exit(False);
	full:=Bits div 8;
	for i:=0 to full-1 do
		if e.Bytes[i]<>Bytes[i] then Exit(False);
	rest:=Bits mod 8;
	if rest>0 then
		if (e.Bytes[full] and Byte($FF shl (8-rest)))<>Bytes[full] then Exit(False);
	Result:=True;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzNetRange.ToString: string;
begin
	if Kind=ekIPv4 then
		begin
			Result:=zIPv4ToStr(Bytes);
			if Bits<32 then Result:=Result+'/'+IntToStr(Bits);
		end
	else
		begin
			Result:=zIPv6ToStr(Bytes);
			if Bits<128 then Result:=Result+'/'+IntToStr(Bits);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
function ParseNetRange(const _S: string; out _R: TzNetRange; out _Err: string): Boolean;
var
	s, addr, bits: string;
	p, i, max, full, rest: Integer;
	n: Int64;
	a4: TIp4;
	a6: TIp6;
begin
	Result:=False;
	_R:=Default(TzNetRange);
	s:=Trim(_S);
	p:=Pos('/', s);
	if p>0 then
		begin
			addr:=Trim(Copy(s, 1, p-1));
			bits:=Trim(Copy(s, p+1, MaxInt));
		end
	else
		begin
			addr:=s;
			bits:='';
		end;
	// скобки IPv6 — по привычке из Listen: тут они не нужны, но и не мешают
	if (Length(addr)>=2) and (addr[1]='[') and (addr[Length(addr)]=']') then addr:=Copy(addr, 2, Length(addr)-2);
	if ParseIPv4(addr, a4) then
		begin
			_R.Kind:=ekIPv4;
			Move(a4, _R.Bytes[0], 4);
			max:=32;
		end
	else if ParseIPv6(addr, a6) then
		begin
			_R.Kind:=ekIPv6;
			Move(a6, _R.Bytes[0], 16);
			max:=128;
		end
	else
		begin
			_Err:=Format(rsBadNet, [s]);
			Exit;
		end;
	if bits='' then n:=max
	else if not TryDigits(bits, max, n) then
		begin
			_Err:=Format(rsBadPrefix, [s, max]);
			Exit;
		end;
	_R.Bits:=n;
	// биты адреса за префиксом обнулить: «192.168.1.5/24» — это сеть 192.168.1.0/24
	full:=_R.Bits div 8;
	rest:=_R.Bits mod 8;
	for i:=full to 15 do
		if (i=full) and (rest>0) then _R.Bytes[i]:=_R.Bytes[i] and Byte($FF shl (8-rest))
		else _R.Bytes[i]:=0;
	Result:=True;
end;
//----------------------------------------------------------------------------------------------------------------------
function zParseNetRanges(const _S: string; out _List: TzNetRanges; out _Err: string): Boolean;
var
	part: string;
	r: TzNetRange;
begin
	_List:=nil;
	_Err:='';
	for part in _S.Split([',', ';', ' ', #9], TStringSplitOptions.ExcludeEmpty) do
		begin
			if Trim(part)='*' then
				begin
					r:=Default(TzNetRange);
					r.Kind:=ekIPv4;
					_List:=_List+[r];
					r.Kind:=ekIPv6;
					_List:=_List+[r];
					Continue;
				end;
			if not ParseNetRange(part, r, _Err) then
				begin
					_List:=nil;
					Exit(False);
				end;
			_List:=_List+[r];
		end;
	Result:=True;
end;
//----------------------------------------------------------------------------------------------------------------------
function zNetRangesMatch(const _List: TzNetRanges; const _E: TzEndpoint): Boolean;
var
	r: TzNetRange;
begin
	for r in _List do
		if r.Contains(_E) then Exit(True);
	Result:=False;
end;
//----------------------------------------------------------------------------------------------------------------------
function zNetRangesText(const _List: TzNetRanges): string;
var
	r: TzNetRange;
begin
	Result:='';
	for r in _List do
		begin
			if Result<>'' then Result:=Result+', ';
			Result:=Result+r.ToString;
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
