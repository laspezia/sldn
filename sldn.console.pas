//----------------------------------------------------------------------------------------------------------------------
// sldn.console — команды программы: из командной строки или с приглашения
//----------------------------------------------------------------------------------------------------------------------
// Без аргументов программа включает узел, как sldd: открывает цепочку, соединяется с другими и ждёт команд. С аргументами выполняет одну команду и выходит. Команды и там, и там одни.
//
// Строки о происходящем приходят из потока узла, а команды набирает человек, и окно у них одно. Поэтому на выводе замок, а строка, пришедшая, пока ждём команды, встаёт на место
// приглашения, и оно печатается под ней заново. То же самое пишется в журнал, sldn.log: окно закроют, а он останется.
//
// Закрыть окно или нажать Ctrl+C — то же, что exit. Windows говорит об этом в своём потоке, и главный может в этот миг закрывать узел сам: кто первый взял Closing, тот и закрывает.
//----------------------------------------------------------------------------------------------------------------------
unit sldn.console;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils,
	System.SyncObjs,
	soldo.chainfile,
	soldo.store,
	soldo.chain,
	soldo.work,
	soldo.show,
	soldo.peers,
	soldo.address,
	soldo.rpc,
	sldn.settings,
	sldn.firewall,
	sldn.http,
	sldn.log,
	sldn.net,
	sldn.screen,
	sldn.version;
//----------------------------------------------------------------------------------------------------------------------
type
	TzNodeConsole = class
	private type
		// Чего ответы кошелькам просят у программы
		THost = class(TzRpcHost)
			Console: TzNodeConsole;
			function StartMining(const _Address: TzAddress; _Threads: Integer): Boolean; override;
			procedure StopMining; override;
			procedure StopAll; override;
			function Command(const _Line: string; out _Text: string): Integer; override;
		end;
	private
		FHost: THost;
		FRpc: TzRpc;                   // ответы
		FHttp: TzHttp;                 //	и дверь для них; nil — закрыта
		FOnStop: TProc;
		FTrouble: string;              // из-за чего узел закрылся сам
		FOnLine: TProc<string>;
		FOld: TzChainFile;             // цепочка C++-узла
		FStore: TzStore;               // своя
		FNode: TzChain;
		FNet: TzNet;                   // nil — сеть выключена
		FIsNetworkKnown: Boolean;      // какая сеть, настоящая или пробная, уже решено
		FView: TzBlockView;            // последний показанный блок: next, prev и tx считают от него
		FHasView: Boolean;
		FWork: TzWork;
		FSettings: TzSettings;
		FAnswer: TStringBuilder;       // не nil — печатаем не в окно, а в ответ тому, кто спросил по HTTP
		FScreen: TCriticalSection;     // в окно пишет кто-то один
		FIsAsking: Boolean;            // на экране приглашение, ждём команды
		FLog: TzNodeLog;               // nil — узел не включали или журнал ведёт тот, кто нас завёл
		FEarly: TArray<string>;        // сказанное раньше, чем открылся журнал: он в папке узла, а её ещё нужно занять
		FIsStarting: Boolean;
		FStarted: TDateTime;
		procedure ChooseNetwork;
		function IsTest: Boolean;
		function IsTheirFolder(const _Folder: string): Boolean;
		function GetOld: TzChainFile;
		function GetNode: TzChain;
		function GetChain: TzBlockSource;
		function Number(const _Text: string): UInt32;
		procedure ShowBlockAt(_Height: Int64);
		procedure ShowList(const _Words: TArray<string>);
		procedure ShowTx(const _Words: TArray<string>);
		procedure ShowFound(const _Words: TArray<string>);
		procedure ShowCoin(const _Words: TArray<string>);
		procedure Row(const _Name, _Value: string);
		procedure ShowStatus;
		procedure ShowStat(const _Words: TArray<string>);
		procedure ShowConnects;
		function StageToText: string;
		procedure ShowPeers;
		procedure ShowPool;
		procedure StartMining;
		function ListenAt: TArray<TzPeerAddress>;
		procedure OpenDoor;
		procedure PrintSettings;
		procedure CloseNet;
		procedure StartNode;
		procedure ShowTip;
		procedure StopSoon(_Code: Integer);
		procedure SwitchMining(const _Words: TArray<string>);
		procedure SwitchNet(const _Words: TArray<string>);
		procedure PrintLine(_Line: string);
		procedure Say(const _Text: string);
		procedure SayLine(const _Text: string = '');
		function IsForRunning(const _Words: TArray<string>): Boolean;
		function AskRunning(const _Words: TArray<string>; const _Why: string): Integer;
		procedure WriteCheckpoints;
		function ExecuteAnywhere(const _Words: TArray<string>): Boolean;
		procedure Adopt(const _Words: TArray<string>);
		procedure TakeBack(const _Words: TArray<string>);
		function CheckCheckpoints: Boolean;
		function CheckRules(const _Words: TArray<string>): Boolean;
		function CheckWork(const _Words: TArray<string>): Boolean;
		function Execute(const _Words: TArray<string>): Boolean;
	public
		// Настройки остаются за тем, кто их дал
		constructor Create(_Settings: TzSettings);
		destructor Destroy; override;
		// код выхода программы: 0 — всё хорошо, 1 — проверка нашла расхождение, 2 — ошибка
		function RunOnce(const _Words: TArray<string>): Integer;
		// Включить узел и ждать команд. _IsWithNet = False — только ждать
		procedure RunPrompt(_IsWithNet: Boolean);
		function IsNetOn: Boolean;
		// Включить сеть и всё, что к ней написано в ini
		procedure OpenNet;
		// Программу попросили закончиться по HTTP. Не задано — выходим сами
		property OnStop: TProc read FOnStop write FOnStop;
		// Почему узел попросил себя остановить; пусто — попросили его
		property Trouble: string read FTrouble;
		// Куда писать о происходящем; не задано — в окно
		property OnLine: TProc<string> read FOnLine write FOnLine;
		// Журнал в папке узла
		function NewLog(_IsEcho: Boolean): TzNodeLog;
		function NodeFolder: string;
		function OldFolder: string;
		// Порты, в которые приходят с других компьютеров. В настройках сказано брандмауэр не трогать — пусто
		function Gates: TArray<TzGatePort>;
		// Всё открывается при первой надобности, папки — из ini
		property Old: TzChainFile read GetOld;
		property Node: TzChain read GetNode;
		// откуда показывать блоки: из своей цепочки, если она есть, иначе из старой
		property Chain: TzBlockSource read GetChain;
	end;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
uses
	Winapi.Windows,
	soldo.tone,
	System.Classes,
	System.IOUtils,
	System.Diagnostics,
	System.DateUtils,
	soldo.hash,
	soldo.tx,
	soldo.params,
	soldo.money,
	soldo.checkpoints,
	soldo.report,
	soldo.pool,
	soldo.messages,
	soldo.neighbour,
	soldo.node,
	soldo.walk,
	soldo.adopt,
	z.u.json;
