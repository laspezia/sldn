//----------------------------------------------------------------------------------------------------------------------
// АБВГД - проверка кодировки
//----------------------------------------------------------------------------------------------------------------------
// z.net.tcp — TCP на Winsock2 для серверов «поток на соединение»: прослушивание, приём, соединение, чтение и запись со
// сроком, перекачка в обе стороны, потоки с малым стеком.
//
// Сокеты неблокирующие, а каждое ожидание — select с тиком: раз в тик вызов смотрит флаг остановки сервера. Так остановка
// не закрывает чужие сокеты из своего потока (closesocket под чужим recv в Windows — гонка за номер дескриптора), а просто
// поднимает флаг, и все потоки выходят сами не позже чем через тик.
//
// Перекачка — один поток на пару: читаем сторону, только когда очередь её получателя пуста, и так медленный получатель
// придерживает отправителя окном TCP; EOF одной стороны — конец записи другой (полузакрытие, как у gost), конец — когда закрыты
// оба направления, простой дольше срока, остановка или ошибка.
//
//UPD: 2026-12-05  ПОТОКИ (TzStream). Перекачка и разговор SOCKS идут не по голым сокетам, а по потокам: открытый — этот модуль,
//   TLS — z.net.tls. У TLS бывают данные, уже расшифрованные и лежащие в памяти, — select их не покажет, поэтому перекачка
//   сначала спрашивает Pending, а уж потом ждёт сокет.
//UPD: 2026-12-06  СВОИ АДРЕСА (zIsOwnAddress, zTcpConnect с _DenyOwn). Прокси, который соединяет с самой машиной, отдаёт
//   своим пользователям всё, что слушает только петлю: демон octo считает петлю своим админом. Проверяется каждый адрес
//   после разрешения имени, а не имя: «localhost» и имя, которое DNS разрешит в 127.0.0.1, — та же петля.
//UPD: 2026-12-07  zStreamPump — вторая пара счётчиков: туннель считает байты и в целом, и по пользователю (digga, этап 7).
//UPD: 2026-12-08  zStreamPump — счётчики списком: ещё и байты самого соединения (digga, этап 9: список соединений).
//UPD: 2026-12-09  KEEPALIVE И СКОРОСТЬ (digga, этап 11). zTcpKeepAlive: без неё оборванное соединение (клиент пропал без FIN —
//   уснул ноутбук, сменилась сеть) при простое без срока висит вечно, а у нас на нём поток. TzRate — предел скорости, общий для
//   всех соединений пользователя: перекачка не читает сторону, пока её ведро в долгу, и медленный предел придерживает
//   отправителя окном TCP так же, как медленный получатель.
//UPD: 2026-12-16  TzStream.OutPending и Flush — виртуальные: слои MTProxy (z.net.mtproxy) лежат над другим потоком, и очередь — у
//   нижнего. zTcpNoDelay, Z_ERR_BAD_RECORD.
//UPD: 2026-12-16  TzPumpResult.Side — на чьей стороне случилась ошибка, zTcpResetOnClose — закрыть сокет сбросом (RST), а не
//   концом передачи (FIN): посредник, который не хочет быть замеченным, передаёт обрыв таким, каким получил (digga, этап 16).
//   zStreamPump с _HalfMs — свой, короткий срок простоя, когда одна сторона уже закончила: ушедший посетитель не держит поток.
//----------------------------------------------------------------------------------------------------------------------
unit z.net.tcp;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	Winapi.Windows,
	Winapi.Winsock2,
	System.SysUtils,
	z.net.endpoint;
//----------------------------------------------------------------------------------------------------------------------
const
	Z_TCP_TICK_MS = 500;          // как часто ждущий вызов смотрит флаг остановки
	Z_TCP_CHUNK = 32*1024;        // буфер перекачки на направление, как у gost
	Z_TCP_BACKLOG = 4096;         // очередь прослушивания (SOMAXCONN_HINT); Windows ограничит сама
	// код отказа zTcpConnect с _DenyOwn: цель — эта машина. Бит 29 — коды приложений, с кодами Windows не совпадёт
	Z_ERR_OWN_ADDRESS = $20000001;
	Z_ERR_BAD_RECORD = $20000002; //NEW: 2026-12-16  в потоке не то, что обещал его слой (z.net.mtproxy: не запись TLS)
