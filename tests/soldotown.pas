//----------------------------------------------------------------------------------------------------------------------
// soldotown — игрушечный город: много узлов в одной программе, без сети и без настоящего времени
//----------------------------------------------------------------------------------------------------------------------
// Дом — узел со своей цепочкой. Вместо сокетов — провода в памяти, вместо часов — счётчик, который прыгает сразу к следующему событию: пять минут молчания проходят
// мгновенно. Всё повторяется от запуска к запуску, поэтому найденную поломку можно найти ещё раз.
//
// У каждого дома своя высота перехода (Fork): так в городе живут рядом новые программы и старая, которая о переходе не слышала. В программе это одна переменная на всех, поэтому, пока
// думает дом, в ней стоит его высота (Act).
//
// Байты приходят не так, как отправлены, а разрезанные где попало: в настоящей сети так и будет.
//----------------------------------------------------------------------------------------------------------------------
unit soldotown;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils,
	System.Generics.Collections,
	soldo.chain,
	soldo.store,
	soldo.peers,
	soldo.neighbour,
	soldo.node;
//----------------------------------------------------------------------------------------------------------------------
type
	TzTown = class;
	TzHouse = class;
//----------------------------------------------------------------------------------------------------------------------
	TzTownWire = class(TzWire)
	private
		FTown: TzTown;
		FHouse: TzHouse;                   // nil — чужак, которого играет проверка
		FOther: TzTownWire;
		FNeighbour: TzNeighbour;
		FAddress: TzPeerAddress;           // того конца
		FIsCut: Boolean;
	public
		Heard: TBytes;                     // что услышал чужак
		procedure Send(const _Data: TBytes); override;
		procedure Hang; override;
		property IsCut: Boolean read FIsCut;
	end;
//----------------------------------------------------------------------------------------------------------------------
	TzTownPhone = class(TzPhone)
	private
		FHouse: TzHouse;
	public
		procedure Call(const _Address: TzPeerAddress; _Aim: TzAim); override;
	end;
//----------------------------------------------------------------------------------------------------------------------
	TzHouse = class
	private
		FTown: TzTown;
		FPhone: TzTownPhone;
	public
		Address: TzPeerAddress;
		Alias: TzPeerAddress;              // второй адрес того же дома
		Calls: Integer;                    // сколько раз звонил сам
		Node: TzNode;
		Chain: TzChain;
		Side: Integer;                     // провода есть только между домами одной стороны
		IsDeaf: Boolean;                   // за NAT: сам звонит, а до него не дозвониться
		IsBurnt: Boolean;
		Fork: UInt32;                      // с какой высоты для него действуют новые правила
		Log: string;
		destructor Destroy; override;
		function Friends: Integer;
	end;
//----------------------------------------------------------------------------------------------------------------------
	TzTown = class
	private const
		DELAY = 40;                        // мс в пути
		CALL_LIMIT = 5000;
	private type
		TEvent = record
			Time: UInt64;
			What: TProc;
		end;
	private
		FFolder: string;
		FSeed: UInt64;
		FTime, FTicked: UInt64;
		FEvents: TList<TEvent>;            // по времени
		FWires: TObjectList<TzTownWire>;
		FHouses: TObjectList<TzHouse>;
		function Rnd(_Limit: UInt64): UInt64;
		procedure After(_Delay: UInt64; const _What: TProc);
		class procedure Act(_House: TzHouse; const _What: TProc); static;
		function At(const _Address: TzPeerAddress): TzHouse;
		function Lay(_House: TzHouse; const _Address: TzPeerAddress; _IsGuest: Boolean): TzTownWire;
		procedure Deliver(_To: TzTownWire; const _Data: TBytes);
		procedure Connect(_From: TzHouse; const _Address: TzPeerAddress; _Aim: TzAim);
		procedure Cut(_Wire: TzTownWire);
		procedure Step(_Until: UInt64);
	public
		Place: TzPeerAddress;              // где строить следующий дом; пусто — на новом месте
		constructor Create(const _Folder: string; _Seed: UInt64);
		destructor Destroy; override;
		// Новый узел с пустой цепочкой. _Friends — кого он знает с самого начала. Высота перехода — та, что сейчас в ForkHeight
		function Build(const _Friends: TArray<TzHouse>; const _Setup: TzNodeSetup): TzHouse;
		// Дом сгорел: провода оборваны, адрес молчит
		procedure Burn(_House: TzHouse);
		// Чужак соединяется с домом; говорит за него проверка. nil — не пустили
		function Stranger(_House: TzHouse; const _From: TzPeerAddress): TzTownWire;
		// Прожить столько секунд, или пока не сбудется
		procedure Live(_Seconds: Integer);
		function Wait(_Seconds: Integer; const _What: TFunc<Boolean>): Boolean;
		// Разрезать город: у каждого дома своя сторона, провода между сторонами рвутся
		procedure Split(const _Sides: array of Integer);
		property Houses: TObjectList<TzHouse> read FHouses;
		property Time: UInt64 read FTime;
	end;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
