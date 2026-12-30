//----------------------------------------------------------------------------------------------------------------------
// sldn.net — настоящие провода: сокеты Windows и потоки
//----------------------------------------------------------------------------------------------------------------------
// Узел (soldo.node) думает в одном потоке и ничего не ждёт, а сокеты только и делают, что ждут. Здесь одно превращается в другое.
//
//	поток узла			разбирает очередь событий: пришли байты, пришёл гость, прошла секунда. Всё, что трогает цепочку и соседей, — только в нём
//	слушающий			принимает гостей
//	у каждого соседа два	один читает из сокета и ставит прочитанное в очередь узла, другой пишет в сокет то, что узел велел сказать
//	звонящий			живёт, пока протягивает провод
//
// Событие — обычная процедура без параметров: поставить её в очередь (Post) — всё равно что TThread.Queue, только вместо главного потока — поток узла. Никаких замков на
// цепочку поэтому не нужно; замок один, на саму очередь.
//
// НАПОР. Сосед шлёт быстрее, чем мы судим: читающий поток останавливается, пока узел не разберёт прочитанное, и дальше соседа придержит сам TCP. Сосед не
// читает, что мы ему шлём: очередь растёт до 128 МБ, и провод рвётся.
//
// ТОЛЬКО ЭТА МАШИНА. Пока узел учится говорить, в настоящей сети он соединяется лишь с 127.0.0.1 и ::1, и слушает только там же. Это не настройка, а число в программе
// (IS_WORLD_OPEN): в живую сеть нельзя выйти опечаткой в ini. Пробной сети это не касается: у неё другое имя, и с настоящей она не заговорит.
//----------------------------------------------------------------------------------------------------------------------
unit sldn.net;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	Winapi.Windows,
	Winapi.Winsock2,
	System.SysUtils,
	System.SyncObjs,
	System.Generics.Collections,
	soldo.hash,
	soldo.address,
	soldo.chain,
	soldo.peers,
	soldo.neighbour,
	soldo.block,
	soldo.node,
	sldn.miner,
	sldn.names,
	z.net.tcp;
//----------------------------------------------------------------------------------------------------------------------
type
	TzNet = class;
//----------------------------------------------------------------------------------------------------------------------
	TzNetWire = class(TzWire)
	private const
		UNSENT_LIMIT = 128*1024*1024;
		UNREAD_LIMIT = 8*1024*1024;
		READ_SIZE = 64*1024;
		SEND_MS = 120*1000;                // сосед столько не читает — считаем, что его нет
		LAST_WORDS_MS = 5000;              // а простившись, ждать незачем
	private
		FNet: TzNet;
		FSocket: TSocket;
		FNeighbour: TzNeighbour;
		FLock: TCriticalSection;           // на очередь отправки
		FOut: TQueue<TBytes>;
		FUnsent: Int64;
		FOutSignal: TEvent;
		FWriterDone: TEvent;
		FUnread: Integer;                  // прочитано из сокета, но узел ещё не разобрал
		FIsHung: Boolean;
		FStop: Boolean;                    // потоки соседа смотрят на него и выходят сами
		procedure ReadLoop;
		procedure WriteLoop;
		function NextOut(out _Data: TBytes): Boolean;
	public
		constructor Create(_Net: TzNet; _Socket: TSocket);
		destructor Destroy; override;
		procedure Send(const _Data: TBytes); override;
		procedure Hang; override;
	end;