//----------------------------------------------------------------------------------------------------------------------
type
	TzThreadCounter = record
		Live: Integer;
		Peak: Integer;
		Total: Int64;
	end;
	PzThreadCounter = ^TzThreadCounter;

	TzPumpEnd = (peEof, peIdle, peStop, peError);

	TzPumpResult = record
		Up: Int64;                  // A -> B
		Down: Int64;                // B -> A
		Ended: TzPumpEnd;
		Error: Integer;             // код WSA при peError
		Side: Integer;              //NEW: 2026-12-16  при peError: 1 — сломался _A, 2 — _B, 0 — неизвестно
	end;

	// поток поверх неблокирующего сокета: открытый (этот класс) или TLS (z.net.tls.TzTlsStream). Read и Write не ждут: Write
	// кладёт в очередь (TLS — зашифрованным), Flush отдаёт сокету, сколько возьмёт. Ожидания со сроком и флагом остановки —
	// RecvWait и SendWait. Сокет поток не закрывает: им владеет вызывающий
	TzStream = class
	protected
		FSock: TSocket;
		FOut: TBytes;
		FOutOff: Integer;
		FOutLen: Integer;
		procedure QueueRaw(const _Buf; _Len: Integer);
	public
		constructor Create(_S: TSocket);
		// данные есть без чтения сокета (у TLS — расшифрованный остаток): select их не покажет
		function Pending: Boolean; virtual;
		// >0 — байт, 0 — EOF, -1 — нет данных (_Err=WSAEWOULDBLOCK) или ошибка
		function Read(var _Buf; _Len: Integer; out _Err: Integer): Integer; virtual;
		procedure Write(const _Buf; _Len: Integer); virtual;
		function OutPending: Integer; virtual;
		// False — ошибка сокета (_Err); недоотправленное остаётся в очереди до следующего раза
		function Flush(out _Err: Integer): Boolean; virtual;
		// конец передачи в эту сторону — когда очередь пуста
		procedure CloseWrite; virtual;
		function RecvWait(var _Buf; _Len: Integer; _Deadline: UInt64; _Stop: PBoolean; out _Err: Integer): Integer;
		function SendWait(const _Buf; _Len: Integer; _Deadline: UInt64; _Stop: PBoolean; out _Err: Integer): Boolean;
		property Socket: TSocket read FSock;
	end;

	// предел скорости — ведро байт на всех, кто его делит. Тратить можно в долг (порция перекачки целиком), следующая порция
	// ждёт, пока долг не вернётся; запас — на секунду. Rate=0 — без предела. Потокобезопасно
	TzRate = class
	private
		FLock: TObject;
		FRate: Int64;               // байт в секунду
		FTokens: Double;
		FLast: UInt64;
		procedure Refill;
	public
		constructor Create(_BytesPerSec: Int64 = 0);
		destructor Destroy; override;
		procedure SetRate(_BytesPerSec: Int64);
		// сколько байт можно взять сейчас: <=0 — ждать (WaitMs), без предела — MaxInt
		function Budget: Int64;
		// мс до следующей порции; 0 — можно сейчас
		function WaitMs: Integer;
		procedure Spend(_N: Int64);
		// UDP: взять _N, если есть; нет — False (пакет отбрасывается: придержать отправителя UDP нечем)
		function TryTake(_N: Int64): Boolean;
		property Rate: Int64 read FRate;
	end;
//----------------------------------------------------------------------------------------------------------------------
// WSAStartup со счётчиком: первый вызов поднимает Winsock, парный zNetCleanup последнего — опускает
procedure zNetStartup;
procedure zNetCleanup;
// текст ошибки WSA для лога: 'connection refused (10061)'
function zNetErrText(_Err: Integer): string;
// поток с резервом стека _StackKB; исключение из _Proc глотается (выше его некому поймать) — ловить и писать в лог внутри
procedure zSpawn(const _Proc: TProc; _Counter: PzThreadCounter; _StackKB: Cardinal = 256);

// «*» — два сокета: 0.0.0.0 и [::]; IPv6 всегда с IPV6_V6ONLY, чтобы [::] не занимал порт IPv4; SO_EXCLUSIVEADDRUSE
function zTcpListen(const _E: TzEndpoint; out _Sockets: TArray<TSocket>; out _Err: string): Boolean;
// INVALID_SOCKET — остановка или ошибка (_Err); принятый сокет — неблокирующий
function zTcpAccept(_L: TSocket; _Stop: PBoolean; out _Peer: TzEndpoint; out _Err: Integer): TSocket;
// ekIPv4/ekIPv6 — сразу; ekName — GetAddrInfoW и все адреса по очереди, пока не выйдет; срок — на всё вместе.
// _DenyOwn — адреса этой машины (zIsOwnAddress) пропускаются; не осталось других — _Err = Z_ERR_OWN_ADDRESS
function zTcpConnect(const _E: TzEndpoint; _TimeoutMs: Integer; _Stop: PBoolean; out _Err: Integer;
	_DenyOwn: Boolean = False): TSocket;
// адрес этой машины: петля (и IPv4 петли, завёрнутый в IPv6), 0.0.0.0 и [::] (Windows соединяет с ними как с петлёй) и
// адреса её интерфейсов; имя — False (разрешать его — дело вызывающего)
function zIsOwnAddress(const _E: TzEndpoint): Boolean;
// >0 — байт прочитано, 0 — EOF, -1 — ошибка: _Err — код WSA, WSAETIMEDOUT — срок, WSAEINTR — остановка
function zTcpRecv(_S: TSocket; var _Buf; _Len: Integer; _Deadline: UInt64; _Stop: PBoolean; out _Err: Integer): Integer;
function zTcpSendAll(_S: TSocket; const _Buf; _Len: Integer; _Deadline: UInt64; _Stop: PBoolean; out _Err: Integer): Boolean;
function zTcpLocal(_S: TSocket): TzEndpoint;
function zTcpPeer(_S: TSocket): TzEndpoint;
// перекачка между двумя потоками; _IdleMs=0 — без срока простоя; _Up/_Down — счётчики A->B и B->A (nil в списке пропускается):
// растут по ходу, а не в конце — общие туннеля, пользователя, самого соединения
function zStreamPump(_A, _B: TzStream; _IdleMs: Integer; _Stop: PBoolean; const _Up, _Down: array of PInt64): TzPumpResult;
	overload;
// то же с пределами скорости направлений (nil — без предела)
function zStreamPump(_A, _B: TzStream; _IdleMs: Integer; _Stop: PBoolean; const _Up, _Down: array of PInt64;
	_UpRate, _DownRate: TzRate; _HalfMs: Integer = 0): TzPumpResult; overload;
