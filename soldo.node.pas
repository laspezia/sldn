//----------------------------------------------------------------------------------------------------------------------
// soldo.node — узел среди других: с кем быть соседями и как себя с ними вести
//----------------------------------------------------------------------------------------------------------------------
// Узел живёт событиями: соединились, пришли байты, сосед ушёл, прошла секунда. Приходят они по одному, в одном потоке, — так же, как главный поток
// программы VCL разбирает свои сообщения. Поэтому здесь нет ни одного замка: никто другой в это время ни цепочку, ни соседей не трогает.
//
//	Opened		провод протянут: мы дозвонились или к нам пришли
//	Failed		не дозвонились
//	Received	пришли байты
//	Closed		провода больше нет
//	Tick		прошла секунда
//	Work		других дел нет: осудить один блок из очереди
//
// Сам узел сокетов не знает. Позвать нового соседа он просит телефон (TzPhone), говорит с ним через провод (TzWire). И то и другое делает sldn.net, а в проверках —
// игрушечный город из десятка узлов (tests\soldotown.pas).
//
// ЗНАКОМСТВО. Первым представляется тот, кто пришёл. Монета та же, номер не наш собственный (узел мог дозвониться и до самого себя) — в ответ уходит своя визитка и
// адреса из записной книжки. Потом перезваниваем гостю по порту из визитки: ответил — он виден снаружи, и о нём можно рассказывать.
//
// СКОЛЬКО СОСЕДЕЙ. Сами держим шестнадцать; больше — лишняя рассылка, меньше — легче оказаться среди врунов. Звоним чаще тем, с кем уже говорили и недавно.
// Молчащему адресу звоним всё реже. Гостей — до 128, с одного адреса до восьми, чтобы один человек не занял все места.
//
// ПЛАТЕЖИ. Новый платёж, если он годен (soldo.pool), уходит всем соседям, кроме приславшего, — так же, как новый блок. Познакомившись или догнав соседа, спрашиваем, что у него
// в очереди: называем хеши своих, а он присылает недостающие. Пока сами отстаём, платежей не берём: монет, которые они тратят, мы можем ещё не знать.
//
// ЭТАПЫ. Ищет соседей, берёт блоки у sldd, догоняет, вровень со всеми, остался один — в каждый миг узел занят чем-то одним, и сменилось оно — говорит об этом (TzStage).
//
// ДРУГОЕ ИМЯ. У соседа бывает несколько адресов, и среди друзей хозяин может назвать их все, а заодно и свой собственный. Узнав по номеру, кто за адресом, узел его запоминает и не звонит туда
// снова и снова, пока с этим соседом уже говорит.
//
// ПРОЩАНИЕ. Молчит двенадцать минут, не представился за полминуты, прислал негодное. За негодное с его адресом десять минут не говорим.
// Старую программу, которая после перехода идёт по прежним правилам, помним не по адресу, а по номеру: на той же машине часто стоит и новая.
//----------------------------------------------------------------------------------------------------------------------
unit soldo.node;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils,
	System.Generics.Collections,
	soldo.tone,
	soldo.params,
	soldo.hash,
	soldo.tx,
	soldo.block,
	soldo.chain,
	soldo.pool,
	soldo.lone,
	soldo.levin,
	soldo.messages,
	soldo.peers,
	soldo.neighbour,
	soldo.sync;
//----------------------------------------------------------------------------------------------------------------------
type
	// Кто умеет протянуть провод. Ответ — потом: TzNode.Opened или TzNode.Failed
	TzPhone = class abstract
	public
		procedure Call(const _Address: TzPeerAddress; _Aim: TzAim); virtual; abstract;
	end;
//----------------------------------------------------------------------------------------------------------------------
	TzNodeSetup = record
		Network: TzNetworkId;
		Port: Word;                        // где принимаем гостей; ноль — никому не говорить
		Only: TArray<TzPeerAddress>;       // только эти соседи и никакие другие
		Friends: TArray<TzPeerAddress>;    // эти — в первую очередь
		Seeds: TArray<TzPeerAddress>;      // к этим — только если больше не к кому: посевные узлы
		IsOnly: Boolean;                   // есть «только эти», даже если адресов за их именами пока не нашли
		Wanted: Integer;                   // скольких соседей искать самим
		GuestLimit: Integer;
		GuestLimitFromHost: Integer;
		IsLoopbackForgiven: Boolean;       // 127.0.0.1 — это мы сами, туда не обижаемся
		IsLoneForbidden: Boolean;          // без соседей не добывать и сомневаться в своей ветке: soldo.lone
		LoneFile: string;
		class function Usual: TzNodeSetup; static;
	end;
//----------------------------------------------------------------------------------------------------------------------
	TzStage = (
		sgMeeting,                         // ищет, с кем говорить
		sgAdopting,                        // берёт блоки у sldd
		sgCatchingUp,                      // отстал и догоняет
		sgReady,                           // вровень с соседями
		sgAlone                            // никто не отвечает
	);