//----------------------------------------------------------------------------------------------------------------------
resourcestring
	S_NO_FOLDER = 'Where is the chain? Write the folder with chain.data into %s: [%s] %s=';
	S_NO_NODE = 'Where may this node keep its chain, about 20 GB? Write an empty folder into %s: [%s] %s=';
	S_THEIR_FOLDER = '%s is the folder of sldd: its blocks are used from there, and what this node keeps itself is in %s';
	S_BRANCHES = 'branches';
	S_USAGE_BACK = 'rollback <count of blocks>';
	S_TOO_MANY = 'Only %s blocks can be taken off';
	S_USAGE_FIND = 'find <hash, 64 digits>';
	S_NOT_FOUND = 'There is neither a block nor a payment with such a hash';
	S_USAGE_COIN = 'coin <sum> <number>, as coin 1 12123237';
	S_NO_COIN = 'There is no coin of %s SLD with the number %u';
	S_COIN = 'The coin of %s SLD #%u was made in the block %s';
	S_NOT_NUMBER = 'Not a number: %s';
	S_NO_BLOCK = 'There is no such block, the last one is %s';
	S_USAGE_LIST = 'list <from> [count]';
	S_USAGE_BLOCK = 'block <height>';
	S_USAGE_TX = 'tx <number> or tx <height> <number>';
	S_NOT_SHOWN_TX = 'Show a block first, or say tx <height> <number>';
	S_NOT_SHOWN = 'Show a block first';
	S_WRONG_CHECKPOINT = 'Block %s is %s, the checkpoint is %s';
	S_CHECKPOINTS = 'Checkpoints: %d of %d are in the chain, %d are right, %d are wrong';
	S_PROGRESS = '%s of %s blocks, %d%%, %d s';
	S_CHECKED = 'Checked %s blocks in %d s';
	S_TRANSACTIONS = '  transactions  ';
	S_COINS_MADE = '  coins made    ';
	S_SUMS = ' different sums';
	S_COINS_SPENT = '  coins spent   ';
	S_FEES = '  fees          ';
	S_MONEY = '  all money     ';
	S_LAST_BLOCK = '  last block    ';
	S_RINGS = '  signatures    ';
	S_WORKS = '  proofs        ';
	S_OF = ' checked of ';
	S_ALL_HOLD = 'Every rule holds';
	S_USAGE_WORK = 'work <step> [from] [to]';
	S_NO_WORK = 'The work of the block %s is not done: %s';
	S_WORK_PROGRESS = '%s of %s proofs, %d s';
	S_WORK_DONE = 'Proofs checked %s in %d s, wrong %s';
	S_BROKEN = 'Broken rules: ';
	S_UNKNOWN = 'Unknown command "%s", try help';
	S_NET_OFF = 'The network is off, "net" turns it on';
	S_NET_IS_ON = 'Turn the network off first: net off';
	S_NET_LISTENS = 'Listening on %s';
	S_RPC_LISTENS = 'Wallets are answered on %s';
	S_NET_DEAF = 'Nobody can come to this node: [net] listen= is empty';
	S_NET_TEST = 'It is the test network';
	S_SETTINGS = 'Settings: %s';
	S_SETTINGS_MADE = 'Settings: %s. There was no such file, now there is: write the folder and the ports into it';
	S_SETTINGS_TAKEN = 'Settings: %s. There was no such file, now there is, with the values from %s';
	S_SETTINGS_LEFT = 'Not taken from there: %s';
	S_UNKNOWN_SETTING = 'There is no such setting: %s';
	S_WRONG_PORT = 'Expected a port in %s: [%s] outside=, not %s';
	S_NO_DOOR = 'It can be asked, if there is a port in %s: [rpc] listen=';
	S_NOT_FOR_RUNNING = 'A node that is running does not do it: stop it first';
	S_NO_ANSWER = 'It does not answer on %s: %s';
	S_CHECKPOINTS_WRITTEN = '%d checkpoints are in %s';
	S_NEIGHBOURS = 'neighbours';
	S_IN_NETWORK = 'network has';
	S_NEIGHBOUR_LINE = '  %-28s %s  %12s blocks  %5d s';
	S_CAME = 'came ';
	S_CALLED = 'ours ';
	S_KNOWN_LINE = '  %-28s last seen %s';
	S_KNOWN = 'Nodes we have talked to: %d';
	S_HEARD = 'Nodes we have heard of: %d';
	S_NOBODY = 'No neighbours';
	S_POOL = 'Payments that wait for a block: %d, %d bytes';
	S_POOL_LINE = '  %s  %8d bytes  fee %s';
	S_WAITING = 'payments wait';
	S_MINING = 'mining';
	S_MINING_LINE = '%d threads, %s hashes a second';
	S_MINING_PAUSED = '%d threads, waiting: no neighbours yet or not all blocks are here';
	S_NOT_MINING = 'Not mining, "mine <address> [threads]" begins';
	S_USAGE_MINE = 'mine <address> [threads], mine off';
	S_NOT_ADDRESS = 'It is not an address of Soldo: %s';
	S_MINE_STARTED = 'Mining for %s, threads: %d';
	S_MINE_STOPPED = 'Mining is stopped';
	S_HELLO = 'Soldo New Generation Daemon';
	S_STARTS = '%s, starts';
	S_STATE = 'state';
	S_OFF = 'the network is off, "net" turns it on';
	S_MEETING = 'looking for other nodes';
	S_ADOPTING = 'taking the blocks of sldd, %d%%';
	S_CATCHING = 'catching up, %d%%, %s blocks are left';
	S_READY = 'up to date with the network';
	S_ALONE = 'no other node answers';
	S_VERSION = 'version';
	S_WORKS_FOR = 'works for';
	S_HASHRATE = 'hashrate';
	S_HASHRATE_LINE = '%s KH/s = %s H/s in the whole network';
	S_NEIGHBOURS_LINE = '%d: %d we have called, %d have come';
	S_FORK = 'fork';
	S_FORK_LINE = 'at the block %s, %s blocks are left, about %d days';
	S_FORK_PAST = 'at the block %s, the new rules work';
	S_OWN = 'found here';
	S_HEIGHT = 'height';
	S_TIME = 'time';
	S_DIFFICULTY = 'difficulty';
	S_COINS = 'all coins';
	S_USAGE_STAT = 'stat, or stat <height>, or stat <hash>';
	S_WAY = 'way';
	S_ALIVE = 'alive';
	S_NODE = 'node';
	S_ADDRESS = 'address';
	S_IN = 'in';
	S_OUT = 'out';
	S_SAME = 'the same chain';
	S_AHEAD = 'ahead by %s';
	S_BEHIND = 'behind by %s';
	S_GIVES = 'gives us blocks';
	S_STRANGER = 'not introduced yet';
	S_OTHER_TIP = 'another last block';
	S_HOW = 'Type a command at any time: help lists them, exit stops the node';
	S_HOW_OFFLINE = 'Type a command: help lists them, net starts the node';
	S_TIP = 'The chain: %s blocks, the last one is of %s';
	S_EMPTY = 'The chain in %s is empty yet';
	S_COMMANDS_THERE = 'The commands typed here go to that node';
	S_STOPPING = 'The node stops';
//----------------------------------------------------------------------------------------------------------------------
const
	KEY_FOLDER = 'folder';
	KEY_LISTEN = 'listen';
	CHAIN_NAME = 'chain.data';         // блоки sldd, и прежнего вида, и нового
	OWN_FOLDER = 'sldn';               // своё, если назвали папку sldd
	LONE_NAME = 'alone.txt';
	PORTION = 2048;                    // блоков за одно чтение
	PROGRESS_SECONDS = 15;
	PROMPT = '> ';
	HELP_WIDTH = 22;
	// Таблица соседей: заголовок и строки — по одной и той же мерке. «59 min 59 s» — самое длинное время
	CONNECTS_LINE = '  %-3s  %-11s  %-10s  ';
	CONNECTS_STATE = '%-19s  ';
	CONNECTS_END = '%-16s  %s';
	LIST_COUNT = 20;
	LOG_DAYS = 30;                     // сколько дней хранить журнал, если в настройках не сказано
	CHECKPOINTS_NAME = 'checkpoints.txt';
	OPTION_RINGS = 'rings=';
	OPTION_WORKS = 'works=';
	OPTION_FROM = 'from=';
//----------------------------------------------------------------------------------------------------------------------
	HELP =
		'The node'#13#10+
		'  stat                  what it is busy with, the chain, the network and mining; status is the same'#13#10+
		'  connects              the neighbours: who has come and who has been called, how many blocks they have'#13#10+
		'  peers                 the same and all the nodes we know of'#13#10+
		'  pool                  the payments that wait for a block'#13#10+
		'  mine <address> [n]    mine for this address in n threads; start_mining is the same'#13#10+
		'  mine off              stop it; stop_mining is the same'#13#10+
		'  net, net off          turn the network on and off'#13#10+
		'  rollback <count>      take the last blocks off; the neighbours send them again'#13#10+
		'  adopt [to]            take the blocks of sldd without any network; a new node does it by itself'#13#10+
		'  version               what program it is'#13#10+
		'  exit                  stop the node'#13#10+
		''#13#10+
		'The chain'#13#10+
		'  last                  the last block'#13#10+
		'  <height>              a block; block <height> is the same'#13#10+
		'  next, prev            the neighbours of that block'#13#10+
		'  tx <number>           a payment of that block, 0 is the one of the miner'#13#10+
		'  tx <height> <number>  a payment of another block'#13#10+
		'  list <from> [count]   a line for each block'#13#10+
		'  find <hash>           a block or a payment'#13#10+
		'  coin <sum> <number>   in what block a coin was made'#13#10+
		'  stat <height>         the network as it was at that block; a hash will do too'#13#10+
		'  info                  the chain as a whole'#13#10+
		''#13#10+
		'Checks'#13#10+
		'  checkpoints           compare the blocks with the checkpoints, takes a second'#13#10+
		'  checkpoints write     put them and newer ones into a file for other nodes'#13#10+
		'  rules [to]            check every block from the first one, takes about ten minutes'#13#10+
		'  rules [to] rings=N    the same with every N-th ring signature; rings=1 is all of them and many hours'#13#10+
		'  rules works=N from=H  the same with the work of every N-th block, from the height H on'#13#10+
		'  work <N> [from] [to]  only the work of every N-th block'#13#10+
		''#13#10+
		'As arguments of the program'#13#10+
		'  sldn                  the node with this prompt'#13#10+
		'  sldn offline          only the prompt, without the network'#13#10+
		'  sldn run              the node without a prompt'#13#10+
		'  sldn service install  the node as a Windows service'#13#10+
		'  sldn <command>        ask the node that works already, as a service too: [rpc] listen= must be there'#13#10+
		'  --config-file <file>  other settings, together with any of these: so one computer keeps several nodes';