// TCP keepalive: проба после _IdleSec без данных, затем раз в _IntervalSec; число проб _Count — с Windows 10 1703 (раньше
// Windows берёт 10). False — не вышло: сокет работает и без неё
function zTcpKeepAlive(_S: TSocket; _IdleSec: Integer; _IntervalSec: Integer = 10; _Count: Integer = 5): Boolean;
//NEW: 2026-12-16  мелкие порции — сразу, без склейки (алгоритм Нейгла): переписка ходит пакетами в десятки байт
procedure zTcpNoDelay(_S: TSocket);
//NEW: 2026-12-16  closesocket этого сокета оборвёт соединение сбросом (RST), а неотправленное пропадёт
procedure zTcpResetOnClose(_S: TSocket);
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SyncObjs;
//----------------------------------------------------------------------------------------------------------------------
resourcestring
	rsNotIp = '%s: can listen only on an IP address or *';
	rsOwnAddress = 'an address of this computer, not allowed';
	rsBadRecord = 'not the expected protocol in the stream';
//----------------------------------------------------------------------------------------------------------------------
const
	IPV6_V6ONLY = 27;
//----------------------------------------------------------------------------------------------------------------------
var
	GStartups: Integer;
//----------------------------------------------------------------------------------------------------------------------
procedure zNetStartup;
var
	wsa: TWSAData;
begin
	if TInterlocked.Increment(GStartups)=1 then
		if WSAStartup($0202, wsa)<>0 then
			begin
				TInterlocked.Decrement(GStartups);
				RaiseLastOSError;
			end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure zNetCleanup;
begin
	if TInterlocked.Decrement(GStartups)=0 then WSACleanup;
end;
//----------------------------------------------------------------------------------------------------------------------
function zNetErrText(_Err: Integer): string;
begin
	if _Err=Z_ERR_OWN_ADDRESS then Exit(rsOwnAddress);
	if _Err=Z_ERR_BAD_RECORD then Exit(rsBadRecord);
	Result:=Format('%s (%d)', [Trim(SysErrorMessage(_Err)).TrimRight(['.']), _Err]);
end;
//----------------------------------------------------------------------------------------------------------------------
// ПОТОКИ
//----------------------------------------------------------------------------------------------------------------------
type
	TzJob = class
		Proc: TProc;
		Counter: PzThreadCounter;
	end;
//----------------------------------------------------------------------------------------------------------------------
function JobThread(_P: Pointer): Integer;
var
	job: TzJob;
begin
	job:=TzJob(_P);
	try
		try
			job.Proc();
		except
			// необработанное исключение потока, созданного BeginThread, снимает весь процесс — а это служба
		end;
	finally
		if job.Counter<>nil then TInterlocked.Decrement(job.Counter.Live);
		job.Free;
	end;
	Result:=0;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure zSpawn(const _Proc: TProc; _Counter: PzThreadCounter; _StackKB: Cardinal);
var
	job: TzJob;
	tid: TThreadID;
	h: THandle;
	n, p: Integer;
begin
	job:=TzJob.Create;
	job.Proc:=_Proc;
	job.Counter:=_Counter;
	if _Counter<>nil then
		begin
			n:=TInterlocked.Increment(_Counter.Live);
			TInterlocked.Increment(_Counter.Total);
			repeat
				p:=_Counter.Peak;
			until (n<=p) or (TInterlocked.CompareExchange(_Counter.Peak, n, p)=p);
		end;
	// резерв, а не фиксация: сотням потоков перекачки 1 МБ стека по умолчанию ни к чему
	h:=BeginThread(nil, _StackKB*1024, JobThread, job, STACK_SIZE_PARAM_IS_A_RESERVATION, tid);
	if h=0 then
		begin
			if _Counter<>nil then TInterlocked.Decrement(_Counter.Live);
			job.Free;
			RaiseLastOSError;
		end;
	CloseHandle(h);
end;
//----------------------------------------------------------------------------------------------------------------------
// ОЖИДАНИЕ
//----------------------------------------------------------------------------------------------------------------------
procedure SetNonBlocking(_S: TSocket);
var
	v: u_long;
begin
	v:=1;
	ioctlsocket(_S, Integer(FIONBIO), v);
end;
//----------------------------------------------------------------------------------------------------------------------
function Stopped(_Stop: PBoolean): Boolean; inline;
begin
	Result:=(_Stop<>nil) and _Stop^;
end;
//----------------------------------------------------------------------------------------------------------------------
// ждать готовности одного сокета не дольше тика и срока; 1 — готов, 0 — тик прошёл, -1 — ошибка select
function WaitOne(_S: TSocket; _Write: Boolean; _Deadline: UInt64): Integer;
var
	fs, fe: TFdSet;
	tv: TTimeVal;
	ms: UInt64;
	now: UInt64;
begin
	FD_ZERO(fs);
	_FD_SET(_S, fs);
	FD_ZERO(fe);
	_FD_SET(_S, fe);
	ms:=Z_TCP_TICK_MS;
	now:=GetTickCount64;
	if _Deadline<>0 then
		if _Deadline<=now then ms:=0
		else if _Deadline-now<ms then ms:=_Deadline-now;
	tv.tv_sec:=ms div 1000;
	tv.tv_usec:=(ms mod 1000)*1000;
	// исключения — для неудачного неблокирующего connect: Windows сообщает о нём так, а не готовностью к записи
	if _Write then Result:=select(0, nil, @fs, @fe, @tv) else Result:=select(0, @fs, nil, @fe, @tv);