//----------------------------------------------------------------------------------------------------------------------
	TzNet = class(TzPhone)
	private const
		IS_WORLD_OPEN = False;             // в живую сеть — когда программа будет к ней готова
		CALL_MS = 5000;
		TICK_MS = 1000;
		TEMPLATE_MS = 5000;                // раз в столько майнер получает свежую заготовку
		STACK_KB = 256;
		NODE_STACK_KB = 4096;              // суд над блоком
	private
		FNode: TzNode;
		FListeners: TArray<TSocket>;
		FLock: TCriticalSection;           // на очередь событий
		FEvents: TQueue<TProc>;
		FSignal: TEvent;
		FThreads: TzThreadCounter;
		FWires: TList<TzNetWire>;          // трогает только поток узла
		FStop: Boolean;
		FFolder: string;
		FMiner: TzMiner;                   // трогает только поток узла
		FMinedOn: TzHash;                  // за каким блоком идёт заготовка
		FMinedAt: UInt64;                  // и когда её дали
		FOnLog: TProc<string>;
		FOnTrouble: TProc;
		FNames: IzNames;
		FIsWarned: Boolean;
		FGiven: TzNodeSetup;               // адреса, названные в настройках прямо
		FFound: array[0..2] of TArray<TzPeerAddress>;        // и найденные за именами
		procedure TakeNames(_Group: Integer; const _Addresses: TArray<TzPeerAddress>);
	private
		FIsTold: Boolean;                  // о беде с диском уже сказано
		procedure Post(const _What: TProc);
		function NextEvent(out _What: TProc): Boolean;
		procedure NodeLoop;
		procedure Listen(_Listener: TSocket);
		procedure Welcome(_Socket: TSocket; const _Address: TzPeerAddress);
		procedure Lay(_Socket: TSocket; const _Address: TzPeerAddress; _IsGuest: Boolean; _Aim: TzAim);
		procedure FeedMiner;
		procedure TakeFound(_Block: TzBlock);
	public
		// _Listen — где принимать гостей; пусто — нигде. _Folder — где лежат записная книжка и очередь платежей. _Names — узлы, названные именами, три списка: друзья, «только эти», посевные
		constructor Create(_Chain: TzChain; const _Setup: TzNodeSetup; const _Listen: TArray<TzPeerAddress>; const _Folder: string; const _OnLog: TProc<string>;
			const _Names: TArray<TArray<string>> = nil);
		// Прощается со всеми и ждёт свои потоки
		destructor Destroy; override;
		procedure Call(const _Address: TzPeerAddress; _Aim: TzAim); override;
		// Можно ли с этим адресом иметь дело: и звонить туда, и принимать там гостей или кошельки. Нельзя — исключение
		class procedure CheckAllowed(const _Address: TzPeerAddress); static;
		class function IsAllowed(const _Address: TzPeerAddress): Boolean; static;
		// Можно ли говорить не только с этой машиной
		class function IsWorldOpen: Boolean; static;
		// Выполнить в потоке узла и дождаться. Так к цепочке обращаются все остальные, например консоль
		procedure InNode(const _What: TProc);
		// Добывать на этот адрес; только внутри InNode. Прежняя добыча, если была, кончается
		procedure StartMining(const _Address: TzAddress; _Threads: Integer);
		procedure StopMining;
		// Хранилище больше не пишет (EzDisk), и узлу пора закрыться. Зовётся один раз из потока узла, поэтому закрывать должен кто-то другой
		property OnTrouble: TProc read FOnTrouble write FOnTrouble;
		property Miner: TzMiner read FMiner;
		property Node: TzNode read FNode;  // только внутри InNode
	end;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
uses
	System.IOUtils,
	soldo.params,
	soldo.template,
	z.net.endpoint;
//----------------------------------------------------------------------------------------------------------------------
resourcestring
	S_CLOSED_WORLD = 'This node is not for the live network yet: only 127.0.0.1 and [::1], not %s';
	S_NO_LISTEN = 'Cannot listen on %s. If the port is taken, write another one into the settings: [net] listen=';
//----------------------------------------------------------------------------------------------------------------------
const
	BOOK_NAME = 'peers.txt';
	POOL_NAME = 'pool.data';
	FOREVER = 0;
//----------------------------------------------------------------------------------------------------------------------
// TzNetWire
//----------------------------------------------------------------------------------------------------------------------
constructor TzNetWire.Create(_Net: TzNet; _Socket: TSocket);
begin
	inherited Create;
	FNet:=_Net;
	FSocket:=_Socket;
	FLock:=TCriticalSection.Create;
	FOut:=TQueue<TBytes>.Create;
	FOutSignal:=TEvent.Create(nil, False, False, '');
	FWriterDone:=TEvent.Create(nil, True, False, '');
end;
//----------------------------------------------------------------------------------------------------------------------
destructor TzNetWire.Destroy;
begin
	FWriterDone.Free;
	FOutSignal.Free;
	FOut.Free;
	FLock.Free;
	inherited;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNetWire.Send(const _Data: TBytes);
begin
	FLock.Enter;
	try
		if FIsHung or FStop then Exit;
		FOut.Enqueue(_Data);
		Inc(FUnsent, Length(_Data));
		if FUnsent>UNSENT_LIMIT then FStop:=True;
	finally
		FLock.Leave;
	end;
	FOutSignal.SetEvent;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNetWire.Hang;
begin
	FLock.Enter;
	FIsHung:=True;
	FLock.Leave;
	FOutSignal.SetEvent;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzNetWire.NextOut(out _Data: TBytes): Boolean;