//----------------------------------------------------------------------------------------------------------------------
	TzNode = class
	private const
		SECOND = 1000;
		PAUSE_COMPARE = 300*SECOND;        // раз в столько сверяемся с соседями
		LIMIT_GUEST = 30*SECOND;           // за сколько гость обязан представиться
		LIMIT_HOST = 15*SECOND;            // и тот, к кому пришли мы
		LIMIT_SILENCE = 720*SECOND;        // две пропущенные сверки и ещё немного
		LIMIT_BLOCKS = 180*SECOND;         // сколько ждать блоков, которые просили
		BAN = 600*SECOND;
		PAUSE_ALONE = 20*SECOND;           // соседей нет вовсе: наверное, пропала своя сеть, а не весь мир
		PAUSE_LONGEST = 600*SECOND;
		PEERS_TOLD = 250;
		PINGS_AT_ONCE = 32;
		VERSION = 1;
		REMEMBERED = 1000;                 // обид и неудач
		LEFT_AT_ONCE = 60*SECOND;          // ушёл раньше — значит, что-то ему в нас не подошло
		PAUSE_CLEAN = 60*SECOND;           // раз в столько очередь платежей чистится
		PATIENCE = 20*SECOND;              // сколько без соседей — ещё не беда: одни ушли, другие сейчас придут
		WRONG_TXS = 100;                   // его очередь может отличаться от нашей, но не настолько
		POOL_HASHES = 100000;
		CODE_OK = 1;
		CODE_UNKNOWN = -6;
	private type
		TFailure = record
			Count: Integer;
			Last: UInt64;
		end;
	private
		FChain: TzChain;
		FSetup: TzNodeSetup;
		FPhone: TzPhone;
		FClock: TFunc<UInt64>;
		FOnLog: TProc<string>;
		FId: UInt64;
		FBook: TzPeerBook;
		FPool: TzPool;
		FLone: TzLoneWatch;
		FHasCaughtUp: Boolean;             // хоть раз были вровень с каким-нибудь соседом
		FCleaned: UInt64;
		FNeighbours: TzNeighbours;
		FSync: TzSync;
		FCalls: TDictionary<TzPeerAddress, UInt64>;          // кому звоним и ждём; у проверок — чей номер ожидаем услышать
		FPings: TDictionary<TzPeerAddress, UInt64>;
		FFailures: TDictionary<TzPeerAddress, TFailure>;
		FBans: TDictionary<TzPeerAddress, UInt64>;           // до какой минуты
		FOldOnes: TDictionary<UInt64, UInt64>;               // старые программы, по номеру узла: до какой минуты не говорить
		FNames: TDictionary<TzPeerAddress, UInt64>;          // чей это адрес, по номеру узла
		FStage: TzStage;
		FIsStageTold: Boolean;
		FOwnBlocks: Integer;
		FMet: UInt64;                      // когда последний раз был хоть один сосед; сначала — когда начали
		FCompared: UInt64;
		procedure Log(_Tone: TzTone; const _Topic, _Text: string);
		procedure Remember(const _Address: TzPeerAddress; _Id: UInt64);
		procedure LookAtStage;
		function Now_: UInt64;
		function Card: TzCard;
		procedure Part(_Neighbour: TzNeighbour; const _Reason: string; _Parting: TzParting);
		procedure Handle(_From: TzNeighbour; const _Frame: TzFrame);
		procedure Greet(_From: TzNeighbour; const _Data: TBytes);
		procedure TakeGreeting(_From: TzNeighbour; const _Data: TBytes);
		procedure Compare(_From: TzNeighbour; const _Data: TBytes);
		procedure TakeComparison(_From: TzNeighbour; const _Data: TBytes);
		procedure TakePing(_From: TzNeighbour; const _Data: TBytes);
		procedure PingBack(const _Guest: TzPeerAddress; const _Card: TzCard);
		procedure Hear(const _Peers: TArray<TzPeer>; _TheirTime: UInt64; const _From: TzPeerAddress);
		procedure MeetTip(_From: TzNeighbour; const _Tip: TzTip);
		procedure Fail(const _Address: TzPeerAddress; _Count: Integer);
		function IsWaiting(const _Address: TzPeerAddress): Boolean;
		function IsBanned(const _Address: TzPeerAddress): Boolean;
		function IsOldOne(_Id: UInt64): Boolean;
		function IsUsed(const _Peer: TzPeer): Boolean;
		function OwnCount: Integer;
		function Refusal(const _Guest: TzPeerAddress): string;
		procedure Dial;
		procedure CallOne(const _Address: TzPeerAddress);
		procedure CheckSilence;
		procedure CheckLoneliness;
		procedure Settle(_Whom: TzNeighbour);
		procedure AskPool(_Whom: TzNeighbour);
		procedure AnswerPool(_From: TzNeighbour; const _Data: TBytes);
		procedure TakeTxs(_From: TzNeighbour; const _Data: TBytes);
	public
		// _Clock — миллисекунды, которые только растут; часы на стене для этого не годятся, их переводят
		constructor Create(_Chain: TzChain; const _Setup: TzNodeSetup; _Phone: TzPhone; const _Clock: TFunc<UInt64>; const _OnLog: TProc<string> = nil);
		destructor Destroy; override;
		// nil — говорить не будем, провод можно убрать
		function Opened(_Wire: TzWire; const _Address: TzPeerAddress; _IsGuest: Boolean; _Aim: TzAim): TzNeighbour;
		procedure Failed(const _Address: TzPeerAddress; _Aim: TzAim);
		procedure Received(_From: TzNeighbour; const _Data: TBytes);
		procedure Closed(_Neighbour: TzNeighbour);
		procedure Tick;
		// False — дел больше нет
		function Work: Boolean;
		// Платёж от своего кошелька: годен — в очередь и всем соседям
		function Send(const _Tx: TzTx): TzOffer;
		// Блок, найденный здесь: платежи к нему — из очереди. Вошёл в цепочку — всем соседям
		function TakeOwn(const _Block: TzBlock): TzVerdict;
		// Соседей нет, и показать блок некому. В пробной сети — никогда
		function IsAlone: Boolean;
		property HasCaughtUp: Boolean read FHasCaughtUp;
		property Stage: TzStage read FStage;
		// Сколько блоков нашли мы сами, с самого запуска
		property OwnBlocks: Integer read FOwnBlocks;
		property Pool: TzPool read FPool;
		property Setup: TzNodeSetup read FSetup;
		property Id: UInt64 read FId;
		property Chain: TzChain read FChain;
		property Book: TzPeerBook read FBook;
		property Neighbours: TzNeighbours read FNeighbours;
		property Sync: TzSync read FSync;
		// За именами из настроек нашлись адреса, может быть новые
		procedure Learn(const _Friends, _Only, _Seeds: TArray<TzPeerAddress>);
		// Соседи, которые представились
		function FriendCount: Integer;
		// Звоним туда, соединены или недавно не дозвонились
		function IsWaitedFor(const _Address: TzPeerAddress): Boolean;
	end;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