end;
//----------------------------------------------------------------------------------------------------------------------
function zTcpRecv(_S: TSocket; var _Buf; _Len: Integer; _Deadline: UInt64; _Stop: PBoolean; out _Err: Integer): Integer;
begin
	_Err:=0;
	while True do
		begin
			Result:=recv(_S, _Buf, _Len, 0);
			if Result>=0 then Exit;
			_Err:=WSAGetLastError;
			if _Err<>WSAEWOULDBLOCK then Exit(-1);
			_Err:=0;
			if Stopped(_Stop) then
				begin
					_Err:=WSAEINTR;
					Exit(-1);
				end;
			if (_Deadline<>0) and (GetTickCount64>=_Deadline) then
				begin
					_Err:=WSAETIMEDOUT;
					Exit(-1);
				end;
			if WaitOne(_S, False, _Deadline)<0 then
				begin
					_Err:=WSAGetLastError;
					Exit(-1);
				end;
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
function zTcpSendAll(_S: TSocket; const _Buf; _Len: Integer; _Deadline: UInt64; _Stop: PBoolean; out _Err: Integer): Boolean;
var
	p: PByte;
	n: Integer;
begin
	_Err:=0;
	p:=@_Buf;
	while _Len>0 do
		begin
			n:=send(_S, p^, _Len, 0);
			if n>0 then
				begin
					Inc(p, n);
					Dec(_Len, n);
					Continue;
				end;
			_Err:=WSAGetLastError;
			if _Err<>WSAEWOULDBLOCK then Exit(False);
			_Err:=0;
			if Stopped(_Stop) then
				begin
					_Err:=WSAEINTR;
					Exit(False);
				end;
			if (_Deadline<>0) and (GetTickCount64>=_Deadline) then
				begin
					_Err:=WSAETIMEDOUT;
					Exit(False);
				end;
			if WaitOne(_S, True, _Deadline)<0 then
				begin
					_Err:=WSAGetLastError;
					Exit(False);
				end;
		end;
	Result:=True;
end;
//----------------------------------------------------------------------------------------------------------------------
// ПРОСЛУШИВАНИЕ И ПРИЁМ
//----------------------------------------------------------------------------------------------------------------------
function ListenOne(const _E: TzEndpoint; out _S: TSocket; out _Err: string): Boolean;
var
	sa: TSockAddrStorage;
	len, one, e: Integer;
begin
	Result:=False;
	len:=_E.ToSockAddr(sa);
	_S:=socket(sa.ss_family, SOCK_STREAM, IPPROTO_TCP);
	if _S=INVALID_SOCKET then
		begin
			_Err:=Format('%s: %s', [_E.ToString, zNetErrText(WSAGetLastError)]);
			Exit;
		end;
	one:=1;
	// чужой процесс не должен сесть на тот же порт поверх нас (SO_REUSEADDR в Windows это позволяет)
	setsockopt(_S, SOL_SOCKET, Integer(SO_EXCLUSIVEADDRUSE), @one, SizeOf(one));
	if sa.ss_family=AF_INET6 then setsockopt(_S, IPPROTO_IPV6, IPV6_V6ONLY, @one, SizeOf(one));
	// очередь — SOMAXCONN_HINT(N), то есть -N (Windows 8+, сама ограничит 200..65535): залп в тысячу подключений иначе
	// переполняет очередь, клиент повторяет SYN и ждёт секунды
	if (bind(_S, PSockAddr(@sa)^, len)<>0) or (listen(_S, -Z_TCP_BACKLOG)<>0) then
		begin
			e:=WSAGetLastError;
			closesocket(_S);
			_S:=INVALID_SOCKET;
			_Err:=Format('%s: %s', [_E.ToString, zNetErrText(e)]);
			Exit;
		end;
	SetNonBlocking(_S);
	Result:=True;
end;
//----------------------------------------------------------------------------------------------------------------------
function zTcpListen(const _E: TzEndpoint; out _Sockets: TArray<TSocket>; out _Err: string): Boolean;
var
	list: TArray<TzEndpoint>;
	e: TzEndpoint;
	s: TSocket;
begin
	_Sockets:=nil;
	_Err:='';
	if _E.Kind=ekAny then
		begin
			e:=Default(TzEndpoint);
			e.Kind:=ekIPv4;
			e.Host:='0.0.0.0';
			e.Port:=_E.Port;
			list:=[e];
			e.Kind:=ekIPv6;
			e.Host:='::';
			list:=list+[e];
		end
	else list:=[_E];
	for e in list do
		begin
			if not (e.Kind in [ekIPv4, ekIPv6]) then
				begin
					_Err:=Format(rsNotIp, [_E.ToString]);
					Result:=False;
				end
			else Result:=ListenOne(e, s, _Err);
			if not Result then
				begin
					for s in _Sockets do closesocket(s);
					_Sockets:=nil;
					Exit;
				end;
			_Sockets:=_Sockets+[s];
		end;
	Result:=True;
end;
//----------------------------------------------------------------------------------------------------------------------
function zTcpAccept(_L: TSocket; _Stop: PBoolean; out _Peer: TzEndpoint; out _Err: Integer): TSocket;
var
	sa: TSockAddrStorage;
	len: Integer;
begin
	_Peer:=Default(TzEndpoint);
	_Err:=0;
	while not Stopped(_Stop) do
		begin
			len:=SizeOf(sa);
			Result:=accept(_L, PSockAddr(@sa), @len);
			if Result<>INVALID_SOCKET then
				begin
					SetNonBlocking(Result);
					_Peer:=zEndpointFromSockAddr(sa);
					Exit;
				end;
			_Err:=WSAGetLastError;
			// клиент сбросил соединение, пока оно ждало в очереди, — это не беда сервера
			if (_Err<>WSAEWOULDBLOCK) and (_Err<>WSAECONNRESET) then Exit;
			_Err:=0;
			if WaitOne(_L, False, 0)<0 then
				begin
					_Err:=WSAGetLastError;
					Exit(INVALID_SOCKET);
				end;
		end;
	_Err:=WSAEINTR;
	Result:=INVALID_SOCKET;