//----------------------------------------------------------------------------------------------------------------------
var
	Closing: TRTLCriticalSection;      // узел закрывает кто-то один, см. шапку. Живёт до самого конца: поток Windows может ждать её и тогда, когда главный уже выходит
	Shown: TzNodeConsole;              // чьё сейчас окно
//----------------------------------------------------------------------------------------------------------------------
constructor TzNodeConsole.Create(_Settings: TzSettings);
begin
	inherited Create;
	FSettings:=_Settings;
	FWork:=TzWork.Create;
	FScreen:=TCriticalSection.Create;
end;
//----------------------------------------------------------------------------------------------------------------------
destructor TzNodeConsole.Destroy;
begin
	EnterCriticalSection(Closing);
	try
		if Shown=Self then Shown:=nil;
		CloseNet;
	finally
		LeaveCriticalSection(Closing);
	end;
	FNode.Free;
	FStore.Free;
	FWork.Free;
	FOld.Free;
	FLog.Free;
	FScreen.Free;
	inherited;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzNodeConsole.IsTest: Boolean;
begin
	Result:=FSettings.Flag(FSettings.NET, 'testnet');
end;
//----------------------------------------------------------------------------------------------------------------------
// Раньше, чем прочитан первый блок: от этого зависят правила
procedure TzNodeConsole.ChooseNetwork;
begin
	if FIsNetworkKnown then Exit;
	FIsNetworkKnown:=True;
	if not IsTest then Exit;
	UseTestNetwork;
	ForgetCheckpoints;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNodeConsole.PrintLine(_Line: string);
var
	time: string;