uses
	System.Math,
	soldo.money,
	soldo.bytes,
	soldo.checkpoints,
	soldo.parcel;
//----------------------------------------------------------------------------------------------------------------------
class function TzNodeSetup.Usual: TzNodeSetup;
begin
	Result:=Default(TzNodeSetup);
	Result.Network:=NetworkId;
	Result.Wanted:=16;
	Result.GuestLimit:=128;
	Result.GuestLimitFromHost:=8;
	Result.IsLoopbackForgiven:=True;
	Result.IsLoneForbidden:=not IsTestNetwork;
end;
//----------------------------------------------------------------------------------------------------------------------
constructor TzNode.Create(_Chain: TzChain; const _Setup: TzNodeSetup; _Phone: TzPhone; const _Clock: TFunc<UInt64>; const _OnLog: TProc<string>);
begin
	inherited Create;
	FChain:=_Chain;
	FSetup:=_Setup;
	FPhone:=_Phone;
	FClock:=_Clock;
	FOnLog:=_OnLog;
	// Новый при каждом запуске. Хранить его нельзя: папку узла копируют на другую машину, и два узла приняли бы друг друга за себя
	repeat
		FId:=UInt64(Random(MaxInt)) shl 33 xor UInt64(Random(MaxInt)) shl 11 xor UInt64(Random(MaxInt));
	until FId<>0;
	FBook:=TzPeerBook.Create;
	FNeighbours:=TzNeighbours.Create(True);
	FSync:=TzSync.Create(FChain, FNeighbours, Part, _OnLog);
	FSync.OnCaughtUp:=
		procedure(_Whom: TzNeighbour)
		begin
			FHasCaughtUp:=True;
			AskPool(_Whom);
		end;
	FPool:=TzPool.Create(FChain);
	FLone:=TzLoneWatch.Create(_Setup.LoneFile);
	FCalls:=TDictionary<TzPeerAddress, UInt64>.Create;
	FPings:=TDictionary<TzPeerAddress, UInt64>.Create;
	FFailures:=TDictionary<TzPeerAddress, TFailure>.Create;
	FBans:=TDictionary<TzPeerAddress, UInt64>.Create;
	FOldOnes:=TDictionary<UInt64, UInt64>.Create;
	FNames:=TDictionary<TzPeerAddress, UInt64>.Create;
	FMet:=Now_;
	FCompared:=Now_;
	FCleaned:=FCompared;
end;
//----------------------------------------------------------------------------------------------------------------------
destructor TzNode.Destroy;
begin
	FNames.Free;
	FOldOnes.Free;
	FBans.Free;
	FFailures.Free;
	FPings.Free;
	FCalls.Free;
	FSync.Free;
	FLone.Free;
	FPool.Free;
	FNeighbours.Free;
	FBook.Free;
	inherited;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNode.Log(_Tone: TzTone; const _Topic, _Text: string);
begin
	if Assigned(FOnLog) then FOnLog(Told(_Tone, _Topic, _Text));
end;
//----------------------------------------------------------------------------------------------------------------------
function TzNode.Now_: UInt64;
begin
	Result:=FClock();
end;
//----------------------------------------------------------------------------------------------------------------------
function TzNode.IsWaitedFor(const _Address: TzPeerAddress): Boolean;
begin
	Result:=FCalls.ContainsKey(_Address) or FFailures.ContainsKey(_Address);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzNode.FriendCount: Integer;
var
	n: TzNeighbour;
begin
	Result:=0;
	for n in FNeighbours do
		if n.IsIntroduced and not n.IsGone then Inc(Result);
end;
//----------------------------------------------------------------------------------------------------------------------
// СОБЫТИЯ
//----------------------------------------------------------------------------------------------------------------------
function TzNode.Opened(_Wire: TzWire; const _Address: TzPeerAddress; _IsGuest: Boolean; _Aim: TzAim): TzNeighbour;
var
	reason: string;
	hello: TzHello;
	empty: TzParcelWriter;
begin
	if _IsGuest then reason:=Refusal(_Address) else reason:='';
	if reason<>''
	then
		begin
			Log(tnQuiet, 'peer', _Address.ToString+' is not let in: '+reason);
			Exit(nil);
		end;
	Result:=TzNeighbour.Create(_Wire, _Address, _IsGuest, _Aim);
	Result.Opened:=Now_;
	Result.LastHeard:=Result.Opened;
	FNeighbours.Add(Result);
	if _IsGuest then Exit;                 // представиться первым должен гость
	if _Aim=aimPing
	then
		begin
			empty.Clear;
			Result.Ask(MSG_PING, empty.ToBytes);
			Exit;
		end;
	FCalls.Remove(_Address);
	hello.Card:=Card;
	hello.Tip:=FSync.Tip;
	Result.Ask(MSG_HELLO, hello.Write);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNode.Failed(const _Address: TzPeerAddress; _Aim: TzAim);