end;
//----------------------------------------------------------------------------------------------------------------------
// СОЕДИНЕНИЕ
//----------------------------------------------------------------------------------------------------------------------
function ConnectOne(const _Sa: TSockAddrStorage; _Len: Integer; _Deadline: UInt64; _Stop: PBoolean; out _Err: Integer): TSocket;
var
	sa: TSockAddrStorage;
	r, len: Integer;
begin
	_Err:=0;
	sa:=_Sa;
	Result:=socket(sa.ss_family, SOCK_STREAM, IPPROTO_TCP);
	if Result=INVALID_SOCKET then
		begin
			_Err:=WSAGetLastError;
			Exit;
		end;
	SetNonBlocking(Result);
	if connect(Result, PSockAddr(@sa)^, _Len)<>0 then
		begin
			_Err:=WSAGetLastError;
			if _Err=WSAEWOULDBLOCK then
				begin
					_Err:=0;
					while True do
						begin
							if Stopped(_Stop) then
								begin
									_Err:=WSAEINTR;
									Break;
								end;
							if GetTickCount64>=_Deadline then
								begin
									_Err:=WSAETIMEDOUT;
									Break;
								end;
							r:=WaitOne(Result, True, _Deadline);
							if r<0 then
								begin
									_Err:=WSAGetLastError;
									Break;
								end;
							if r=0 then Continue;
							// готов: успех — в наборе записи, неудача — в наборе исключений; узнать, что именно, — SO_ERROR
							len:=SizeOf(_Err);
							getsockopt(Result, SOL_SOCKET, SO_ERROR, PAnsiChar(@_Err), len);
							Break;
						end;
				end;
		end;
	if _Err<>0 then
		begin
			closesocket(Result);
			Result:=INVALID_SOCKET;
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
function zIsOwnAddress(const _E: TzEndpoint): Boolean;
var
	e: TzEndpoint;
	sa: TSockAddrStorage;
	len, i: Integer;
	s: TSocket;
	mapped: Boolean;
begin
	e:=_E;
	// IPv4, завёрнутый в IPv6 (::ffff:a.b.c.d), — это IPv4: пробная привязка сокета IPv6 к нему правды не скажет
	if e.Kind=ekIPv6 then
		begin
			mapped:=(e.Bytes[10]=$FF) and (e.Bytes[11]=$FF);
			for i:=0 to 9 do
				if e.Bytes[i]<>0 then mapped:=False;
			if mapped then
				begin
					Move(e.Bytes[12], e.Bytes[0], 4);
					FillChar(e.Bytes[4], 12, 0);
					e.Kind:=ekIPv4;
					e.ScopeId:=0;
				end;
		end;
	if not (e.Kind in [ekIPv4, ekIPv6]) then Exit(False);
	if e.IsLoopback or e.IsUnspecified then Exit(True);
	// свои адреса — пробной привязкой: к чужому bind даёт WSAEADDRNOTAVAIL. Список интерфейсов пришлось бы обновлять —
	// DHCP, Yggdrasil и временные адреса IPv6 меняют его на ходу; привязка видит его таким, какой он сейчас
	e.Port:=0;
	len:=e.ToSockAddr(sa);
	s:=socket(sa.ss_family, SOCK_STREAM, IPPROTO_TCP);
	// не знаем — значит, своя: лучше отказать цели, чем пустить к себе
	if s=INVALID_SOCKET then Exit(True);
	try
		Result:=(bind(s, PSockAddr(@sa)^, len)=0) or (WSAGetLastError<>WSAEADDRNOTAVAIL);
	finally
		closesocket(s);
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function zTcpConnect(const _E: TzEndpoint; _TimeoutMs: Integer; _Stop: PBoolean; out _Err: Integer;
	_DenyOwn: Boolean = False): TSocket;
var
	deadline: UInt64;
	sa: TSockAddrStorage;
	len: Integer;
	hints: TAddrInfoW;
	res, ai: PaddrinfoW;
	tried, denied: Boolean;
begin
	Result:=INVALID_SOCKET;
	deadline:=GetTickCount64+UInt64(_TimeoutMs);
	case _E.Kind of
		ekIPv4, ekIPv6:
			begin
				if _DenyOwn and zIsOwnAddress(_E) then
					begin
						_Err:=Z_ERR_OWN_ADDRESS;
						Exit;
					end;
				len:=_E.ToSockAddr(sa);
				Result:=ConnectOne(sa, len, deadline, _Stop, _Err);
			end;
		ekName:
			begin
				if _E.Host='' then
					begin
						_Err:=WSAHOST_NOT_FOUND;
						Exit;
					end;
				FillChar(hints, SizeOf(hints), 0);
				hints.ai_family:=AF_UNSPEC;
				hints.ai_socktype:=SOCK_STREAM;
				hints.ai_protocol:=IPPROTO_TCP;
				// разрешение имени ждёт само, без флага остановки: GetAddrInfoW не прервать
				_Err:=GetAddrInfoW(PChar(_E.Host), PChar(IntToStr(_E.Port)), hints, res);
				if _Err<>0 then Exit;
				tried:=False;
				denied:=False;
				try
					ai:=res;
					while ai<>nil do
						begin
							FillChar(sa, SizeOf(sa), 0);
							Move(ai.ai_addr^, sa, ai.ai_addrlen);
							// проверяем то, с чем соединимся, а не имя: второй запрос к DNS мог бы ответить иначе
							if _DenyOwn and zIsOwnAddress(zEndpointFromSockAddr(sa)) then
								begin
									denied:=True;
									ai:=ai.ai_next;
									Continue;
								end;
							tried:=True;
							Result:=ConnectOne(sa, Integer(ai.ai_addrlen), deadline, _Stop, _Err);
							if (Result<>INVALID_SOCKET) or (_Err=WSAEINTR) or (_Err=WSAETIMEDOUT) then Break;
							ai:=ai.ai_next;
						end;
				finally
					FreeAddrInfoW(res^);
				end;
				if denied and not tried then _Err:=Z_ERR_OWN_ADDRESS;
			end;
	else
		_Err:=WSAEAFNOSUPPORT;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function zTcpLocal(_S: TSocket): TzEndpoint;