begin
	FLock.Enter;
	try
		Result:=FOut.Count>0;
		if not Result then Exit;
		_Data:=FOut.Dequeue;
		Dec(FUnsent, Length(_Data));
	finally
		FLock.Leave;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNetWire.WriteLoop;
var
	data: TBytes;
	error: Integer;
	limit: UInt64;
	isLast: Boolean;
begin
	try
		repeat
			isLast:=FIsHung;               // до очереди: сказанное перед прощанием ещё уйдёт
			while not FStop and NextOut(data) do
				begin
					limit:=SEND_MS;
					if FIsHung then limit:=LAST_WORDS_MS;
					if not zTcpSendAll(FSocket, data[0], Length(data), GetTickCount64+limit, @FStop, error) then FStop:=True;
				end;
			if isLast then FStop:=True;
			if not FStop then FOutSignal.WaitFor(Z_TCP_TICK_MS);
		until FStop;
	finally
		FStop:=True;
		FWriterDone.SetEvent;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// Читающий поток — хозяин провода: он последним видит сокет и сам убирает за обоими
procedure TzNetWire.ReadLoop;
var
	buffer: TBytes;
	size, error: Integer;
	wire: TzNetWire;
	//------------------------------------------------------------------------------------------------------------------
	procedure Pass(const _Data: TBytes);
	begin
		AtomicIncrement(FUnread, Length(_Data));
		FNet.Post(
			procedure
			begin
				AtomicDecrement(wire.FUnread, Length(_Data));
				wire.FNet.FNode.Received(wire.FNeighbour, _Data);
			end);
	end;
	//------------------------------------------------------------------------------------------------------------------
begin
	wire:=Self;
	SetLength(buffer, READ_SIZE);
	while not FStop do
		begin
			size:=zTcpRecv(FSocket, buffer[0], READ_SIZE, FOREVER, @FStop, error);
			if size<=0 then Break;
			Pass(Copy(buffer, 0, size));
			while not FStop and (FUnread>UNREAD_LIMIT) do Sleep(10);
		end;
	FStop:=True;
	FOutSignal.SetEvent;
	FWriterDone.WaitFor(INFINITE);
	closesocket(FSocket);
	FNet.Post(
		procedure
		begin
			wire.FNet.FNode.Closed(wire.FNeighbour);
			wire.FNet.FWires.Remove(wire);
			wire.Free;
		end);
end;
//----------------------------------------------------------------------------------------------------------------------
// TzNet
//----------------------------------------------------------------------------------------------------------------------
constructor TzNet.Create(_Chain: TzChain; const _Setup: TzNodeSetup; const _Listen: TArray<TzPeerAddress>; const _Folder: string; const _OnLog: TProc<string>;
	const _Names: TArray<TArray<string>>);
var
	address: TzPeerAddress;
	sockets: TArray<TSocket>;
	error: string;
	i: Integer;
begin
	inherited Create;
	zNetStartup;
	FOnLog:=_OnLog;
	FFolder:=_Folder;
	FLock:=TCriticalSection.Create;
	FEvents:=TQueue<TProc>.Create;
	FSignal:=TEvent.Create(nil, False, False, '');
	FWires:=TList<TzNetWire>.Create;
	for address in _Listen do
		begin
			CheckAllowed(address);
			if not zTcpListen(address.ToEndpoint, sockets, error)
			then
				begin
					// слушаем всюду, а IPv6 на этой машине выключен: хватит и IPv4
					if address.IsV4 or not address.IsNone or (FListeners=nil) then raise Exception.CreateFmt(S_NO_LISTEN, [error]);
					if Assigned(FOnLog) then FOnLog(Format(S_NO_LISTEN, [error]));
					Continue;
				end;
			FListeners:=FListeners+sockets;
		end;
	FNode:=TzNode.Create(_Chain, _Setup, Self,
		function: UInt64
		begin
			Result:=GetTickCount64;
		end, _OnLog);
	FNode.Book.Load(TPath.Combine(FFolder, BOOK_NAME));
	FNode.Pool.Load(TPath.Combine(FFolder, POOL_NAME));
	zSpawn(NodeLoop, @FThreads, NODE_STACK_KB);
	FGiven:=_Setup;
	if _Names<>nil then FNames:=AskNames(_Names, TakeNames);
	for i:=0 to High(FListeners) do Listen(FListeners[i]);
end;
//----------------------------------------------------------------------------------------------------------------------
destructor TzNet.Destroy;
var
	i: Integer;