begin
	if _Aim=aimPing then FPings.Remove(_Address)
	else
		begin
			FCalls.Remove(_Address);
			Fail(_Address, 1);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNode.Received(_From: TzNeighbour; const _Data: TBytes);
var
	at: Integer;
	frame: TzFrame;
begin
	if _From.IsGone then Exit;
	_From.LastHeard:=Now_;
	at:=0;
	try
		while not _From.IsGone and _From.Frames.Take(_Data, at, frame) do Handle(_From, frame);
	except
		// Любая посылка, которая не читается, кончается здесь. Узел при этом цел: разбор ничего не меняет, а суд над блоком сам возвращает всё назад
		on e: EzBroken do Part(_From, e.Message, paWrong);
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNode.Closed(_Neighbour: TzNeighbour);
begin
	if not _Neighbour.IsGone
	then
		begin
			// Ушёл сам. Если сразу, звонить ему опять через секунду незачем: он, например, на другой ветке, и встреча кончится тем же
			if not _Neighbour.IsGuest and (_Neighbour.Aim=aimTalk) and (not _Neighbour.IsIntroduced or (Now_-_Neighbour.Opened<LEFT_AT_ONCE))
			then
				Fail(_Neighbour.Address, 1);
			if _Neighbour.IsIntroduced and (_Neighbour.Id<>FId) then Log(tnQuiet, 'peer', _Neighbour.ToString+' has left');
			_Neighbour.IsGone:=True;
			FSync.Forget(_Neighbour);
		end;
	if _Neighbour.Aim=aimPing then FPings.Remove(_Neighbour.Address);
	FNeighbours.Remove(_Neighbour);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNode.Tick;
var
	compare: TzCompare;
	n: TzNeighbour;
	data: TBytes;
begin
	CheckSilence;
	// Догнали кого-то — скажем и остальным: кто-нибудь из них, может быть, отстал ещё больше нас, а о новом у нас узнал бы только через пять минут
	if (Now_-FCompared>=PAUSE_COMPARE) or FSync.HasNews
	then
		begin
			FCompared:=Now_;
			FSync.HasNews:=False;
			compare.Tip:=FSync.Tip;
			data:=compare.Write;
			for n in FNeighbours do
				if n.IsIntroduced then n.Ask(MSG_COMPARE, data);
		end;
	if Now_-FCleaned>=PAUSE_CLEAN
	then
		begin
			FCleaned:=Now_;
			FPool.Clean;
		end;
	Dial;
	FSync.Look;
	if FSetup.IsLoneForbidden and not FSync.IsAdopting then CheckLoneliness;
	LookAtStage;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzNode.Work: Boolean;
begin
	Result:=FSync.Work;
end;
//----------------------------------------------------------------------------------------------------------------------
// ПОСЫЛКИ
//----------------------------------------------------------------------------------------------------------------------
procedure TzNode.Handle(_From: TzNeighbour; const _Frame: TzFrame);
var
	ping: TzPingAnswer;
begin
	// Два вопроса, на которые отвечают и незнакомому
	if _Frame.Command=MSG_PING
	then
		begin
			if _Frame.Kind=fkAnswer then TakePing(_From, _Frame.Data)
			else
				begin
					TzParcel.Read(_Frame.Data).Free;
					ping.Status:=PING_ANSWER;
					ping.Id:=FId;
					if _Frame.Kind=fkQuestion then _From.Answer(MSG_PING, ping.Write, CODE_OK);
				end;
			Exit;
		end;
	if _Frame.Command=MSG_HELLO
	then
		begin
			if _Frame.Kind=fkAnswer then TakeGreeting(_From, _Frame.Data) else Greet(_From, _Frame.Data);
			Exit;
		end;
	if not _From.IsIntroduced then raise EzBroken.CreateFmt('the message %u before the introduction', [_Frame.Command]);
	case _Frame.Command of
		MSG_COMPARE: if _Frame.Kind=fkAnswer then TakeComparison(_From, _Frame.Data) else Compare(_From, _Frame.Data);
		MSG_NEW_BLOCK: FSync.TakeNewBlock(_From, _Frame.Data);
		MSG_ASK_CHAIN: FSync.AnswerChain(_From, _Frame.Data);
		MSG_CHAIN: FSync.TakeChain(_From, _Frame.Data);
		MSG_ASK_BLOCKS: FSync.AnswerBlocks(_From, _Frame.Data);
		MSG_BLOCKS: FSync.TakeBlocks(_From, _Frame.Data);
		MSG_NEW_TXS: TakeTxs(_From, _Frame.Data);
		MSG_ASK_POOL: AnswerPool(_From, _Frame.Data);
	else
		// Незнакомый вопрос — не обман, а узел поновее нас
		if _Frame.Kind=fkQuestion then _From.Answer(_Frame.Command, nil, CODE_UNKNOWN);
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// ЗНАКОМСТВО
//----------------------------------------------------------------------------------------------------------------------
function TzNode.Card: TzCard;
begin
	Result.Network:=FSetup.Network;
	Result.Version:=VERSION;
	Result.Id:=FId;
	Result.Time:=FChain.Clock();
	Result.Port:=FSetup.Port;
end;
//----------------------------------------------------------------------------------------------------------------------
// К нам пришли и представились
procedure TzNode.Greet(_From: TzNeighbour; const _Data: TBytes);
var
	hello: TzHello;
	answer: TzHelloAnswer;