uses
	System.IOUtils,
	soldo.params;
//----------------------------------------------------------------------------------------------------------------------
// TzTownWire
//----------------------------------------------------------------------------------------------------------------------
procedure TzTownWire.Send(const _Data: TBytes);
var
	at: Integer;
	piece: TBytes;
begin
	if FIsCut then Exit;
	at:=0;
	while at<Length(_Data) do
		begin
			piece:=Copy(_Data, at, 1+Integer(FTown.Rnd(1+FTown.Rnd(200000))));
			Inc(at, Length(piece));
			FTown.Deliver(FOther, piece);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
// Сказанное до прощания ещё дойдёт
procedure TzTownWire.Hang;
var
	wire: TzTownWire;
begin
	wire:=Self;
	FTown.After(TzTown.DELAY,
		procedure
		begin
			wire.FTown.Cut(wire);
		end);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzTownPhone.Call(const _Address: TzPeerAddress; _Aim: TzAim);
begin
	if _Aim=aimTalk then Inc(FHouse.Calls);
	FHouse.FTown.Connect(FHouse, _Address, _Aim);
end;
//----------------------------------------------------------------------------------------------------------------------
destructor TzHouse.Destroy;
begin
	FPhone.Free;
	inherited;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzHouse.Friends: Integer;
begin
	Result:=Node.FriendCount;
end;
//----------------------------------------------------------------------------------------------------------------------
// TzTown
//----------------------------------------------------------------------------------------------------------------------
constructor TzTown.Create(const _Folder: string; _Seed: UInt64);
begin
	inherited Create;
	FFolder:=_Folder;
	FSeed:=_Seed;
	RandSeed:=Integer(_Seed);              // узел тоже бросает кости
	FTime:=1000000;
	FTicked:=FTime;
	FEvents:=TList<TEvent>.Create;
	FWires:=TObjectList<TzTownWire>.Create(True);
	FHouses:=TObjectList<TzHouse>.Create(True);
	if TDirectory.Exists(FFolder) then TDirectory.Delete(FFolder, True);
end;
//----------------------------------------------------------------------------------------------------------------------
destructor TzTown.Destroy;
var
	house: TzHouse;
begin
	FEvents.Clear;
	for house in FHouses do
		if not house.IsBurnt then Burn(house);
	FHouses.Free;
	FWires.Free;
	FEvents.Free;
	if TDirectory.Exists(FFolder) then TDirectory.Delete(FFolder, True);
	inherited;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzTown.Rnd(_Limit: UInt64): UInt64;
begin
	FSeed:=FSeed*UInt64(6364136223846793005)+UInt64(1442695040888963407);
	Result:=(FSeed shr 20) mod _Limit;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzTown.After(_Delay: UInt64; const _What: TProc);
var
	event: TEvent;
	i: Integer;