var
	sa: TSockAddrStorage;
	len: Integer;
begin
	FillChar(sa, SizeOf(sa), 0);
	len:=SizeOf(sa);
	getsockname(_S, PSockAddr(@sa)^, len);
	Result:=zEndpointFromSockAddr(sa);
end;
//----------------------------------------------------------------------------------------------------------------------
function zTcpPeer(_S: TSocket): TzEndpoint;
var
	sa: TSockAddrStorage;
	len: Integer;
begin
	FillChar(sa, SizeOf(sa), 0);
	len:=SizeOf(sa);
	getpeername(_S, PSockAddr(@sa)^, len);
	Result:=zEndpointFromSockAddr(sa);
end;
//----------------------------------------------------------------------------------------------------------------------
// ПОТОК
//----------------------------------------------------------------------------------------------------------------------
constructor TzStream.Create(_S: TSocket);
begin
	inherited Create;
	FSock:=_S;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzStream.Pending: Boolean;
begin
	Result:=False;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzStream.Read(var _Buf; _Len: Integer; out _Err: Integer): Integer;
begin
	_Err:=0;
	Result:=recv(FSock, _Buf, _Len, 0);
	if Result<0 then
		begin
			_Err:=WSAGetLastError;
			Result:=-1;
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzStream.QueueRaw(const _Buf; _Len: Integer);
begin
	if _Len<=0 then Exit;
	// сдвиг отправленного к началу — только когда не хватает места: очередь обычно пуста или почти пуста
	if FOutLen+_Len>Length(FOut) then
		begin
			if FOutOff>0 then
				begin
					if FOutLen>FOutOff then Move(FOut[FOutOff], FOut[0], FOutLen-FOutOff);
					Dec(FOutLen, FOutOff);
					FOutOff:=0;
				end;
			if FOutLen+_Len>Length(FOut) then SetLength(FOut, FOutLen+_Len);
		end;
	Move(_Buf, FOut[FOutLen], _Len);
	Inc(FOutLen, _Len);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzStream.Write(const _Buf; _Len: Integer);
begin
	QueueRaw(_Buf, _Len);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzStream.OutPending: Integer;
begin
	Result:=FOutLen-FOutOff;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzStream.Flush(out _Err: Integer): Boolean;
var
	n: Integer;
begin
	_Err:=0;
	while FOutOff<FOutLen do
		begin
			n:=send(FSock, FOut[FOutOff], FOutLen-FOutOff, 0);
			if n>0 then
				begin
					Inc(FOutOff, n);
					Continue;
				end;
			_Err:=WSAGetLastError;
			if _Err=WSAEWOULDBLOCK then
				begin
					_Err:=0;
					Exit(True);
				end;
			Exit(False);
		end;
	FOutOff:=0;
	FOutLen:=0;
	Result:=True;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzStream.CloseWrite;
begin
	shutdown(FSock, SD_SEND);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzStream.RecvWait(var _Buf; _Len: Integer; _Deadline: UInt64; _Stop: PBoolean; out _Err: Integer): Integer;
begin
	while True do
		begin
			Result:=Read(_Buf, _Len, _Err);
			if Result>=0 then Exit;
			if _Err<>WSAEWOULDBLOCK then Exit(-1);
			if Stopped(_Stop) then
				begin
					_Err:=WSAEINTR;
					Exit(-1);
				end;
			if (_Deadline<>0) and (GetTickCount64>=_Deadline) then
				begin
					_Err:=WSAETIMEDOUT;
					Exit(-1);
				end;
			if not Pending and (WaitOne(FSock, False, _Deadline)<0) then
				begin
					_Err:=WSAGetLastError;
					Exit(-1);
				end;
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzStream.SendWait(const _Buf; _Len: Integer; _Deadline: UInt64; _Stop: PBoolean; out _Err: Integer): Boolean;
begin
	Write(_Buf, _Len);
	while True do
		begin
			if not Flush(_Err) then Exit(False);
			if OutPending=0 then Exit(True);
			if Stopped(_Stop) then
				begin
					_Err:=WSAEINTR;
					Exit(False);
				end;
			if (_Deadline<>0) and (GetTickCount64>=_Deadline) then
				begin
					_Err:=WSAETIMEDOUT;
					Exit(False);
				end;
			if WaitOne(FSock, True, _Deadline)<0 then
				begin
					_Err:=WSAGetLastError;
					Exit(False);
				end;
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
// ПЕРЕКАЧКА
//----------------------------------------------------------------------------------------------------------------------
function zStreamPump(_A, _B: TzStream; _IdleMs: Integer; _Stop: PBoolean; const _Up, _Down: array of PInt64): TzPumpResult;
begin
	Result:=zStreamPump(_A, _B, _IdleMs, _Stop, _Up, _Down, nil, nil);
end;
//----------------------------------------------------------------------------------------------------------------------
function zStreamPump(_A, _B: TzStream; _IdleMs: Integer; _Stop: PBoolean; const _Up, _Down: array of PInt64;
	_UpRate, _DownRate: TzRate; _HalfMs: Integer): TzPumpResult;