begin
	if not _From.IsGuest or _From.IsIntroduced then raise EzBroken.Create('it introduces itself once more');
	hello:=TzHello.Read(_Data);
	if not CompareMem(@hello.Card.Network, @FSetup.Network, SizeOf(TzNetworkId))
	then
		begin
			Part(_From, 'it is of another network', paQuiet);
			Exit;
		end;
	// Она приходит снова и снова, и каждый раз мы взялись бы догонять цепочку, которую не возьмём. Молча: в журнале о ней уже сказано
	if IsOldOne(hello.Card.Id)
	then
		begin
			Part(_From, '', paQuiet);
			Exit;
		end;
	if not FSync.IsCountPossible(hello.Tip.Count) then raise EzBroken.CreateFmt('it cannot have %u blocks', [hello.Tip.Count]);
	_From.Id:=hello.Card.Id;
	_From.Version:=hello.Card.Version;
	_From.IsIntroduced:=True;

	answer.Card:=Card;
	answer.Tip:=FSync.Tip;
	answer.Peers:=FBook.Tell(_From.Address, PEERS_TOLD);
	_From.Answer(MSG_HELLO, answer.Write, CODE_OK);
	// сам к себе пришёл: сейчас он это поймёт и уйдёт
	if _From.Id<>FId then Log(tnPlain, 'peer', Format('%s, %s blocks', [_From.ToString, NumberToStr(hello.Tip.Count)]));
	PingBack(_From.Address, hello.Card);
	MeetTip(_From, hello.Tip);
	Settle(_From);
end;
//----------------------------------------------------------------------------------------------------------------------
// Мы пришли, и нам ответили
procedure TzNode.TakeGreeting(_From: TzNeighbour; const _Data: TBytes);
var
	hello: TzHelloAnswer;
	peer: TzPeer;
	n: TzNeighbour;
begin
	if _From.IsGuest or _From.IsIntroduced or (_From.Aim<>aimTalk) then Exit;
	hello:=TzHelloAnswer.Read(_Data);
	if not CompareMem(@hello.Card.Network, @FSetup.Network, SizeOf(TzNetworkId))
	then
		begin
			Part(_From, 'it is of another network', paQuiet);
			Exit;
		end;
	if hello.Card.Id=FId
	then
		begin
			FBook.Forget(_From.Address);
			Remember(_From.Address, FId);
			Part(_From, 'it is this node itself', paQuiet);
			Exit;
		end;
	if IsOldOne(hello.Card.Id)
	then
		begin
			Part(_From, '', paOtherBranch);
			Exit;
		end;
	Hear(hello.Peers, hello.Card.Time, _From.Address);
	if not FSync.IsCountPossible(hello.Tip.Count) then raise EzBroken.CreateFmt('it cannot have %u blocks', [hello.Tip.Count]);
	for n in FNeighbours do
		if (n<>_From) and not n.IsGuest and not n.IsGone and n.IsIntroduced and (n.Id=hello.Card.Id)
		then
			begin
				Remember(_From.Address, n.Id);
				Part(_From, 'we have it already by another address', paQuiet);
				Exit;
			end;
	_From.Id:=hello.Card.Id;
	_From.Version:=hello.Card.Version;
	_From.IsIntroduced:=True;
	peer.Address:=_From.Address;
	peer.Id:=_From.Id;
	peer.Seen:=FChain.Clock();
	FBook.Meet(peer);
	Log(tnPlain, 'peer', Format('%s, %s blocks', [_From.ToString, NumberToStr(hello.Tip.Count)]));
	MeetTip(_From, hello.Tip);
	Settle(_From);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNode.MeetTip(_From: TzNeighbour; const _Tip: TzTip);
begin
	_From.Tip:=_Tip;
	FSync.Look;
end;
//----------------------------------------------------------------------------------------------------------------------
// ПЛАТЕЖИ
//----------------------------------------------------------------------------------------------------------------------
// Познакомились. Если догонять его не надо, остаётся спросить о платежах; надо — спросим потом
procedure TzNode.Settle(_Whom: TzNeighbour);
begin
	if _Whom.IsGone or not FChain.Has(_Whom.Tip.Top) then Exit;
	FHasCaughtUp:=True;
	AskPool(_Whom);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNode.AskPool(_Whom: TzNeighbour);
var
	ask: TzAskPool;
	item: TzWaiting;
begin
	if _Whom.Version<1 then Exit;          // старые узлы о таком не слышали
	ask.Txs:=nil;
	for item in FPool.All do ask.Txs:=ask.Txs+[item.Hash];
	_Whom.Tell(MSG_ASK_POOL, ask.Write);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNode.AnswerPool(_From: TzNeighbour; const _Data: TBytes);
var
	ask: TzAskPool;
	known: TzHashSet;
	hash: TzHash;
	item: TzWaiting;
	new: TzNewTxs;
begin
	ask:=TzAskPool.Read(_Data);
	if Length(ask.Txs)>POOL_HASHES then raise EzBroken.Create('its pool cannot be so big');
	new.Txs:=nil;
	known:=TzHashSet.Create;
	try
		for hash in ask.Txs do known.Add(hash);
		for item in FPool.Ready do
			if not known.Has(item.Hash) then new.Txs:=new.Txs+[TzBlockBytes.BytesOf(item.Tx)];
	finally
		known.Free;
	end;
	if new.Txs<>nil then _From.Tell(MSG_NEW_TXS, new.Write);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNode.TakeTxs(_From: TzNeighbour; const _Data: TBytes);
var
	new, good: TzNewTxs;
	bytes: TBytes;
	r: TzReader;
	tx: TzTx;
	isRead: Boolean;
	offer: TzOffer;