begin
	event.Time:=FTime+_Delay;
	event.What:=_What;
	i:=FEvents.Count;
	while (i>0) and (FEvents[i-1].Time>event.Time) do Dec(i);
	FEvents.Insert(i, event);
end;
//----------------------------------------------------------------------------------------------------------------------
class procedure TzTown.Act(_House: TzHouse; const _What: TProc);
var
	was: UInt32;
begin
	was:=ForkHeight;
	ForkHeight:=_House.Fork;
	try
		_What();
	finally
		ForkHeight:=was;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzTown.Deliver(_To: TzTownWire; const _Data: TBytes);
begin
	After(DELAY,
		procedure
		begin
			if _To.FIsCut then Exit;
			// гостя не пустили, а он, ещё не зная этого, уже говорит
			if (_To.FHouse<>nil) and (_To.FNeighbour=nil) then Exit;
			if _To.FHouse=nil then _To.Heard:=_To.Heard+_Data
			else
				Act(_To.FHouse,
					procedure
					begin
						_To.FHouse.Node.Received(_To.FNeighbour, _Data);
					end);
		end);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzTown.At(const _Address: TzPeerAddress): TzHouse;
begin
	for Result in FHouses do
		if not Result.IsBurnt and ((Result.Address=_Address) or (Result.Alias=_Address)) then Exit;
	Result:=nil;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzTown.Lay(_House: TzHouse; const _Address: TzPeerAddress; _IsGuest: Boolean): TzTownWire;
begin
	Result:=TzTownWire.Create;
	Result.FTown:=Self;
	Result.FHouse:=_House;
	Result.FAddress:=_Address;
	FWires.Add(Result);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzTown.Connect(_From: TzHouse; const _Address: TzPeerAddress; _Aim: TzAim);
begin
	After(DELAY,
		procedure
		var
			target: TzHouse;
			mine, theirs: TzTownWire;
			guest: TzPeerAddress;
		begin
			if _From.IsBurnt then Exit;
			target:=At(_Address);
			if (target=nil) or target.IsDeaf or (target.Side<>_From.Side)
			then
				begin
					After(CALL_LIMIT,
						procedure
						begin
							if not _From.IsBurnt then _From.Node.Failed(_Address, _Aim);
						end);
					Exit;
				end;
			guest:=_From.Address;
			guest.Port:=Word(20000+Rnd(40000));        // уходящее соединение берёт порт наугад
			mine:=Lay(_From, _Address, False);
			theirs:=Lay(target, guest, True);
			mine.FOther:=theirs;
			theirs.FOther:=mine;
			theirs.FNeighbour:=target.Node.Opened(theirs, guest, True, aimTalk);
			mine.FNeighbour:=_From.Node.Opened(mine, _Address, False, _Aim);
			if theirs.FNeighbour=nil then theirs.Hang;
		end);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzTown.Cut(_Wire: TzTownWire);
var
	wire: TzTownWire;
begin
	if _Wire.FIsCut then Exit;
	_Wire.FIsCut:=True;
	_Wire.FOther.FIsCut:=True;
	for wire in [_Wire, _Wire.FOther] do
		if (wire.FHouse<>nil) and (wire.FNeighbour<>nil) and not wire.FHouse.IsBurnt then wire.FHouse.Node.Closed(wire.FNeighbour);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzTown.Build(const _Friends: TArray<TzHouse>; const _Setup: TzNodeSetup): TzHouse;
var
	house, friend: TzHouse;
	setup: TzNodeSetup;
	note: TProc<string>;