begin
	if FNames<>nil then FNames.Close;
	FStop:=True;
	if FSignal<>nil then FSignal.SetEvent;
	// Каждый поток замечает флаг сам, не позже чем через полсекунды; звонящий — через срок звонка
	while FThreads.Live>0 do Sleep(20);
	for i:=0 to High(FListeners) do closesocket(FListeners[i]);
	if FNode<>nil
	then
		begin
			// Место на диске могло кончиться, но и без этих двух файлов узел проживёт
			try
				FNode.Book.Save(TPath.Combine(FFolder, BOOK_NAME));
				FNode.Pool.Save(TPath.Combine(FFolder, POOL_NAME));
			except
				on e: Exception do
					if Assigned(FOnLog) then FOnLog('ERROR '+e.ClassName+': '+e.Message);
			end;
		end;
	FNode.Free;
	FWires.Free;
	FSignal.Free;
	FEvents.Free;
	FLock.Free;
	zNetCleanup;
	inherited;
end;
//----------------------------------------------------------------------------------------------------------------------
class function TzNet.IsWorldOpen: Boolean;
begin
	Result:=IS_WORLD_OPEN or IsTestNetwork;
end;
//----------------------------------------------------------------------------------------------------------------------
class function TzNet.IsAllowed(const _Address: TzPeerAddress): Boolean;
begin
	Result:=IsWorldOpen or _Address.IsLoopback;
end;
//----------------------------------------------------------------------------------------------------------------------
class procedure TzNet.CheckAllowed(const _Address: TzPeerAddress);
begin
	if not IsAllowed(_Address) then raise Exception.CreateFmt(S_CLOSED_WORLD, [_Address.ToString]);
end;
//----------------------------------------------------------------------------------------------------------------------
// Поток справочника принёс адреса одного из списков. Дальше — в потоке узла
procedure TzNet.TakeNames(_Group: Integer; const _Addresses: TArray<TzPeerAddress>);
var
	addresses: TArray<TzPeerAddress>;
begin
	addresses:=_Addresses;
	Post(
		procedure
		var
			address: TzPeerAddress;
			good: TArray<TzPeerAddress>;
		begin
			good:=nil;
			for address in addresses do
				if IsAllowed(address) then good:=good+[address]
				else if not FIsWarned and Assigned(FOnLog)
				then
					begin
						FIsWarned:=True;           // имена спрашивают снова и снова, а сказать довольно раз
						FOnLog(Format(S_CLOSED_WORLD, [address.ToString]));
					end;
			FFound[_Group]:=good;
			FNode.Learn(FGiven.Friends+FFound[0], FGiven.Only+FFound[1], FGiven.Seeds+FFound[2]);
		end);
end;
//----------------------------------------------------------------------------------------------------------------------
// ОЧЕРЕДЬ СОБЫТИЙ
//----------------------------------------------------------------------------------------------------------------------
procedure TzNet.Post(const _What: TProc);
begin
	FLock.Enter;
	FEvents.Enqueue(_What);
	FLock.Leave;
	FSignal.SetEvent;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzNet.NextEvent(out _What: TProc): Boolean;
begin
	FLock.Enter;
	try
		Result:=FEvents.Count>0;
		if Result then _What:=FEvents.Dequeue();
	finally
		FLock.Leave;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNet.NodeLoop;
var
	what: TProc;
	ticked: UInt64;
	wire: TzNetWire;
	isSaying, isSick: Boolean;
begin
	ticked:=GetTickCount64;
	isSaying:=False;
	repeat
		try
			while NextEvent(what) do what();
			what:=nil;
			isSick:=FNode.Chain.Store.IsSpoiled;
			if isSick and not FIsTold and Assigned(FOnTrouble)
			then
				begin
					FIsTold:=True;
					FOnTrouble();
				end;
			if GetTickCount64-ticked>=TICK_MS
			then
				begin
					ticked:=GetTickCount64;
					if not FStop and not isSick then FNode.Tick;
				end;
			if (FMiner<>nil) and not isSick then FeedMiner;
			if FStop and not isSaying
			then
				begin
					isSaying:=True;
					StopMining;
					for wire in FWires do wire.Hang;
				end;
			// Есть блоки, ждущие суда, — берём один и снова к событиям; нет — спим до следующего
			if FStop or isSick or not FNode.Work then FSignal.WaitFor(100);
		except
			// Ошибка не чужих данных (их ловит узел), а наша. Узел жив, но молчать о ней нельзя
			on e: Exception do
				if Assigned(FOnLog) then FOnLog('ERROR '+e.ClassName+': '+e.Message);
		end;
	until FStop and (FWires.Count=0) and (FThreads.Live=1);
	while NextEvent(what) do what();
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNet.InNode(const _What: TProc);
var
	done: TEvent;
	error: TObject;