begin
	new:=TzNewTxs.Read(_Data);
	if FSync.IsBusy then Exit;
	good.Txs:=nil;
	for bytes in new.Txs do
		begin
			tx:=Default(TzTx);
			isRead:=False;
			try
				r:=TzReader.Create(bytes);
				tx.Read(r);
				isRead:=r.IsEnd;
			except
				on EzBroken do ;                  // не прочёлся — негоден
			end;
			if isRead then offer:=FPool.Offer(tx) else offer:=ofWrong;
			if offer=ofTaken then good.Txs:=good.Txs+[bytes]
			else if offer=ofWrong then Inc(_From.WrongTxs);
			// Один-другой негодный бывает и у честного: он мог не знать блока, который мы уже знаем
			if _From.WrongTxs>WRONG_TXS then raise EzBroken.Create('it sends wrong payments: '+FPool.Reason);
		end;
	if good.Txs<>nil then FSync.Tell(MSG_NEW_TXS, good.Write, _From);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzNode.Send(const _Tx: TzTx): TzOffer;
var
	new: TzNewTxs;
begin
	Result:=FPool.Offer(_Tx);
	if Result<>ofTaken then Exit;
	new.Txs:=[TzBlockBytes.BytesOf(_Tx)];
	FSync.Tell(MSG_NEW_TXS, new.Write, nil);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzNode.TakeOwn(const _Block: TzBlock): TzVerdict;
var
	txs: TArray<TzTx>;
	hash: TzHash;
	item: TzWaiting;
begin
	txs:=nil;
	for hash in _Block.TxHashes do
		if FPool.Find(hash, item) then txs:=txs+[item.Tx];
	Result:=FChain.Take(_Block, txs);
	if Result in [vdAdded, vdSwitched]
	then
		begin
			Inc(FOwnBlocks);
			Log(tnGood, 'block', Format('A new block of our own, %s: %s SLD', [NumberToStr(FChain.Tail.Height-1), MoneyToStr(_Block.Miner.OutputSum)]));
			FSync.Publish(_Block, txs);
		end
	else if Result=vdRefused then Log(tnError, 'block', 'Our own block is refused: '+FChain.Reason);
end;
//----------------------------------------------------------------------------------------------------------------------
// ОДИНОЧЕСТВО
//----------------------------------------------------------------------------------------------------------------------
function TzNode.IsAlone: Boolean;
begin
	Result:=FSetup.IsLoneForbidden and ((FriendCount=0) or not FHasCaughtUp);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNode.CheckLoneliness;
var
	count, droppable: UInt32;
begin
	droppable:=0;
	if Int64(FChain.Tail.Height)>LastCheckpoint+1 then droppable:=UInt32(Int64(FChain.Tail.Height)-1-LastCheckpoint);
	// первый блок не снимается
	if droppable>=FChain.Tail.Height then droppable:=FChain.Tail.Height-1;
	count:=FLone.Look(FriendCount, FChain.Tail.Height, FChain.NextWork, droppable, Now_);
	if count=0 then Exit;
	Log(tnWarning, 'chain', Format('Nobody else for five minutes, and the difficulty is too small for a whole network. This looks like a branch of our own: the last %d blocks are thrown away', [count]));
	FChain.RollBack(FChain.Tail.Height-1-count);
	FFailures.Clear;
end;
//----------------------------------------------------------------------------------------------------------------------
// Рассказ соседа. Часы у него могут врать, поэтому важно не время, а сколько прошло
procedure TzNode.Hear(const _Peers: TArray<TzPeer>; _TheirTime: UInt64; const _From: TzPeerAddress);
var
	peers: TArray<TzPeer>;
	i: Integer;
	age, time: UInt64;
begin
	peers:=Copy(_Peers);
	time:=FChain.Clock();
	for i:=0 to High(peers) do
		begin
			if peers[i].Seen=0 then Continue;
			age:=0;
			if _TheirTime>peers[i].Seen then age:=_TheirTime-peers[i].Seen;
			if age<time then peers[i].Seen:=time-age else peers[i].Seen:=0;
		end;
	FBook.Hear(peers, _From);
end;
//----------------------------------------------------------------------------------------------------------------------
// Раз в пять минут
procedure TzNode.Compare(_From: TzNeighbour; const _Data: TBytes);
var
	compare: TzCompare;
	answer: TzCompareAnswer;
begin
	compare:=TzCompare.Read(_Data);
	if not FSync.IsCountPossible(compare.Tip.Count) then raise EzBroken.CreateFmt('it cannot have %u blocks', [compare.Tip.Count]);
	answer.Time:=FChain.Clock();
	answer.Tip:=FSync.Tip;
	answer.Peers:=FBook.Tell(_From.Address, PEERS_TOLD);
	_From.Answer(MSG_COMPARE, answer.Write, CODE_OK);
	MeetTip(_From, compare.Tip);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNode.TakeComparison(_From: TzNeighbour; const _Data: TBytes);
var
	answer: TzCompareAnswer;
	peer: TzPeer;
begin
	answer:=TzCompareAnswer.Read(_Data);
	// Держится уже давно, прежние неудачи забыты
	if not _From.IsGuest and (Now_-_From.Opened>=LEFT_AT_ONCE) then FFailures.Remove(_From.Address);
	if not FSync.IsCountPossible(answer.Tip.Count) then raise EzBroken.CreateFmt('it cannot have %u blocks', [answer.Tip.Count]);
	Hear(answer.Peers, answer.Time, _From.Address);
	if not _From.IsGuest
	then
		begin
			peer.Address:=_From.Address;
			peer.Id:=_From.Id;
			peer.Seen:=FChain.Clock();
			FBook.Meet(peer);
		end;
	MeetTip(_From, answer.Tip);