type
	TSide = record
		Src, Dst: TzStream;
		Eof: Boolean;
		Shut: Boolean;
		Bytes: Int64;
		Counters: TArray<PInt64>;
		Rate: TzRate;
	end;
var
	d: array[0..1] of TSide;
	res: TzPumpResult;
	r, w: TFdSet;
	tv: TTimeVal;
	i, n, err, wait, ms: Integer;
	any, moved: Boolean;
	last: UInt64;
	buf: PByte;
	c: PInt64;

	// сторону можно читать: предел скорости не в долгу. wait — меньшее из ожиданий тех, кто в долгу
	function Ready(_I: Integer): Boolean;
	var
		ms: Integer;
	begin
		if d[_I].Rate=nil then Exit(True);
		ms:=d[_I].Rate.WaitMs;
		Result:=ms=0;
		if not Result and (ms<wait) then wait:=ms;
	end;

	// взять порцию из источника и поставить в очередь получателю; False — ошибка, res заполнен
	function Take(_I: Integer): Boolean;
	var
		cnt: PInt64;
		len: Integer;
		b: Int64;
	begin
		Result:=True;
		len:=Z_TCP_CHUNK;
		// под пределом — не больше того, что есть в ведре (но не мельче 4 КБ): иначе медленный предел ходил бы рывками
		// по 32 КБ с паузами в секунды
		if d[_I].Rate<>nil then
			begin
				b:=d[_I].Rate.Budget;
				if b<len then
					if b<4096 then len:=4096 else len:=b;
			end;
		n:=d[_I].Src.Read(buf^, len, err);
		if n>0 then
			begin
				d[_I].Dst.Write(buf^, n);
				Inc(d[_I].Bytes, n);
				for cnt in d[_I].Counters do TInterlocked.Add(cnt^, n);
				if d[_I].Rate<>nil then d[_I].Rate.Spend(n);
				last:=GetTickCount64;
				moved:=True;
				if not d[_I].Dst.Flush(err) then
					begin
						Result:=False;
						res.Side:=2-_I;     // получатель: у направления 0 это _B
					end;
			end
		else if n=0 then
			begin
				d[_I].Eof:=True;
				moved:=True;
			end
		else if err<>WSAEWOULDBLOCK then
			begin
				Result:=False;
				res.Side:=1+_I;         // источник: у направления 0 это _A
			end;
		if not Result then
			begin
				res.Ended:=peError;
				res.Error:=err;
			end;
	end;

begin
	res:=Default(TzPumpResult);
	d[0].Src:=_A;
	d[0].Dst:=_B;
	d[0].Counters:=nil;
	d[0].Rate:=_UpRate;
	for c in _Up do
		if c<>nil then d[0].Counters:=d[0].Counters+[c];
	d[1].Src:=_B;
	d[1].Dst:=_A;
	d[1].Counters:=nil;
	d[1].Rate:=_DownRate;
	for c in _Down do
		if c<>nil then d[1].Counters:=d[1].Counters+[c];
	for i:=0 to 1 do
		begin
			d[i].Eof:=False;
			d[i].Shut:=False;
			d[i].Bytes:=0;
		end;
	GetMem(buf, Z_TCP_CHUNK);
	last:=GetTickCount64;
	try
		while True do
			begin
				if Stopped(_Stop) then
					begin
						res.Ended:=peStop;
						Break;
					end;
				if ((_IdleMs>0) and (GetTickCount64-last>=UInt64(_IdleMs)))
					or ((_HalfMs>0) and (d[0].Eof or d[1].Eof) and (GetTickCount64-last>=UInt64(_HalfMs))) then
					begin
						res.Ended:=peIdle;
						Break;
					end;

				// то, что уже лежит расшифрованным (TLS), select не покажет: забрать без ожидания
				moved:=False;
				wait:=Z_TCP_TICK_MS;
				for i:=0 to 1 do
					if not d[i].Eof and (d[i].Dst.OutPending=0) and d[i].Src.Pending and Ready(i) then
						if not Take(i) then Break;
				if res.Ended=peError then Break;

				// источник кончился, получателю всё отдано — закрыть получателю запись (полузакрытие, как у gost)
				for i:=0 to 1 do
					if d[i].Eof and not d[i].Shut and (d[i].Dst.OutPending=0) then
						begin
							d[i].Dst.CloseWrite;
							d[i].Shut:=True;
						end;
				if d[0].Shut and d[1].Shut then
					begin
						res.Ended:=peEof;
						Break;
					end;

				FD_ZERO(r);
				FD_ZERO(w);
				any:=False;
				wait:=Z_TCP_TICK_MS;
				for i:=0 to 1 do
					// читаем сторону, только когда очередь её получателя пуста: так медленный получатель придерживает
					// отправителя окном TCP, а память не растёт. Сторону в долгу у предела скорости не читаем вовсе
					if d[i].Dst.OutPending>0 then
						begin
							_FD_SET(d[i].Dst.Socket, w);
							any:=True;
						end
					else if not d[i].Eof and Ready(i) then
						begin
							_FD_SET(d[i].Src.Socket, r);
							any:=True;
						end;
				if not any then
					begin
						// обе стороны ждут предела скорости: select без сокетов в Windows — ошибка, а не сон
						if not moved then Sleep(wait);
						Continue;
					end;
				if moved then ms:=0 else ms:=wait;
				tv.tv_sec:=ms div 1000;
				tv.tv_usec:=(ms mod 1000)*1000;
				n:=select(0, @r, @w, nil, @tv);
				if n<0 then
					begin
						res.Ended:=peError;
						res.Error:=WSAGetLastError;
						Break;
					end;
				if n=0 then Continue;
				for i:=0 to 1 do
					begin
						if (d[i].Dst.OutPending>0) and FD_ISSET(d[i].Dst.Socket, w) then
							begin
								if not d[i].Dst.Flush(err) then
									begin
										res.Ended:=peError;
										res.Error:=err;
										res.Side:=2-i;
										Break;
									end;
								last:=GetTickCount64;
							end
						else if not d[i].Eof and (d[i].Dst.OutPending=0) and FD_ISSET(d[i].Src.Socket, r) then
							begin
								if not Take(i) then Break;
							end;
					end;
				if res.Ended=peError then Break;
			end;
	finally
		res.Up:=d[0].Bytes;
		res.Down:=d[1].Bytes;
		FreeMem(buf);
	end;
	Result:=res;