begin
	error:=nil;
	done:=TEvent.Create(nil, True, False, '');
	try
		Post(
			procedure
			begin
				try
					_What();
				except
					error:=AcquireExceptionObject as TObject;
				end;
				done.SetEvent;
			end);
		done.WaitFor(INFINITE);
	finally
		done.Free;
	end;
	if error<>nil then raise Exception(error);
end;
//----------------------------------------------------------------------------------------------------------------------
// ДОБЫЧА
//----------------------------------------------------------------------------------------------------------------------
procedure TzNet.StartMining(const _Address: TzAddress; _Threads: Integer);
begin
	StopMining;
	FMinedOn:=TzHash.Zero;
	FMiner:=TzMiner.Create(_Address, _Threads, TakeFound);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNet.StopMining;
begin
	FreeAndNil(FMiner);
end;
//----------------------------------------------------------------------------------------------------------------------
// Поток майнера только кладёт находку в очередь: цепочку он не трогает
procedure TzNet.TakeFound(_Block: TzBlock);
begin
	Post(
		procedure
		begin
			FNode.TakeOwn(_Block);
			FMinedOn:=TzHash.Zero;         // принят он или нет, заготовка нужна новая
		end);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNet.FeedMiner;
var
	template: TzTemplate;
begin
	// Отстали или одни: найденное сейчас никто не примет
	if FNode.IsAlone or (FNode.Sync.Leader<>nil)
	then
		begin
			FMiner.Pause;
			FMinedOn:=TzHash.Zero;
			Exit;
		end;
	if (FMinedOn=FNode.Chain.Tail.Hash) and (GetTickCount64-FMinedAt<TEMPLATE_MS) then Exit;
	FMinedOn:=FNode.Chain.Tail.Hash;
	FMinedAt:=GetTickCount64;
	template:=TzTemplate.Make(FNode.Chain, FNode.Pool, FMiner.Address);
	FMiner.Give(template.Block, template.Difficulty);
end;
//----------------------------------------------------------------------------------------------------------------------
// СОЕДИНЕНИЯ
//----------------------------------------------------------------------------------------------------------------------
// В потоке узла: сокет есть, пусть решит, говорить ли
procedure TzNet.Lay(_Socket: TSocket; const _Address: TzPeerAddress; _IsGuest: Boolean; _Aim: TzAim);
var
	wire: TzNetWire;
begin
	wire:=TzNetWire.Create(Self, _Socket);
	if not FStop then wire.FNeighbour:=FNode.Opened(wire, _Address, _IsGuest, _Aim);
	if wire.FNeighbour=nil
	then
		begin
			closesocket(_Socket);
			wire.Free;
			Exit;
		end;
	zTcpNoDelay(_Socket);
	FWires.Add(wire);
	zSpawn(wire.WriteLoop, @FThreads, STACK_KB);
	zSpawn(wire.ReadLoop, @FThreads, STACK_KB);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNet.Welcome(_Socket: TSocket; const _Address: TzPeerAddress);
var
	address: TzPeerAddress;
begin
	address:=_Address;
	Post(
		procedure
		begin
			Lay(_Socket, address, True, aimTalk);
		end);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNet.Listen(_Listener: TSocket);
begin
	zSpawn(
		procedure
		var
			socket: TSocket;
			peer: TzEndpoint;
			error: Integer;
		begin
			while not FStop do
				begin
					socket:=zTcpAccept(_Listener, @FStop, peer, error);
					if socket=INVALID_SOCKET
					then
						begin
							// например, кончились сокеты: без паузы поток крутился бы впустую
							if not FStop then Sleep(200);
							Continue;
						end;
					Welcome(socket, TzPeerAddress.FromEndpoint(peer));
				end;
		end, @FThreads, STACK_KB);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNet.Call(const _Address: TzPeerAddress; _Aim: TzAim);
var
	address: TzPeerAddress;
	aim: TzAim;
begin
	address:=_Address;
	aim:=_Aim;
	if not IsAllowed(address)
	then
		begin
			Post(
				procedure
				begin
					FNode.Failed(address, aim);
				end);
			Exit;
		end;
	zSpawn(
		procedure
		var
			socket: TSocket;
			error: Integer;
		begin
			socket:=zTcpConnect(address.ToEndpoint, CALL_MS, @FStop, error);
			Post(
				procedure
				begin
					if socket=INVALID_SOCKET then FNode.Failed(address, aim) else Lay(socket, address, False, aim);
				end);
		end, @FThreads, STACK_KB);
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