end;
//----------------------------------------------------------------------------------------------------------------------
// Перезвонить гостю. Порт, с которого он пришёл, случайный, а рассказывать о нём стоит, только если по порту из визитки действительно отвечает он
procedure TzNode.PingBack(const _Guest: TzPeerAddress; const _Card: TzCard);
var
	address: TzPeerAddress;
begin
	if (_Card.Id=FId) or (_Card.Port=0) or (_Card.Port>High(Word)) or (FPings.Count>=PINGS_AT_ONCE) then Exit;
	address:=_Guest;
	address.Port:=Word(_Card.Port);
	if FPings.ContainsKey(address) then Exit;
	FPings.Add(address, _Card.Id);
	FPhone.Call(address, aimPing);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNode.TakePing(_From: TzNeighbour; const _Data: TBytes);
var
	answer: TzPingAnswer;
	peer: TzPeer;
	id: UInt64;
begin
	if _From.Aim<>aimPing then Exit;
	answer:=TzPingAnswer.Read(_Data);
	if (answer.Status=PING_ANSWER) and FPings.TryGetValue(_From.Address, id) and (id=answer.Id)
	then
		begin
			peer.Address:=_From.Address;
			peer.Id:=answer.Id;
			peer.Seen:=FChain.Clock();
			FBook.Meet(peer);
		end;
	Part(_From, '', paQuiet);
end;
//----------------------------------------------------------------------------------------------------------------------
// ПРОЩАНИЕ
//----------------------------------------------------------------------------------------------------------------------
procedure TzNode.Part(_Neighbour: TzNeighbour; const _Reason: string; _Parting: TzParting);
var
	host: TzPeerAddress;
	tone: TzTone;
begin
	if _Neighbour.IsGone then Exit;
	tone:=tnQuiet;
	if _Parting<>paQuiet then tone:=tnWarning;
	if _Reason<>'' then Log(tone, 'peer', _Neighbour.ToString+' is left: '+_Reason);
	_Neighbour.Hang;
	FSync.Forget(_Neighbour);
	if (_Parting=paWrong) and not (FSetup.IsLoopbackForgiven and _Neighbour.Address.IsLoopback)
	then
		begin
			host:=_Neighbour.Address;
			host.Port:=0;
			if FBans.Count>=REMEMBERED then FBans.Clear;
			FBans.AddOrSetValue(host, Now_+BAN);
		end;
	if _Parting=paOldRules
	then
		begin
			if FOldOnes.Count>=REMEMBERED then FOldOnes.Clear;
			FOldOnes.AddOrSetValue(_Neighbour.Id, Now_+BAN);
		end;
	if _Neighbour.IsGuest or (_Neighbour.Aim<>aimTalk) then Exit;
	if _Parting in [paOtherBranch, paOldRules] then Fail(_Neighbour.Address, 8)
	else if not _Neighbour.IsIntroduced then Fail(_Neighbour.Address, 1);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNode.CheckSilence;
var
	n: TzNeighbour;
	time: UInt64;
	limit: UInt64;
begin
	time:=Now_;
	for n in FNeighbours do
		begin
			if n.IsGone then Continue;
			limit:=LIMIT_HOST;
			if n.IsGuest then limit:=LIMIT_GUEST;
			if not n.IsIntroduced
			then
				begin
					if time-n.Opened>limit then Part(n, 'it has not introduced itself', paQuiet);
				end
			else if time-n.LastHeard>LIMIT_SILENCE then Part(n, 'silence', paQuiet)
			else if (n=FSync.Leader) and FSync.IsWaiting and (time-n.LastHeard>LIMIT_BLOCKS) then Part(n, 'the blocks we have asked for do not come', paQuiet);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
// КОГО ЗВАТЬ
//----------------------------------------------------------------------------------------------------------------------
procedure TzNode.Fail(const _Address: TzPeerAddress; _Count: Integer);
var
	failure: TFailure;
begin
	if not FFailures.TryGetValue(_Address, failure) then failure.Count:=0;
	Inc(failure.Count, _Count);
	failure.Last:=Now_;
	// лишний звонок дешевле списка без конца
	if FFailures.Count>=REMEMBERED then FFailures.Clear;
	FFailures.AddOrSetValue(_Address, failure);
end;
//----------------------------------------------------------------------------------------------------------------------
// Пауза удваивается: 10, 20, 40 секунд и так до десяти минут
function TzNode.IsWaiting(const _Address: TzPeerAddress): Boolean;
var
	failure: TFailure;
	pause, limit: UInt64;
begin
	if not FFailures.TryGetValue(_Address, failure) then Exit(False);
	pause:=5*SECOND*(UInt64(1) shl Min(failure.Count, 8));
	limit:=PAUSE_LONGEST;
	if OwnCount=0 then limit:=PAUSE_ALONE;
	Result:=Now_<failure.Last+Min(pause, limit);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzNode.IsBanned(const _Address: TzPeerAddress): Boolean;
var
	host: TzPeerAddress;
	until_: UInt64;
begin
	host:=_Address;
	host.Port:=0;
	Result:=FBans.TryGetValue(host, until_) and (until_>Now_);
	if not Result then FBans.Remove(host);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzNode.IsOldOne(_Id: UInt64): Boolean;
var
	until_: UInt64;
begin
	Result:=FOldOnes.TryGetValue(_Id, until_) and (until_>Now_);
	if not Result then FOldOnes.Remove(_Id);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzNode.Refusal(const _Guest: TzPeerAddress): string;