end;
//----------------------------------------------------------------------------------------------------------------------
// KEEPALIVE
//----------------------------------------------------------------------------------------------------------------------
type
	TTcpKeepAliveVals = record
		OnOff: u_long;
		Time: u_long;               // мс простоя до первой пробы
		Interval: u_long;           // мс между пробами
	end;
const
	SIO_KEEPALIVE_VALS = $98000004; // IOC_IN or IOC_VENDOR or 4
	TCP_KEEPCNT = 16;
//----------------------------------------------------------------------------------------------------------------------
function zTcpKeepAlive(_S: TSocket; _IdleSec: Integer; _IntervalSec: Integer; _Count: Integer): Boolean;
var
	ka: TTcpKeepAliveVals;
	ret: DWORD;
	n: Integer;
begin
	ka.OnOff:=1;
	ka.Time:=u_long(_IdleSec)*1000;
	ka.Interval:=u_long(_IntervalSec)*1000;
	ret:=0;
	Result:=WSAIoctl(_S, SIO_KEEPALIVE_VALS, @ka, SizeOf(ka), nil, 0, ret, nil, nil)=0;
	// число проб — только Windows 10 1703+; старше откажет, и останется 10 — тоже годится
	n:=_Count;
	if Result and (n>0) then setsockopt(_S, IPPROTO_TCP, TCP_KEEPCNT, @n, SizeOf(n));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure zTcpNoDelay(_S: TSocket);
var
	one: Integer;
begin
	one:=1;
	setsockopt(_S, IPPROTO_TCP, TCP_NODELAY, @one, SizeOf(one));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure zTcpResetOnClose(_S: TSocket);
var
	l: TLinger;
begin
	l.l_onoff:=1;
	l.l_linger:=0;
	setsockopt(_S, SOL_SOCKET, SO_LINGER, @l, SizeOf(l));
end;
//----------------------------------------------------------------------------------------------------------------------
// ПРЕДЕЛ СКОРОСТИ
//----------------------------------------------------------------------------------------------------------------------
constructor TzRate.Create(_BytesPerSec: Int64);
begin
	inherited Create;
	FLock:=TObject.Create;
	FRate:=_BytesPerSec;
	FTokens:=FRate;
	FLast:=GetTickCount64;
end;
//----------------------------------------------------------------------------------------------------------------------
destructor TzRate.Destroy;
begin
	FLock.Free;
	inherited;
end;
//----------------------------------------------------------------------------------------------------------------------
// под замком
procedure TzRate.Refill;
var
	now: UInt64;
begin
	now:=GetTickCount64;
	if now>FLast then
		begin
			FTokens:=FTokens+Double(now-FLast)*FRate/1000;
			// запас — на секунду: молчавший час пользователь не должен потом час качать без предела
			if FTokens>FRate then FTokens:=FRate;
		end;
	FLast:=now;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzRate.SetRate(_BytesPerSec: Int64);
begin
	TMonitor.Enter(FLock);
	try
		if _BytesPerSec=FRate then Exit;
		Refill;
		FRate:=_BytesPerSec;
		if FTokens>FRate then FTokens:=FRate;
	finally
		TMonitor.Exit(FLock);
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzRate.Budget: Int64;
begin
	if FRate<=0 then Exit(MaxInt);
	TMonitor.Enter(FLock);
	try
		Refill;
		Result:=Trunc(FTokens);
	finally
		TMonitor.Exit(FLock);
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzRate.WaitMs: Integer;
var
	t: Double;
begin
	if FRate<=0 then Exit(0);
	TMonitor.Enter(FLock);
	try
		Refill;
		t:=FTokens;
		if t>0 then Exit(0);
		// долг вернётся через (долг / скорость) секунд; хотя бы 1 мс, но не дольше тика — предел могли снять
		Result:=Trunc(-t*1000/FRate)+1;
		if Result>Z_TCP_TICK_MS then Result:=Z_TCP_TICK_MS;
	finally
		TMonitor.Exit(FLock);
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzRate.Spend(_N: Int64);
begin
	if FRate<=0 then Exit;
	TMonitor.Enter(FLock);
	try
		Refill;
		FTokens:=FTokens-_N;
	finally
		TMonitor.Exit(FLock);
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzRate.TryTake(_N: Int64): Boolean;
begin
	if FRate<=0 then Exit(True);
	TMonitor.Enter(FLock);
	try
		Refill;
		// в долг, как перекачка: пакет больше секундного запаса (предел 1 КБ/с, пакет 1,4 КБ) иначе не прошёл бы никогда
		Result:=FTokens>0;
		if Result then FTokens:=FTokens-_N;
	finally
		TMonitor.Exit(FLock);
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