begin
	if Assigned(FOnLine)
	then
		begin
			FOnLine(_Line);
			Exit;
		end;
	if FLog<>nil
	then
		begin
			FLog.Write(_Line);
			time:=FormatDateTime('hh:nn:ss', Now);
		end
	else if FIsStarting then FEarly:=FEarly+[_Line];
	if FIsStarting then time:=FormatDateTime('hh:nn:ss', Now);
	FScreen.Enter;
	try
		if FIsAsking then ScreenClearLine;
		ScreenWrite(ScreenLine(time, _Line)+#13#10);
		if FIsAsking then Write(PROMPT);
		Flush(Output);
	finally
		FScreen.Leave;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// Ответ на команду: в окно, а спросили по HTTP — туда
procedure TzNodeConsole.Say(const _Text: string);
begin
	if FAnswer<>nil
	then
		begin
			FAnswer.Append(_Text);
			Exit;
		end;
	FScreen.Enter;
	try
		ScreenWrite(_Text);
	finally
		FScreen.Leave;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNodeConsole.SayLine(const _Text: string);
begin
	Say(_Text+#13#10);
end;
//----------------------------------------------------------------------------------------------------------------------
// Своей папкой называют ту, где цепочка уже лежит: это первое, что приходит в голову. Хозяин там sldd, и два набора файлов в одной папке только запутали бы. Поэтому блоки берём оттуда, а
// своё кладём внутрь, в отдельную папку. Если же там уже есть своя база — значит, так узел и жил, и трогать это нельзя
function TzNodeConsole.IsTheirFolder(const _Folder: string): Boolean;
begin
	Result:=(_Folder<>'') and TFile.Exists(TPath.Combine(_Folder, CHAIN_NAME)) and not TFile.Exists(TPath.Combine(_Folder, TzStore.BASE_NAME));
end;
//----------------------------------------------------------------------------------------------------------------------
function TzNodeConsole.NodeFolder: string;
begin
	Result:=FSettings.Text(FSettings.NODE, KEY_FOLDER);
	if IsTheirFolder(Result) then Result:=TPath.Combine(Result, OWN_FOLDER);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzNodeConsole.OldFolder: string;
var
	folder: string;
begin
	// у пробной сети цепочка своя, и чужая ей ни к чему
	if IsTest then Exit('');
	Result:=FSettings.Text(FSettings.CHAIN, KEY_FOLDER);
	if Result<>'' then Exit;
	folder:=FSettings.Text(FSettings.NODE, KEY_FOLDER);
	if IsTheirFolder(folder) then Result:=folder;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzNodeConsole.GetOld: TzChainFile;
var
	folder: string;
begin
	if FOld=nil
	then
		begin
			folder:=OldFolder;
			if folder='' then raise Exception.CreateFmt(S_NO_FOLDER, [FSettings.FileName, FSettings.CHAIN, KEY_FOLDER]);
			FOld:=TzChainFile.Create(folder);
		end;
	Result:=FOld;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzNodeConsole.GetNode: TzChain;
var
	folder: string;
begin
	if FNode=nil
	then
		begin
			ChooseNetwork;
			folder:=NodeFolder;
			if folder='' then raise Exception.CreateFmt(S_NO_NODE, [FSettings.FileName, FSettings.NODE, KEY_FOLDER]);
			if TFile.Exists(TPath.Combine(folder, CHECKPOINTS_NAME)) then LoadCheckpoints(TPath.Combine(folder, CHECKPOINTS_NAME));
			FStore:=TzStore.Create(folder, OldFolder, PrintLine);
			FNode:=TzChain.Create(FStore, PrintLine);
		end;
	Result:=FNode;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzNodeConsole.GetChain: TzBlockSource;
var
	folder: string;
begin
	folder:=NodeFolder;
	// в новой папке пока один первый блок, и показывать там нечего
	if (folder<>'') and TDirectory.Exists(folder) and (Node.Tail.Height>1) then Result:=FStore else Result:=Old;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzNodeConsole.Number(const _Text: string): UInt32;
var
	value: Int64;
begin
	if not TryStrToInt64(_Text, value) or (value<0) or (value>High(UInt32)) then raise Exception.CreateFmt(S_NOT_NUMBER, [_Text]);
	Result:=UInt32(value);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNodeConsole.ShowBlockAt(_Height: Int64);
begin
	if (_Height<0) or (_Height>=Chain.Count)
	then
		raise Exception.CreateFmt(S_NO_BLOCK, [NumberToStr(Chain.Count-1)]);
	FView:=TzBlockView.Load(Chain, UInt32(_Height));
	FHasView:=True;
	Say(ScreenTable(ShowBlock(FView, FWork)));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNodeConsole.ShowList(const _Words: TArray<string>);
var
	first, height: UInt32;
	count: Int64;
begin
	if Length(_Words)<2 then raise Exception.Create(S_USAGE_LIST);
	first:=Number(_Words[1]);
	count:=LIST_COUNT;
	if Length(_Words)>2 then count:=Number(_Words[2]);
	if first+count>Chain.Count then count:=Int64(Chain.Count)-first;
	if count<=0 then raise Exception.CreateFmt(S_NO_BLOCK, [NumberToStr(Chain.Count-1)]);
	SayLine(Toned(tnStep, ShowListHead));
	for height:=first to first+UInt32(count)-1 do SayLine(ShowListLine(TzBlockView.Load(Chain, height)));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNodeConsole.ShowTx(const _Words: TArray<string>);
begin
	case Length(_Words) of
		2: if not FHasView then raise Exception.Create(S_NOT_SHOWN_TX);
		3:
			begin
				if Number(_Words[1])>=Chain.Count then raise Exception.CreateFmt(S_NO_BLOCK, [NumberToStr(Chain.Count-1)]);
				FView:=TzBlockView.Load(Chain, Number(_Words[1]));
				FHasView:=True;
			end;
	else
		raise Exception.Create(S_USAGE_TX);
	end;
	Say(ScreenTable(ShowTransaction(FView, Integer(Number(_Words[High(_Words)])))));
	// Номера монет кольца мало что говорят. Своя база знает, откуда каждая
	if FStore<>nil then Say(ShowRings(FView, Integer(Number(_Words[High(_Words)])), FStore.Book));
end;
//----------------------------------------------------------------------------------------------------------------------
// ПРОВЕРКИ
//----------------------------------------------------------------------------------------------------------------------
function TzNodeConsole.CheckCheckpoints: Boolean;
var
	point: TzCheckpoint;
	right, wrong: Integer;
	hash: TzHash;
begin
	right:=0;
	wrong:=0;
	for point in AllCheckpoints do
		begin
			if point.Height>=Chain.Count then Break;
			hash:=Chain.ReadBlock(point.Height).Block.Hash;
			if hash=point.Hash then Inc(right)
			else
				begin
					Inc(wrong);
					SayLine(Format(S_WRONG_CHECKPOINT, [NumberToStr(point.Height), hash.ToHex, point.Hash.ToHex]));
				end;
		end;
	SayLine(Format(S_CHECKPOINTS, [right+wrong, Length(AllCheckpoints), right, wrong]));
	Result:=wrong=0;
end;
//----------------------------------------------------------------------------------------------------------------------
// Точки для других узлов: у кого цепочка заведомо верная, тот и пишет. Второму узлу файл кладут в его папку
procedure TzNodeConsole.WriteCheckpoints;
var
	name: string;
	count: Integer;
begin
	Node;                                      // открыть
	name:=TPath.Combine(FStore.Folder, CHECKPOINTS_NAME);
	count:=SaveCheckpoints(name, FStore.Count,
		function(_Height: UInt32): TzHash
		begin
			Result:=FStore.BlockHash(_Height);
		end);
	SayLine(Format(S_CHECKPOINTS_WRITTEN, [count, name]));
end;
//----------------------------------------------------------------------------------------------------------------------
function TzNodeConsole.CheckRules(const _Words: TArray<string>): Boolean;
var
	report: TzReport;
	walk: TzWalk;
	watch: TStopwatch;
	last, first, height, count, ringStep, workStep, slowFrom: UInt32;
	word_: string;
	shown: Int64;
	data: Pointer;
	size: NativeInt;
	line: string;
begin
	last:=Old.Count;
	ringStep:=0;
	workStep:=0;
	slowFrom:=0;
	for word_ in Copy(_Words, 1) do
		if word_.StartsWith(OPTION_RINGS) then ringStep:=Number(word_.Substring(Length(OPTION_RINGS)))
		else if word_.StartsWith(OPTION_WORKS) then workStep:=Number(word_.Substring(Length(OPTION_WORKS)))
		else if word_.StartsWith(OPTION_FROM) then slowFrom:=Number(word_.Substring(Length(OPTION_FROM)))
		else if Number(word_)<last then last:=Number(word_)+1;
	// Работа на несколько минут. За компьютером в это время сидит человек, пусть всё остальное идёт вперёд нас
	SetPriorityClass(GetCurrentProcess, IDLE_PRIORITY_CLASS);
	walk:=nil;
	report:=TzReport.Create(
		procedure(_Line: string)
		begin
			SayLine('  '+_Line);
		end);
	try
		walk:=TzWalk.Create(report);
		walk.Judge.RingStep:=ringStep;
		walk.Judge.WorkStep:=workStep;
		walk.Judge.SlowFrom:=slowFrom;
		watch:=TStopwatch.StartNew;
		shown:=0;
		first:=0;
		while first<last do
			begin
				count:=last-first;
				if count>PORTION then count:=PORTION;
				Old.Load(first, count);
				for height:=first to first+count-1 do
					begin
						Old.Raw(height, data, size);
						walk.Take(data, size);
					end;
				Inc(first, count);
				if (watch.ElapsedMilliseconds-shown>=PROGRESS_SECONDS*1000) and (first<last)
				then
					begin
						shown:=watch.ElapsedMilliseconds;
						SayLine(Format(S_PROGRESS, [NumberToStr(first), NumberToStr(last), UInt64(first)*100 div last, shown div 1000]));
						Flush(Output);
					end;
			end;
		SayLine;
		SayLine(Format(S_CHECKED, [NumberToStr(last), watch.ElapsedMilliseconds div 1000]));
		SayLine(S_TRANSACTIONS+NumberToStr(walk.TxCount));
		SayLine(S_COINS_MADE+NumberToStr(walk.Book.CoinCount)+', of '+NumberToStr(walk.Book.AmountCount)+S_SUMS);
		SayLine(S_COINS_SPENT+NumberToStr(walk.Book.SpentCount));
		SayLine(S_FEES+MoneyToStr(walk.Fees)+' SLD');
		SayLine(S_MONEY+MoneyToStr(walk.Tail.Generated)+' SLD');
		SayLine(S_LAST_BLOCK+walk.Tail.Hash.ToHex);
		for line in report.ToLines do SayLine('  '+line);
		SayLine(S_RINGS+NumberToStr(walk.Judge.RingsChecked)+S_OF+NumberToStr(walk.Judge.RingCount));
		SayLine(S_WORKS+NumberToStr(walk.Judge.WorksChecked)+S_OF+NumberToStr(last-1));
		if report.BrokenCount=0 then SayLine(S_ALL_HOLD)
		else SayLine(S_BROKEN+NumberToStr(report.BrokenCount));
		Result:=report.BrokenCount=0;
	finally
		walk.Free;
		report.Free;
		SetPriorityClass(GetCurrentProcess, NORMAL_PRIORITY_CLASS);
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// Доказательство работы блока проверяется само по себе: нужны только он и сложность, а она — разность работ двух соседей, и её правильность
// проверяет rules. Поэтому начинать с первого блока незачем
function TzNodeConsole.CheckWork(const _Words: TArray<string>): Boolean;
var
	step, first, last: UInt32;
	height, count, wrong, all: UInt64;
	shown: Int64;
	watch: TStopwatch;
	view: TzBlockView;
	hash: TzHash;
begin
	if (Length(_Words)<2) or (Length(_Words)>4) then raise Exception.Create(S_USAGE_WORK);
	step:=Number(_Words[1]);
	if step=0 then raise Exception.Create(S_USAGE_WORK);
	first:=1;
	last:=Old.Count-1;
	if (Length(_Words)>2) and (Number(_Words[2])>0) then first:=Number(_Words[2]);
	if (Length(_Words)>3) and (Number(_Words[3])<last) then last:=Number(_Words[3]);
	if first>last then raise Exception.CreateFmt(S_NO_BLOCK, [NumberToStr(Old.Count-1)]);
	SetPriorityClass(GetCurrentProcess, IDLE_PRIORITY_CLASS);
	try
		all:=(last-first) div step+1;
		count:=0;
		wrong:=0;
		shown:=0;
		watch:=TStopwatch.StartNew;
		height:=first;
		while height<=last do
			begin
				view:=TzBlockView.Load(Old, UInt32(height));
				if not FWork.IsDone(view.Stored.Block, view.Difficulty, hash)
				then
					begin
						Inc(wrong);
						SayLine(Format(S_NO_WORK, [NumberToStr(height), hash.ToHex]));
					end;
				Inc(count);
				Inc(height, step);
				if watch.ElapsedMilliseconds-shown>=PROGRESS_SECONDS*1000
				then
					begin
						shown:=watch.ElapsedMilliseconds;
						SayLine(Format(S_WORK_PROGRESS, [NumberToStr(count), NumberToStr(all), shown div 1000]));
						Flush(Output);
					end;
			end;
		SayLine(Format(S_WORK_DONE, [NumberToStr(count), watch.ElapsedMilliseconds div 1000, NumberToStr(wrong)]));
		Result:=wrong=0;
	finally
		SetPriorityClass(GetCurrentProcess, NORMAL_PRIORITY_CLASS);
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// СВОЯ ЦЕПОЧКА
//----------------------------------------------------------------------------------------------------------------------
// Строка таблицы — того же вида, что у soldo.show
procedure TzNodeConsole.Row(const _Name, _Value: string);
begin
	Say(ScreenTable('  '+_Name.PadRight(14)+_Value+#13#10));
end;
//----------------------------------------------------------------------------------------------------------------------
function SpanToText(_Seconds: Int64): string;
begin
	if _Seconds>=86400 then Result:=Format('%d d %d h', [_Seconds div 86400, _Seconds div 3600 mod 24])
	else if _Seconds>=3600 then Result:=Format('%d h %d min', [_Seconds div 3600, _Seconds div 60 mod 60])
	else if _Seconds>=60 then Result:=Format('%d min %d s', [_Seconds div 60, _Seconds mod 60])
	else Result:=Format('%d s', [_Seconds]);
end;
//----------------------------------------------------------------------------------------------------------------------
// Сложность — сколько попыток в среднем стоит блок, а блок выходит раз в BlockSeconds
function HashrateToText(const _View: TzBlockView): string;
var
	speed: UInt64;
begin
	speed:=_View.Difficulty div BlockSeconds(_View.Stored.Height);
	Result:=Format(S_HASHRATE_LINE, [FormatFloat('0.00', speed/1000, TFormatSettings.Invariant), NumberToStr(speed)]);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzNodeConsole.StageToText: string;
var
	here, there: UInt64;
begin
	if FNet=nil then Exit(Toned(tnWarning, S_OFF));
	here:=FNode.Tail.Height;
	there:=FNet.Node.Sync.CountInNetwork;
	if there<here then there:=here;
	case FNet.Node.Stage of
		sgMeeting: Result:=Toned(tnWarning, S_MEETING);
		sgAdopting: Result:=Toned(tnWarning, Format(S_ADOPTING, [FStore.Old.Position*100 div FStore.Old.Limit]));
		sgCatchingUp: Result:=Toned(tnWarning, Format(S_CATCHING, [here*100 div there, NumberToStr(there-here)]));
		sgReady: Result:=Toned(tnGood, S_READY);
	else
		Result:=Toned(tnError, S_ALONE);
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// Без слов — всё об узле сейчас; с высотой или хешем — какой была сеть на этом блоке
procedure TzNodeConsole.ShowStat(const _Words: TArray<string>);
var
	height: UInt32;
	hash: TzHash;
	view: TzBlockView;
begin
	Node;
	if Length(_Words)=1
	then
		begin
			ShowStatus;
			Exit;
		end;
	if Length(_Words)>2 then raise Exception.Create(S_USAGE_STAT);
	if Length(_Words[1])=64
	then
		begin
			if not TzHash.TryFromHex(_Words[1], hash) or not FNode.Store.FindBlock(hash, height) then raise Exception.Create(S_NOT_FOUND);
		end
	else height:=Number(_Words[1]);
	if height>=FNode.Store.Count then raise Exception.CreateFmt(S_NO_BLOCK, [NumberToStr(FNode.Store.Count-1)]);
	view:=TzBlockView.Load(FNode.Store, height);
	Row(S_HEIGHT, NumberToStr(height));
	Row(S_TIME, TimeToText(view.Stored.Block.Time));
	Row(S_DIFFICULTY, NumberToStr(view.Difficulty));
	Row(S_HASHRATE, HashrateToText(view));
	Row(S_COINS, MoneyToStr(view.Stored.Generated)+' SLD');
end;
//----------------------------------------------------------------------------------------------------------------------
// Кто сейчас на проводе. Адрес — последним: длина у него бывает от девяти знаков до сорока семи
procedure TzNodeConsole.ShowConnects;
var
	n: TzNeighbour;
	way, state: string;
	tone, stateTone: TzTone;
	here: UInt64;
begin
	if FNet=nil then raise Exception.Create(S_NET_OFF);
	SayLine(Toned(tnStep, Format(CONNECTS_LINE+CONNECTS_STATE+CONNECTS_END, [S_WAY, S_ALIVE, S_HEIGHT, S_STATE, S_NODE, S_ADDRESS])));
	here:=FNode.Tail.Height;
	for n in FNet.Node.Neighbours do
		begin
			// позвонили проверить адрес и сейчас простимся
			if n.IsGone or (n.Aim<>aimTalk) then Continue;
			if n.IsGuest
			then
				begin
					way:=S_IN;
					tone:=tnIn;
				end
			else
				begin
					way:=S_OUT;
					tone:=tnOut;
				end;
			stateTone:=tone;                   // цвет тот же, пока с соседом всё обычно
			if not n.IsIntroduced
			then
				begin
					state:=S_STRANGER;
					stateTone:=tnQuiet;
				end
			else if n=FNet.Node.Sync.Leader
			then
				begin
					state:=S_GIVES;
					stateTone:=tnWarning;
				end
			else if n.Tip.Top=FNode.Tail.Hash then state:=S_SAME
			else
				begin
					if n.Tip.Count>here then state:=Format(S_AHEAD, [NumberToStr(n.Tip.Count-here)])
					else if n.Tip.Count<here then state:=Format(S_BEHIND, [NumberToStr(here-n.Tip.Count)])
					else state:=S_OTHER_TIP;
					stateTone:=tnWarning;
				end;
			SayLine(Toned(tone, Format(CONNECTS_LINE, [way, SpanToText((GetTickCount64-n.Opened) div 1000), NumberToStr(n.Tip.Count)]))+Toned(stateTone, Format(CONNECTS_STATE, [state]))
				+Toned(tone, Format(CONNECTS_END, [IntToHex(n.Id, 16), n.Address.ToString])));
		end;
	if FNet.Node.Neighbours.Count=0 then SayLine(Toned(tnWarning, S_NOBODY));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNodeConsole.ShowStatus;
var
	text: string;
	last: TzBlockView;
	n: TzNeighbour;
	guests: Integer;
begin
	Row(S_STATE, StageToText);
	text:=ShowChain(FNode.Store);
	last:=TzBlockView.Load(FNode.Store, FNode.Store.Count-1);
	Say(ScreenTable(text));
	Row(S_HASHRATE, HashrateToText(last));
	if not IsTest
	then
		if last.Stored.Height<ForkHeight
		then
			Row(S_FORK, Format(S_FORK_LINE, [NumberToStr(ForkHeight), NumberToStr(ForkHeight-last.Stored.Height), (UInt64(ForkHeight)-last.Stored.Height)*BlockSeconds(last.Stored.Height) div 86400]))
		else Row(S_FORK, Format(S_FORK_PAST, [NumberToStr(ForkHeight)]));
	Row(S_BRANCHES, IntToStr(FNode.BranchCount));
	if FNet=nil then Exit;
	guests:=0;
	for n in FNet.Node.Neighbours do
		if n.IsIntroduced and not n.IsGone and n.IsGuest then Inc(guests);
	Row(S_NEIGHBOURS, Format(S_NEIGHBOURS_LINE, [FNet.Node.FriendCount, FNet.Node.FriendCount-guests, guests]));
	Row(S_IN_NETWORK, NumberToStr(FNet.Node.Sync.CountInNetwork));
	Row(S_WAITING, IntToStr(FNet.Node.Pool.Count));
	if FNet.Miner<>nil
	then
		begin
			if FNet.Miner.IsPaused then Row(S_MINING, Format(S_MINING_PAUSED, [FNet.Miner.ThreadCount]))
			else Row(S_MINING, Format(S_MINING_LINE, [FNet.Miner.ThreadCount, FormatFloat('0.0', FNet.Miner.Speed, TFormatSettings.Invariant)]));
		end;
	if (FNet.Miner<>nil) or (FNet.Node.OwnBlocks>0) then Row(S_OWN, IntToStr(FNet.Node.OwnBlocks));
	Row(S_WORKS_FOR, SpanToText(SecondsBetween(Now, FStarted)));
	Row(S_VERSION, Title);
end;
//----------------------------------------------------------------------------------------------------------------------
// СЕТЬ
//----------------------------------------------------------------------------------------------------------------------
procedure TzNodeConsole.SwitchNet(const _Words: TArray<string>);
begin
	if (Length(_Words)>1) and SameText(_Words[1], 'off')
	then
		begin
			if FNet=nil then raise Exception.Create(S_NET_OFF);
			CloseNet;
			Exit;
		end;
	if FNet<>nil
	then
		begin
			FNet.InNode(ShowPeers);
			Exit;
		end;
	OpenNet;
end;
//----------------------------------------------------------------------------------------------------------------------
// Дверь — первой: за ней могут ждать ответа узла. Потом сеть: её поток держит цепочку
procedure TzNodeConsole.CloseNet;
begin
	if FNet<>nil then PrintLine(Told(tnStep, 'node', S_STOPPING));
	FreeAndNil(FHttp);
	FreeAndNil(FRpc);
	FreeAndNil(FHost);
	if FNet=nil then Exit;
	FreeAndNil(FNet);
	if not FNode.Store.IsSpoiled then FNode.Store.Commit;
end;
//----------------------------------------------------------------------------------------------------------------------
// Узлов на компьютере бывает несколько, и первым делом видно, чьи это настройки. Опечатка в имени — тоже: сама она себя не выдаст
procedure TzNodeConsole.PrintSettings;
var
	name: string;
begin
	if FSettings.Conf<>'' then PrintLine(Told(tnStep, 'node', Format(S_SETTINGS_TAKEN, [FSettings.FileName, FSettings.Conf])))
	else if FSettings.IsNew then PrintLine(Told(tnWarning, 'node', Format(S_SETTINGS_MADE, [FSettings.FileName])))
	else PrintLine(Told(tnStep, 'node', Format(S_SETTINGS, [FSettings.FileName])));
	if FSettings.Left<>nil then PrintLine(Told(tnWarning, 'node', Format(S_SETTINGS_LEFT, [string.Join(', ', FSettings.Left)])));
	for name in FSettings.Unknown do PrintLine(Told(tnWarning, 'node', Format(S_UNKNOWN_SETTING, [name])));
	name:=FSettings.Text(FSettings.NODE, KEY_FOLDER);
	if IsTheirFolder(name) then PrintLine(Told(tnStep, 'chain', Format(S_THEIR_FOLDER, [name, NodeFolder])));
end;
//----------------------------------------------------------------------------------------------------------------------
function TzNodeConsole.NewLog(_IsEcho: Boolean): TzNodeLog;
begin
	Result:=TzNodeLog.Create(TPath.Combine(NodeFolder, 'log'), _IsEcho, StrToIntDef(FSettings.Text(FSettings.LOG, 'days'), LOG_DAYS));
end;
//----------------------------------------------------------------------------------------------------------------------
// Где кончается наша цепочка: первое, что хочется знать, когда узел включён
procedure TzNodeConsole.ShowTip;
begin
	// один только первый блок, он записан в самой программе
	if FNode.Tail.Height<=1 then PrintLine(Told(tnStep, 'chain', Format(S_EMPTY, [FStore.Folder])))
	else PrintLine(Told(tnGood, 'chain', Format(S_TIP, [NumberToStr(FNode.Tail.Height), TimeToText(TzBlockView.Load(FStore, FStore.Count-1).Stored.Block.Time)])));
end;
//----------------------------------------------------------------------------------------------------------------------
// Одно число — порт для всех. Пробной сети чужие ни к чему, пока их не назвали
function TzNodeConsole.ListenAt: TArray<TzPeerAddress>;
begin
	Result:=FSettings.Addresses(FSettings.NET, KEY_LISTEN, not IsTest);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzNodeConsole.Gates: TArray<TzGatePort>;
var
	gates_: TArray<TzGatePort>;

	procedure Add(const _Addresses: TArray<TzPeerAddress>; _IsForWallets: Boolean);
	var
		address: TzPeerAddress;
		gate: TzGatePort;
		isKnown: Boolean;
	begin
		for address in _Addresses do
			begin
				if address.IsLoopback then Continue;
				isKnown:=False;
				for gate in gates_ do isKnown:=isKnown or (gate.Number=address.Port);
				if isKnown then Continue;      // 0.0.0.0 и [::] — одна дверь
				gate.Number:=address.Port;
				gate.IsLeftToHands:=_IsForWallets;
				gates_:=gates_+[gate];
			end;
	end;

begin
	gates_:=nil;
	if not FSettings.Flag(FSettings.NET, 'nofirewall')
	then
		begin
			Add(ListenAt, False);
			Add(FSettings.Addresses(FSettings.RPC, KEY_LISTEN), True);
		end;
	Result:=gates_;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNodeConsole.OpenNet;
var
	started, line: string;
	setup: TzNodeSetup;
	listen_: TArray<TzPeerAddress>;
	names: TArray<TArray<string>>;
	name, outside: string;
	port: Integer;
	address: TzPeerAddress;
begin
	FStarted:=Now;
	started:=Told(tnStep, 'node', Format(S_STARTS, [Title]));
	FEarly:=nil;
	if Assigned(FOnLine) then PrintLine(started)
	else if FLog<>nil then FLog.Write(started)
	else FEarly:=[started];                    // в окне это уже в первой строке
	FIsStarting:=True;
	try
		PrintSettings;
		Node;                                  // открыть
		if (FLog=nil) and not Assigned(FOnLine) then FLog:=NewLog(False);
	finally
		FIsStarting:=False;
	end;
	for line in FEarly do FLog.Write(line);
	FEarly:=nil;
	ShowTip;
	setup:=TzNodeSetup.Usual;
	listen_:=ListenAt;
	SetLength(names, 3);
	names[0]:=FSettings.Places(FSettings.NET, 'friends', setup.Friends);
	names[1]:=FSettings.Places(FSettings.NET, 'only', setup.Only);
	names[2]:=FSettings.Places(FSettings.NET, 'seeds', setup.Seeds);
	setup.IsOnly:=(setup.Only<>nil) or (names[1]<>nil);
	if not IsTest then
		for name in SEED_NODES do names[2]:=names[2]+[name];
	setup.LoneFile:=TPath.Combine(FStore.Folder, LONE_NAME);
	if listen_<>nil then setup.Port:=listen_[0].Port;
	outside:=FSettings.Text(FSettings.NET, 'outside');
	if (outside<>'') and (not TryStrToInt(outside, port) or (port<1) or (port>65535)) then raise Exception.CreateFmt(S_WRONG_PORT, [FSettings.FileName, FSettings.NET, outside]);
	if outside<>'' then setup.Port:=port;
	if FSettings.Flag(FSettings.NET, 'hide') then setup.Port:=0;
	if IsTest then PrintLine(Told(tnWarning, 'net', S_NET_TEST));
	if listen_=nil then PrintLine(Told(tnWarning, 'net', S_NET_DEAF));
	// раньше, чем откроется первый сокет: иначе Windows успеет показать своё окно
	OpenGates(Gates, PrintLine);
	FNet:=TzNet.Create(FNode, setup, listen_, FStore.Folder, PrintLine, names);
	for address in listen_ do PrintLine(Told(tnGood, 'net', Format(S_NET_LISTENS, [address.ToString])));
	FNet.OnTrouble:=
		procedure
		begin
			try
				FStore.Commit;                     // сам и скажет, что случилось
			except
				on e: Exception do FTrouble:=e.Message;
			end;
			PrintLine(Told(tnError, 'node', FTrouble));
			StopSoon(3);
		end;
	OpenDoor;
	StartMining;
end;
//----------------------------------------------------------------------------------------------------------------------
// Ответы кошелькам, если в ini сказано, где их ждать
procedure TzNodeConsole.OpenDoor;
var
	setup: TzHttpSetup;
	address: TzPeerAddress;
begin
	setup:=Default(TzHttpSetup);
	setup.Listen:=FSettings.Addresses(FSettings.RPC, KEY_LISTEN);
	if setup.Listen=nil then Exit;
	setup.User:=FSettings.Text(FSettings.RPC, 'user');
	setup.Password:=FSettings.Text(FSettings.RPC, 'password');
	setup.Origin:=FSettings.Text(FSettings.RPC, 'origin');
	FHost:=THost.Create;
	FHost.Console:=Self;
	FRpc:=TzRpc.Create(FNet.Node, FHost, FSettings.Flag(FSettings.RPC, 'public'));
	FHttp:=TzHttp.Create(setup,
		function(const _Path: string; const _Body: TBytes): TzRpcReply
		var
			reply: TzRpcReply;
			path: string;
			body: TBytes;
		begin
			path:=_Path;
			body:=_Body;
			FNet.InNode(
				procedure
				begin
					reply:=FRpc.Answer(path, body);
				end);
			Result:=reply;
		end);
	for address in setup.Listen do PrintLine(Told(tnGood, 'wallet', Format(S_RPC_LISTENS, [address.ToString])));
end;
//----------------------------------------------------------------------------------------------------------------------
function TzNodeConsole.THost.StartMining(const _Address: TzAddress; _Threads: Integer): Boolean;
begin
	Result:=Console.FNet.Miner=nil;
	if Result then Console.FNet.StartMining(_Address, _Threads);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNodeConsole.THost.StopMining;
begin
	Console.FNet.StopMining;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNodeConsole.THost.StopAll;
begin
	Console.StopSoon(0);
end;
//----------------------------------------------------------------------------------------------------------------------
// Мы сейчас в потоке узла, а ждать его конца он сам не может: закончит другой поток, и чуть позже, чтобы ответ успел уйти
procedure TzNodeConsole.StopSoon(_Code: Integer);
begin
	TThread.CreateAnonymousThread(
		procedure
		begin
			Sleep(300);
			if Assigned(FOnStop) then FOnStop()
			else
				begin
					EnterCriticalSection(Closing);  // и не отпускаем: дальше закрываем только мы
					if Shown<>nil then CloseNet;
					ExitProcess(_Code);        // главный поток ждёт команды с клавиатуры, и разбудить его нечем
				end;
		end).Start;
end;
//----------------------------------------------------------------------------------------------------------------------
// Адрес в ini — добывать, как только включится сеть
procedure TzNodeConsole.StartMining;
var
	address: string;
	threads: Integer;
begin
	address:=FSettings.Text(FSettings.MINE, 'address');
	threads:=StrToIntDef(FSettings.Text(FSettings.MINE, 'threads'), 1);
	if address='' then Exit;
	FNet.InNode(
		procedure
		begin
			SwitchMining(['mine', address, IntToStr(threads)]);
		end);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNodeConsole.SwitchMining(const _Words: TArray<string>);
var
	address: TzAddress;
	threads: UInt32;
begin
	if FNet=nil then raise Exception.Create(S_NET_OFF);
	if (Length(_Words)=1) and (FNet.Miner=nil) then raise Exception.Create(S_NOT_MINING);
	if Length(_Words)=1
	then
		begin
			ShowStatus;
			Exit;
		end;
	if SameText(_Words[1], 'off')
	then
		begin
			if FNet.Miner<>nil then PrintLine(Told(tnStep, 'mine', S_MINE_STOPPED));
			FNet.StopMining;
			Exit;
		end;
	if not TzAddress.TryParse(_Words[1], address) then raise Exception.CreateFmt(S_NOT_ADDRESS, [_Words[1]]);
	threads:=1;
	if Length(_Words)>2 then threads:=Number(_Words[2]);
	if (Length(_Words)>3) or (threads=0) or (threads>256) then raise Exception.Create(S_USAGE_MINE);
	FNet.StartMining(address, Integer(threads));
	PrintLine(Told(tnGood, 'mine', Format(S_MINE_STARTED, [address.ToString, threads])));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNodeConsole.ShowPool;
var
	item: TzWaiting;
begin
	if FNet=nil then raise Exception.Create(S_NET_OFF);
	SayLine(Format(S_POOL, [FNet.Node.Pool.Count, FNet.Node.Pool.Bytes]));
	for item in FNet.Node.Pool.All do SayLine(Format(S_POOL_LINE, [item.Hash.ToHex, item.Size, MoneyToStr(item.Fee)]));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNodeConsole.ShowPeers;
var
	n: TzNeighbour;
	peer: TzPeer;
	from, seen: string;
begin
	if FNet=nil then raise Exception.Create(S_NET_OFF);
	if FNet.Node.FriendCount=0 then SayLine(S_NOBODY);
	for n in FNet.Node.Neighbours do
		begin
			if not n.IsIntroduced or n.IsGone then Continue;
			if n.IsGuest then from:=S_CAME else from:=S_CALLED;
			SayLine(Format(S_NEIGHBOUR_LINE, [n.Address.ToString, from, NumberToStr(n.Tip.Count), (GetTickCount64-n.Opened) div 1000]));
		end;
	SayLine(Format(S_KNOWN, [Length(FNet.Node.Book.Known)]));
	for peer in FNet.Node.Book.Known do
		begin
			seen:=TimeToText(peer.Seen);
			SayLine(Format(S_KNOWN_LINE, [peer.Address.ToString, seen]));
		end;
	SayLine(Format(S_HEARD, [Length(FNet.Node.Book.Heard)]));
	for peer in FNet.Node.Book.Heard do SayLine('  '+peer.Address.ToString);
end;
//----------------------------------------------------------------------------------------------------------------------
// Отдать узлу блоки старой цепочки по одному, как отдавали бы соседи. Прервать можно в любой миг: следующий раз продолжит с того же места
// То же, что узел делает сам при первом запуске, но без сети и, если сказано, не до конца
procedure TzNodeConsole.Adopt(const _Words: TArray<string>);
var
	adoption: TzAdoption;
	last: UInt32;
begin
	if Node.Store.Old=nil then raise Exception.CreateFmt(S_NO_FOLDER, [FSettings.FileName, FSettings.CHAIN, KEY_FOLDER]);
	last:=High(UInt32);
	if Length(_Words)>1 then last:=Number(_Words[1]);
	SetPriorityClass(GetCurrentProcess, IDLE_PRIORITY_CLASS);
	adoption:=TzAdoption.Create(Node, PrintLine);
	try
		while (Node.Tail.Height<=last) and adoption.Step do adoption.TellProgress;
		Node.Store.Commit;
		ShowStatus;
	finally
		adoption.Free;
		SetPriorityClass(GetCurrentProcess, NORMAL_PRIORITY_CLASS);
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNodeConsole.TakeBack(const _Words: TArray<string>);
var
	count: UInt32;
begin
	if Length(_Words)<>2 then raise Exception.Create(S_USAGE_BACK);
	count:=Number(_Words[1]);
	// первый блок не снимается: без него это уже другая монета
	if count>=Node.Store.Count then raise Exception.CreateFmt(S_TOO_MANY, [NumberToStr(Node.Store.Count-1)]);
	Node.RollBack(Node.Store.Count-1-count);
	FHasView:=False;
	ShowStatus;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNodeConsole.ShowFound(const _Words: TArray<string>);
var
	hash: TzHash;
	height: UInt32;
	index: Integer;
begin
	if (Length(_Words)<>2) or not TzHash.TryFromHex(_Words[1], hash) then raise Exception.Create(S_USAGE_FIND);
	if Node.Store.FindBlock(hash, height) then ShowBlockAt(height)
	else if Node.Store.FindPayment(hash, height, index) then ShowTx(['tx', UIntToStr(height), IntToStr(index)])
	else raise Exception.Create(S_NOT_FOUND);
end;
//----------------------------------------------------------------------------------------------------------------------
// Сумма — как на экране: 1 или 0.01
procedure TzNodeConsole.ShowCoin(const _Words: TArray<string>);
var
	amount: UInt64;
	number_, height: UInt32;
begin
	if (Length(_Words)<>3) or not TryStrToMoney(_Words[1], amount) then raise Exception.Create(S_USAGE_COIN);
	number_:=Number(_Words[2].Replace('#', ''));
	if not Node.Store.Book.FindHeight(amount, number_, height) then raise Exception.CreateFmt(S_NO_COIN, [MoneyToStr(amount), number_]);
	SayLine(Format(S_COIN, [MoneyToStr(amount), number_, NumberToStr(height)]));
end;
//----------------------------------------------------------------------------------------------------------------------
// КОМАНДЫ
//----------------------------------------------------------------------------------------------------------------------
// Пока сеть включена, цепочка принадлежит потоку узла, и команды выполняет он. Долгим проверкам старой цепочки она не нужна, они идут здесь
function TzNodeConsole.Execute(const _Words: TArray<string>): Boolean;
var
	command: string;
	isRight: Boolean;
begin
	command:=LowerCase(_Words[0]);
	if (FNet=nil) or (command='net') or (command='rules') or (command='work') then Exit(ExecuteAnywhere(_Words));
	if command='adopt' then raise Exception.Create(S_NET_IS_ON);
	isRight:=True;
	FNet.InNode(
		procedure
		begin
			isRight:=ExecuteAnywhere(_Words);
		end);
	Result:=isRight;
end;
//----------------------------------------------------------------------------------------------------------------------
// False — проверка нашла расхождение
function TzNodeConsole.ExecuteAnywhere(const _Words: TArray<string>): Boolean;
var
	command: string;
	height: Int64;
begin
	Result:=True;
	command:=LowerCase(_Words[0]);
	if command='info' then Say(ScreenTable(ShowChain(Chain)))
	else if command='block'
	then
		begin
			if Length(_Words)<>2 then raise Exception.Create(S_USAGE_BLOCK);
			ShowBlockAt(Number(_Words[1]));
		end
	else if (Length(_Words)=1) and TryStrToInt64(command, height) then ShowBlockAt(height)
	else if (command='next') and FHasView then ShowBlockAt(Int64(FView.Stored.Height)+1)
	else if (command='prev') and FHasView then ShowBlockAt(Int64(FView.Stored.Height)-1)
	else if command='last' then ShowBlockAt(Int64(Chain.Count)-1)
	else if (command='next') or (command='prev') then raise Exception.Create(S_NOT_SHOWN)
	else if command='tx' then ShowTx(_Words)
	else if command='list' then ShowList(_Words)
	else if (command='checkpoints') and (Length(_Words)>1) and SameText(_Words[1], 'write') then WriteCheckpoints
	else if command='checkpoints' then Result:=CheckCheckpoints
	else if command='rules' then Result:=CheckRules(_Words)
	else if command='work' then Result:=CheckWork(_Words)
	else if command='adopt' then Adopt(_Words)
	else if (command='stat') or (command='status') then ShowStat(_Words)
	else if command='connects' then ShowConnects
	else if command='version' then SayLine(Title)
	// как это называется у sldd
	else if command='start_mining' then SwitchMining(['mine']+Copy(_Words, 1))
	else if command='stop_mining' then SwitchMining(['mine', 'off'])
	else if command='rollback' then TakeBack(_Words)
	else if command='find' then ShowFound(_Words)
	else if command='coin' then ShowCoin(_Words)
	else if command='net' then SwitchNet(_Words)
	else if command='peers' then ShowPeers
	else if command='pool' then ShowPool
	else if command='mine' then SwitchMining(_Words)
	else if (command='help') or (command='?') then Say(ScreenTable(HELP+#13#10, HELP_WIDTH, tnPlain))
	else raise Exception.CreateFmt(S_UNKNOWN, [command]);
end;
//----------------------------------------------------------------------------------------------------------------------
// УЖЕ РАБОТАЮЩИЙ УЗЕЛ
//----------------------------------------------------------------------------------------------------------------------
// Узел работает службой или в другом окне и держит свою папку, поэтому вторая копия программы открыть её не может. Тогда она спрашивает его самого — через дверь для кошельков. Цепочку
// при этом читает и меняет по-прежнему он один. Долгих проверок так не просят: пока узел занят ответом, он ни с кем больше не говорит.
function TzNodeConsole.IsForRunning(const _Words: TArray<string>): Boolean;
const
	GOOD: array[0..20] of string = ('stat', 'connects', 'version', 'start_mining', 'stop_mining', 'info', 'block', 'last', 'next', 'prev', 'tx', 'list', 'find', 'coin', 'status', 'peers', 'pool', 'mine', 'rollback', 'checkpoints', 'help');
var
	word_: string;
	height: Int64;
begin
	Result:=(Length(_Words)=1) and TryStrToInt64(_Words[0], height);
	for word_ in GOOD do Result:=Result or SameText(word_, _Words[0]);
end;
//----------------------------------------------------------------------------------------------------------------------
// В потоке узла: ответ собирается целиком и уходит спросившему
function TzNodeConsole.THost.Command(const _Line: string; out _Text: string): Integer;
var
	words: TArray<string>;
	answer: TStringBuilder;
begin
	answer:=TStringBuilder.Create;
	try
		words:=_Line.Split([' ', #9], TStringSplitOptions.ExcludeEmpty);
		if (words=nil) or not Console.IsForRunning(words)
		then
			begin
				_Text:=S_NOT_FOR_RUNNING+#13#10;
				Exit(2);
			end;
		Console.FAnswer:=answer;
		try
			if Console.ExecuteAnywhere(words) then Result:=0 else Result:=1;
		except
			on e: Exception do
				begin
					Console.SayLine(Toned(tnError, e.Message));
					Result:=2;
				end;
		end;
		_Text:=answer.ToString;
	finally
		Console.FAnswer:=nil;
		answer.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzNodeConsole.AskRunning(const _Words: TArray<string>; const _Why: string): Integer;
const
	LIMIT_MS = 60000;
var
	places: TArray<TzPeerAddress>;
	ask, answer: TzJson;
	text: string;
begin
	Result:=2;
	places:=FSettings.Addresses(FSettings.RPC, KEY_LISTEN);
	if (places=nil) or not IsForRunning(_Words)
	then
		begin
			SayLine(_Why);
			if places=nil then SayLine(Format(S_NO_DOOR, [FSettings.FileName])) else SayLine(S_NOT_FOR_RUNNING);
			Exit;
		end;
	// узел слушает всюду — значит, и здесь
	if places[0].IsNone then TzPeerAddress.TryParse('127.0.0.1:'+IntToStr(places[0].Port), places[0]);
	answer:=nil;
	ask:=TzJson.Create(jkDict);
	try
		ask.PutText('method', 'console');
		ask.Dict('params').PutText('line', string.Join(' ', _Words));
		if not AskNode(places[0], FSettings.Text(FSettings.RPC, 'user'), FSettings.Text(FSettings.RPC, 'password'), '/json_rpc', TEncoding.UTF8.GetString(ask.Write), LIMIT_MS, text)
		then
			begin
				SayLine(_Why);
				SayLine(Format(S_NO_ANSWER, [places[0].ToString, text]));
				Exit;
			end;
		answer:=TzJson.Parse(text);
		if answer.Has('error')
		then
			begin
				SayLine(answer.Find('error').GetText('message'));
				Exit;
			end;
		Say(answer.Find('result').GetText('text'));
		Result:=Integer(answer.Find('result').GetInt('code'));
	finally
		answer.Free;
		ask.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzNodeConsole.RunOnce(const _Words: TArray<string>): Integer;
var
	folder: string;
begin
	try
		// Папку держит другой узел — выяснить это раньше всего: ответить может только он
		folder:=NodeFolder;
		if (FNode=nil) and (folder<>'') and TDirectory.Exists(folder) and IsForRunning(_Words) then Node;
		if Execute(_Words) then Result:=0 else Result:=1;
		Flush(Output);
	except
		on e: EzTaken do Result:=AskRunning(_Words, e.Message);
		on e: Exception do
			begin
				SayLine(Toned(tnError, e.Message));
				Result:=2;
			end;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzNodeConsole.IsNetOn: Boolean;
begin
	Result:=FNet<>nil;
end;
//----------------------------------------------------------------------------------------------------------------------
// Ctrl+C, закрытое окно, конец сеанса. Windows зовёт это в отдельном потоке, а закрытому окну даёт пять секунд
function OnCtrl(_Kind: DWORD): BOOL; stdcall;
begin
	EnterCriticalSection(Closing);
	Result:=(Shown=nil) or Shown.IsNetOn;
	if not Result or (Shown=nil)
	then
		begin
			LeaveCriticalSection(Closing);    // закрывать нечего: или сети нет, или главный поток уже всё закрыл и выходит
			Exit;
		end;
	Shown.CloseNet;
	ExitProcess(0);
end;
//----------------------------------------------------------------------------------------------------------------------
// Не вышло — причина на экране, а приглашение остаётся: окно, которое исчезло само, ничего не объяснит
procedure TzNodeConsole.StartNode;
begin
	try
		OpenNet;
	except
		on e: EzTaken do
			begin
				PrintLine(Told(tnWarning, 'node', e.Message));
				if FSettings.Addresses(FSettings.RPC, KEY_LISTEN)=nil then PrintLine(Told(tnWarning, 'node', Format(S_NO_DOOR, [FSettings.FileName]))) else PrintLine(Told(tnStep, 'node', S_COMMANDS_THERE));
			end;
		on e: Exception do
			begin
				PrintLine(Told(tnError, 'node', e.Message));
				CloseNet;                      // сеть могла включиться наполовину: узлы есть, а двери для кошельков нет
			end;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNodeConsole.RunPrompt(_IsWithNet: Boolean);
var
	line: string;
	words: TArray<string>;
	isOver: Boolean;
begin
	Shown:=Self;
	SetConsoleCtrlHandler(@OnCtrl, True);
	SayLine(Toned(tnStep, Title+', '+S_HELLO));
	if _IsWithNet or IsNetOn then SayLine(Toned(tnQuiet, S_HOW)) else SayLine(Toned(tnQuiet, S_HOW_OFFLINE));
	SayLine;
	if _IsWithNet then StartNode
	else if not IsNetOn then PrintSettings;
	repeat
		FScreen.Enter;
		Writeln;
		Write(PROMPT);
		Flush(Output);
		FIsAsking:=True;
		FScreen.Leave;
		isOver:=Eof(Input);
		if not isOver then Readln(line);
		FScreen.Enter;
		FIsAsking:=False;
		FScreen.Leave;
		if isOver then Exit;
		words:=line.Split([' ', #9], TStringSplitOptions.ExcludeEmpty);
		if words=nil then Continue;
		if SameText(words[0], 'exit') or SameText(words[0], 'quit') then Exit;
		RunOnce(words);
	until False;
end;
//----------------------------------------------------------------------------------------------------------------------
initialization
	InitializeCriticalSection(Closing);
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