var
	n: TzNeighbour;
	guests, same: Integer;
begin
	Result:='';
	if IsBanned(_Guest) then Exit('it has broken the rules lately');
	guests:=0;
	same:=0;
	for n in FNeighbours do
		if n.IsGuest and not n.IsGone
		then
			begin
				Inc(guests);
				if n.Address.SameHost(_Guest) then Inc(same);
			end;
	if guests>=FSetup.GuestLimit then Result:='too many guests'
	else if same>=FSetup.GuestLimitFromHost then Result:='too many guests from this address';
end;
//----------------------------------------------------------------------------------------------------------------------
// Сколько соседей мы нашли сами. Считать и гостей нельзя: вражеские узлы пришли бы толпой, и мы перестали бы искать честных
function TzNode.OwnCount: Integer;
var
	n: TzNeighbour;
begin
	Result:=0;
	for n in FNeighbours do
		if not n.IsGuest and not n.IsGone and (n.Aim=aimTalk) then Inc(Result);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzNode.IsUsed(const _Peer: TzPeer): Boolean;
var
	n: TzNeighbour;
	id: UInt64;
begin
	// своими ушами слышанное вернее рассказанного: номер у узла новый при каждом запуске
	if not FNames.TryGetValue(_Peer.Address, id) then id:=_Peer.Id;
	Result:=(id=FId) or FCalls.ContainsKey(_Peer.Address);
	if Result then Exit;
	for n in FNeighbours do
		if not n.IsGone and (n.Aim=aimTalk) and (n.IsIntroduced and (n.Id=id) or not n.IsGuest and (n.Address=_Peer.Address)) then Exit(True);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNode.Learn(const _Friends, _Only, _Seeds: TArray<TzPeerAddress>);
begin
	FSetup.Friends:=_Friends;
	FSetup.Only:=_Only;
	FSetup.Seeds:=_Seeds;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNode.Remember(const _Address: TzPeerAddress; _Id: UInt64);
begin
	if FNames.Count>=REMEMBERED then FNames.Clear;
	FNames.AddOrSetValue(_Address, _Id);
end;
//----------------------------------------------------------------------------------------------------------------------
// Раз в секунду: не сменилось ли то, чем узел занят
procedure TzNode.LookAtStage;
var
	stage: TzStage;
begin
	if FriendCount>0 then FMet:=Now_;
	stage:=FStage;
	if FSync.IsAdopting then stage:=sgAdopting
	else if FriendCount=0
	then
		begin
			if Now_-FMet>=PATIENCE then stage:=sgAlone
			else if stage=sgAdopting then stage:=sgMeeting;
		end
	else if FSync.IsFarBehind then stage:=sgCatchingUp
	else if FHasCaughtUp then stage:=sgReady
	else stage:=sgMeeting;
	if (stage=FStage) and FIsStageTold then Exit;
	FStage:=stage;
	FIsStageTold:=True;
	case stage of
		sgMeeting: Log(tnStep, 'net', 'Looking for other nodes');
		sgReady: Log(tnGood, 'sync', Format('Up to date with the network, %s blocks', [NumberToStr(FChain.Tail.Height)]));
		sgAlone: Log(tnWarning, 'net', 'No other node answers. Calling them again and again');
		// о двух остальных уже сказали те, кто этим занят
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNode.CallOne(const _Address: TzPeerAddress);
begin
	FCalls.AddOrSetValue(_Address, Now_);
	FPhone.Call(_Address, aimTalk);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNode.Dial;
	//------------------------------------------------------------------------------------------------------------------
	procedure CallAll(const _Addresses: TArray<TzPeerAddress>);
	var
		address: TzPeerAddress;
		peer: TzPeer;
	begin
		for address in _Addresses do
			begin
				peer:=Default(TzPeer);
				peer.Address:=address;
				if not IsUsed(peer) and not IsWaiting(address) and not IsBanned(address) then CallOne(address);
			end;
	end;
	//------------------------------------------------------------------------------------------------------------------
	// Из двадцати самых свежих, и чем свежее, тем чаще: куб случайного числа от нуля до единицы жмётся к нулю
	procedure CallSome(const _Peers: TArray<TzPeer>; _Wanted: Integer);
	var
		free: TArray<TzPeer>;
		peer: TzPeer;
		at: Integer;
	begin
		free:=nil;
		for peer in _Peers do
			if not IsUsed(peer) and not IsWaiting(peer.Address) and not IsBanned(peer.Address) then free:=free+[peer];
		while (free<>nil) and (OwnCount+FCalls.Count<_Wanted) do
			begin
				at:=Trunc(Power(Random, 3)*Min(Length(free), 20));
				CallOne(free[at].Address);
				Delete(free, at, 1);
			end;
	end;
	//------------------------------------------------------------------------------------------------------------------
begin
	if FSetup.IsOnly or (FSetup.Only<>nil)
	then
		begin
			CallAll(FSetup.Only);
			Exit;
		end;
	CallAll(FSetup.Friends);
	// Семь из десяти — проверенные; остальные места — новым, иначе книжка никогда не обновится. Не нашлось новых — опять проверенные
	CallSome(FBook.Known, FSetup.Wanted*7 div 10);
	CallSome(FBook.Heard, FSetup.Wanted);
	CallSome(FBook.Known, FSetup.Wanted);
	// Звонить некому и никто не отвечает: новый узел или пролежавший полгода. Посевной узел — обычный узел, с ним и останемся, а об остальных он расскажет
	if (FriendCount=0) and (FCalls.Count=0) then CallAll(FSetup.Seeds);
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