begin
	house:=TzHouse.Create;
	house.FTown:=Self;
	house.FPhone:=TzTownPhone.Create;
	house.FPhone.FHouse:=house;
	house.Fork:=ForkHeight;
	house.Address:=TzPeerAddress.FromV4(80, 1, Byte(FHouses.Count div 250), Byte(1+FHouses.Count mod 250), 33711);
	if not Place.IsNone then house.Address:=Place;
	Place:=Default(TzPeerAddress);
	note:=
		procedure(_Line: string)
		begin
			house.Log:=house.Log+UIntToStr(FTime div 1000)+' '+_Line+#10;
		end;
	house.Chain:=TzChain.Create(TzStore.Create(TPath.Combine(FFolder, IntToStr(FHouses.Count)), ''), note);
	setup:=_Setup;
	setup.Port:=house.Address.Port;
	for friend in _Friends do setup.Friends:=setup.Friends+[friend.Address];
	house.Node:=TzNode.Create(house.Chain, setup, house.FPhone,
		function: UInt64
		begin
			Result:=FTime;
		end,
		note);
	FHouses.Add(house);
	Result:=house;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzTown.Burn(_House: TzHouse);
var
	i: Integer;
	store: TzStore;
begin
	_House.IsBurnt:=True;
	for i:=0 to FWires.Count-1 do
		if (FWires[i].FHouse=_House) and not FWires[i].FIsCut then Cut(FWires[i]);
	FreeAndNil(_House.Node);
	store:=_House.Chain.Store;
	FreeAndNil(_House.Chain);
	store.Free;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzTown.Stranger(_House: TzHouse; const _From: TzPeerAddress): TzTownWire;
var
	theirs: TzTownWire;
begin
	Result:=Lay(nil, _House.Address, False);
	theirs:=Lay(_House, _From, True);
	Result.FOther:=theirs;
	theirs.FOther:=Result;
	theirs.FNeighbour:=_House.Node.Opened(theirs, _From, True, aimTalk);
	if theirs.FNeighbour<>nil then Exit;
	Cut(theirs);
	Result:=nil;
end;
//----------------------------------------------------------------------------------------------------------------------
// До следующего события или до следующей секунды, смотря что раньше
procedure TzTown.Step(_Until: UInt64);
var
	house: TzHouse;
	next: UInt64;
	what: TProc;
	i: Integer;
	isBusy: Boolean;
	think: TProc;
begin
	isBusy:=False;
	think:=
		procedure
		begin
			if house.Node.Work then isBusy:=True;
		end;
	for i:=0 to FHouses.Count-1 do
		begin
			house:=FHouses[i];
			if not house.IsBurnt then Act(house, think);
		end;
	next:=FTicked+1000;
	if (FEvents.Count>0) and (FEvents[0].Time<next) then next:=FEvents[0].Time;
	// суд над блоком тоже занимает время
	if isBusy and (FTime+5<next) then next:=FTime+5;
	if next>_Until then next:=_Until;
	if next>FTime then FTime:=next;
	while (FEvents.Count>0) and (FEvents[0].Time<=FTime) do
		begin
			what:=FEvents[0].What;
			FEvents.Delete(0);
			what();
		end;
	if FTime<FTicked+1000 then Exit;
	FTicked:=FTime;
	for i:=0 to FHouses.Count-1 do
		begin
			house:=FHouses[i];
			if not house.IsBurnt then Act(house, house.Node.Tick);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzTown.Live(_Seconds: Integer);
var
	finish: UInt64;
begin
	finish:=FTime+UInt64(_Seconds*1000);
	while FTime<finish do Step(finish);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzTown.Wait(_Seconds: Integer; const _What: TFunc<Boolean>): Boolean;
var
	finish: UInt64;
begin
	finish:=FTime+UInt64(_Seconds*1000);
	Result:=_What();
	while not Result and (FTime<finish) do
		begin
			Step(finish);
			Result:=_What();
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzTown.Split(const _Sides: array of Integer);
var
	i: Integer;
	wire: TzTownWire;
begin
	for i:=0 to High(_Sides) do FHouses[i].Side:=_Sides[i];
	for i:=0 to FWires.Count-1 do
		begin
			wire:=FWires[i];
			if not wire.FIsCut and (wire.FHouse<>nil) and (wire.FOther.FHouse<>nil) and (wire.FHouse.Side<>wire.FOther.FHouse.Side) then Cut(wire);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
