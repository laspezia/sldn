//----------------------------------------------------------------------------------------------------------------------
// sldn.console — команды программы: из командной строки или с приглашения
//----------------------------------------------------------------------------------------------------------------------
// Без аргументов программа ждёт команд, как консоль настоящего демона; с аргументами — выполняет одну и выходит. Команды и там, и там одни.
//----------------------------------------------------------------------------------------------------------------------
unit sldn.console;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils,
	soldo.chainfile,
	soldo.store,
	soldo.chain,
	soldo.work,
	soldo.show,
	soldo.peers,
	soldo.address,
	soldo.rpc,
	sldn.http,
	sldn.net;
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
		end;
	private
		FHost: THost;
		FRpc: TzRpc;                   // ответы
		FHttp: TzHttp;                 //	и дверь для них; nil — закрыта
		FOnStop: TProc;
		FOnLine: TProc<string>;
		FOld: TzChainFile;             // цепочка C++-узла
		FStore: TzStore;               // своя
		FNode: TzChain;
		FNet: TzNet;                   // nil — сеть выключена
		FIsNetworkKnown: Boolean;      // какая сеть, настоящая или пробная, уже решено
		FView: TzBlockView;            // последний показанный блок: next, prev и tx считают от него
		FHasView: Boolean;
		FWork: TzWork;
		function Setting(const _Section: string; const _Key: string = 'folder'): string;
		function Addresses(const _Key: string; const _Section: string = 'net'): TArray<TzPeerAddress>;
		procedure ChooseNetwork;
		function IsTest: Boolean;
		function GetOld: TzChainFile;
		function GetNode: TzChain;
		function GetChain: TzBlockSource;
		function Number(const _Text: string): UInt32;
		procedure ShowBlockAt(_Height: Int64);
		procedure ShowList(const _Words: TArray<string>);
		procedure ShowTx(const _Words: TArray<string>);
		procedure ShowFound(const _Words: TArray<string>);
		procedure ShowCoin(const _Words: TArray<string>);
		procedure ShowStatus;
		procedure ShowPeers;
		procedure ShowPool;
		procedure StartMining;
		procedure OpenDoor;
		procedure CloseNet;
		procedure SwitchMining(const _Words: TArray<string>);
		procedure SwitchNet(const _Words: TArray<string>);
		procedure PrintLine(_Line: string);
		function ExecuteAnywhere(const _Words: TArray<string>): Boolean;
		procedure Adopt(const _Words: TArray<string>);
		procedure TakeBack(const _Words: TArray<string>);
		function CheckCheckpoints: Boolean;
		function CheckRules(const _Words: TArray<string>): Boolean;
		function CheckWork(const _Words: TArray<string>): Boolean;
		function Execute(const _Words: TArray<string>): Boolean;
	public
		constructor Create;
		destructor Destroy; override;
		// код выхода программы: 0 — всё хорошо, 1 — проверка нашла расхождение, 2 — ошибка
		function RunOnce(const _Words: TArray<string>): Integer;
		procedure RunPrompt;
		function IsNetOn: Boolean;
		// Включить сеть и всё, что к ней написано в ini
		procedure OpenNet;
		// Программу попросили закончиться по HTTP. Не задано — выходим сами
		property OnStop: TProc read FOnStop write FOnStop;
		// Куда писать о происходящем; не задано — в окно
		property OnLine: TProc<string> read FOnLine write FOnLine;
		function NodeFolder: string;
		function OldFolder: string;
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
	System.Classes,
	System.IniFiles,
	System.IOUtils,
	System.Diagnostics,
	z.u.env,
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
	soldo.walk;
//----------------------------------------------------------------------------------------------------------------------
resourcestring
	S_NO_FOLDER = 'Where is the chain? Write the folder with chain.data into %s: [%s] %s=';
	S_NO_NODE = 'Where may this node keep its chain? Write an empty folder into %s: [%s] %s=';
	S_BRANCHES = 'branches';
	S_NOTHING_NEW = 'There is nothing new in the old chain, the last block here is %s';
	S_NOT_TAKEN = 'The block %s is not taken: %s';
	S_ADOPTED = 'Taken %s blocks in %d s, ring signatures checked %s, proofs %s';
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
	S_WRONG_ADDRESS = 'Expected an address with a port in [%s] %s=, not %s';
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
	S_MINE_STARTED = 'Mining for %s, %d threads';
	S_HELLO = 'sldn, a Soldo node being written in Delphi. It reads the chain, checks it, keeps its own and talks to the nodes of this computer only';
//----------------------------------------------------------------------------------------------------------------------
const
	INI_OLD = 'chain';                 // [chain] folder= — папка C++-узла, только чтение
	INI_NODE = 'node';                 // [node] folder= — своя
	INI_FOLDER = 'folder';
	INI_NET = 'net';                   // [net]: какая сеть и с кем соединяться
	INI_TEST = 'testnet';              // 1 — пробная сеть, своя цепочка и свои правила
	INI_LISTEN = 'listen';             // 127.0.0.1:33711
	INI_FRIENDS = 'friends';           // с кем соединиться сразу
	INI_ONLY = 'only';                 // только с этими и ни с кем больше
	INI_RPC = 'rpc';                   // [rpc] listen= — отвечать кошелькам; user=, password=, origin=, public=
	INI_MINE = 'mine';                 // [mine] address= — начать добывать вместе с сетью, threads=
	INI_ADDRESS = 'address';
	INI_THREADS = 'threads';
	LONE_NAME = 'alone.txt';
	PORTION = 2048;                    // блоков за одно чтение
	PROGRESS_SECONDS = 15;
	LIST_COUNT = 20;
	CHECKPOINTS_NAME = 'checkpoints.txt';
	OPTION_RINGS = 'rings=';
	OPTION_WORKS = 'works=';
	OPTION_FROM = 'from=';
//----------------------------------------------------------------------------------------------------------------------
	HELP =
		'  info                  the chain as a whole'#13#10+
		'  block <height>        one block; the height alone does the same'#13#10+
		'  next, prev, last      the neighbours of the block and the end of the chain'#13#10+
		'  tx <number>           a payment of the shown block, 0 is the one of the miner'#13#10+
		'  tx <height> <number>  a payment of another block'#13#10+
		'  list <from> [count]   a line for each block'#13#10+
		'  checkpoints           compare the blocks with the checkpoints, takes a second'#13#10+
		'  rules [to]            check every block from the first one, takes about ten minutes'#13#10+
		'  rules [to] rings=N    the same with the signature of every N-th ring; rings=1 is all of them and many hours'#13#10+
		'  rules [to] rings=N works=N from=H   and the work of every N-th block, both from the height H on'#13#10+
		'  work <step> [from] [to]   only the work, and only of every so many blocks: no need to begin with the first'#13#10+
		''#13#10+
		'  These need a folder of this node in the settings, [node] folder='#13#10+
		'  adopt [to]            take the blocks of the old chain one by one, as if from the network'#13#10+
		'  status                the chain of this node'#13#10+
		'  rollback <count>      take the last blocks off; adopt brings them back'#13#10+
		'  find <hash>           a block or a payment'#13#10+
		'  coin <sum> <number>   in what block a coin was made'#13#10+
		'  net, net off          talk to other nodes and stop it; [net] listen=, friends=, only=, testnet='#13#10+
		'  peers                 the neighbours and the nodes we know of'#13#10+
		'  pool                  the payments that wait for a block'#13#10+
		'  mine <address> [threads], mine off'#13#10+
		''#13#10+
		'  Only as arguments of the program: sldn run works without this prompt, sldn service install makes it a Windows service'#13#10+
		'  help, exit';
//----------------------------------------------------------------------------------------------------------------------
constructor TzNodeConsole.Create;
begin
	inherited;
	FWork:=TzWork.Create;
end;
//----------------------------------------------------------------------------------------------------------------------
destructor TzNodeConsole.Destroy;
begin
	CloseNet;
	FNode.Free;
	FStore.Free;
	FWork.Free;
	FOld.Free;
	inherited;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzNodeConsole.Setting(const _Section, _Key: string): string;
var
	ini: TIniFile;
begin
	ini:=TIniFile.Create(TzEnv.LocalIniFile);
	try
		Result:=ini.ReadString(_Section, _Key, '');
		// пустой ключ в готовом файле понятнее, чем описание, где и что написать
		if (Result='') and not ini.ValueExists(_Section, _Key)
		then
			try
				ini.WriteString(_Section, _Key, '');
			except
				on EIniFileException do ;      // у службы на это нет прав, да и не для неё подсказка
			end;
	finally
		ini.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzNodeConsole.IsTest: Boolean;
begin
	Result:=Setting(INI_NET, INI_TEST)='1';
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
function TzNodeConsole.Addresses(const _Key, _Section: string): TArray<TzPeerAddress>;
var
	text: string;
	address: TzPeerAddress;
begin
	Result:=nil;
	for text in Setting(_Section, _Key).Split([' ', ',', ';'], TStringSplitOptions.ExcludeEmpty) do
		begin
			if not TzPeerAddress.TryParse(text, address) then raise Exception.CreateFmt(S_WRONG_ADDRESS, [_Section, _Key, text]);
			Result:=Result+[address];
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNodeConsole.PrintLine(_Line: string);
begin
	if Assigned(FOnLine)
	then
		begin
			FOnLine(_Line);
			Exit;
		end;
	Writeln('  ', _Line);
	Flush(Output);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzNodeConsole.NodeFolder: string;
begin
	Result:=Setting(INI_NODE);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzNodeConsole.OldFolder: string;
begin
	if IsTest then Result:='' else Result:=Setting(INI_OLD);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzNodeConsole.GetOld: TzChainFile;
var
	folder: string;
begin
	if FOld=nil
	then
		begin
			folder:=Setting(INI_OLD);
			if folder='' then raise Exception.CreateFmt(S_NO_FOLDER, [TzEnv.LocalIniFile, INI_OLD, INI_FOLDER]);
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
			folder:=Setting(INI_NODE);
			if folder='' then raise Exception.CreateFmt(S_NO_NODE, [TzEnv.LocalIniFile, INI_NODE, INI_FOLDER]);
			if TFile.Exists(TPath.Combine(folder, CHECKPOINTS_NAME)) then LoadCheckpoints(TPath.Combine(folder, CHECKPOINTS_NAME));
			// у пробной сети цепочка своя, и старая ей ни к чему
			if IsTest then FStore:=TzStore.Create(folder, '', PrintLine) else FStore:=TzStore.Create(folder, Setting(INI_OLD), PrintLine);
			FNode:=TzChain.Create(FStore, PrintLine);
		end;
	Result:=FNode;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzNodeConsole.GetChain: TzBlockSource;
var
	folder: string;
begin
	folder:=Setting(INI_NODE);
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
	Write(ShowBlock(FView, FWork));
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
	Writeln(ShowListHead);
	for height:=first to first+UInt32(count)-1 do Writeln(ShowListLine(TzBlockView.Load(Chain, height)));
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
	Write(ShowTransaction(FView, Integer(Number(_Words[High(_Words)]))));
	// Номера монет кольца мало что говорят. Своя база знает, откуда каждая
	if FStore<>nil then Write(ShowRings(FView, Integer(Number(_Words[High(_Words)])), FStore.Book));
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
					Writeln(Format(S_WRONG_CHECKPOINT, [NumberToStr(point.Height), hash.ToHex, point.Hash.ToHex]));
				end;
		end;
	Writeln(Format(S_CHECKPOINTS, [right+wrong, Length(AllCheckpoints), right, wrong]));
	Result:=wrong=0;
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
			Writeln('  ', _Line);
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
						Writeln(Format(S_PROGRESS, [NumberToStr(first), NumberToStr(last), UInt64(first)*100 div last, shown div 1000]));
						Flush(Output);
					end;
			end;
		Writeln;
		Writeln(Format(S_CHECKED, [NumberToStr(last), watch.ElapsedMilliseconds div 1000]));
		Writeln(S_TRANSACTIONS, NumberToStr(walk.TxCount));
		Writeln(S_COINS_MADE, NumberToStr(walk.Book.CoinCount), ', of ', NumberToStr(walk.Book.AmountCount), S_SUMS);
		Writeln(S_COINS_SPENT, NumberToStr(walk.Book.SpentCount));
		Writeln(S_FEES, MoneyToStr(walk.Fees), ' SLD');
		Writeln(S_MONEY, MoneyToStr(walk.Tail.Generated), ' SLD');
		Writeln(S_LAST_BLOCK, walk.Tail.Hash.ToHex);
		for line in report.ToLines do Writeln('  ', line);
		Writeln(S_RINGS, NumberToStr(walk.Judge.RingsChecked), S_OF, NumberToStr(walk.Judge.RingCount));
		Writeln(S_WORKS, NumberToStr(walk.Judge.WorksChecked), S_OF, NumberToStr(last-1));
		if report.BrokenCount=0 then Writeln(S_ALL_HOLD)
		else Writeln(S_BROKEN, NumberToStr(report.BrokenCount));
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
						Writeln(Format(S_NO_WORK, [NumberToStr(height), hash.ToHex]));
					end;
				Inc(count);
				Inc(height, step);
				if watch.ElapsedMilliseconds-shown>=PROGRESS_SECONDS*1000
				then
					begin
						shown:=watch.ElapsedMilliseconds;
						Writeln(Format(S_WORK_PROGRESS, [NumberToStr(count), NumberToStr(all), shown div 1000]));
						Flush(Output);
					end;
			end;
		Writeln(Format(S_WORK_DONE, [NumberToStr(count), watch.ElapsedMilliseconds div 1000, NumberToStr(wrong)]));
		Result:=wrong=0;
	finally
		SetPriorityClass(GetCurrentProcess, NORMAL_PRIORITY_CLASS);
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// СВОЯ ЦЕПОЧКА
//----------------------------------------------------------------------------------------------------------------------
procedure TzNodeConsole.ShowStatus;
begin
	Write(ShowChain(FNode.Store));
	Writeln('  ', S_BRANCHES.PadRight(14), FNode.BranchCount);
	if FNet=nil then Exit;
	Writeln('  ', S_NEIGHBOURS.PadRight(14), FNet.Node.FriendCount);
	Writeln('  ', S_IN_NETWORK.PadRight(14), NumberToStr(FNet.Node.Sync.CountInNetwork));
	Writeln('  ', S_WAITING.PadRight(14), FNet.Node.Pool.Count);
	if FNet.Miner=nil then Exit;
	if FNet.Miner.IsPaused then Writeln('  ', S_MINING.PadRight(14), Format(S_MINING_PAUSED, [FNet.Miner.ThreadCount]))
	else Writeln('  ', S_MINING.PadRight(14), Format(S_MINING_LINE, [FNet.Miner.ThreadCount, FormatFloat('0.0', FNet.Miner.Speed, TFormatSettings.Invariant)]));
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
	FreeAndNil(FHttp);
	FreeAndNil(FRpc);
	FreeAndNil(FHost);
	if FNet=nil then Exit;
	FreeAndNil(FNet);
	FNode.Store.Commit;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNodeConsole.OpenNet;
var
	setup: TzNodeSetup;
	listen: TArray<TzPeerAddress>;
	address: TzPeerAddress;
begin
	Node;                                      // открыть
	setup:=TzNodeSetup.Usual;
	listen:=Addresses(INI_LISTEN);
	setup.Friends:=Addresses(INI_FRIENDS);
	setup.Only:=Addresses(INI_ONLY);
	setup.LoneFile:=TPath.Combine(FStore.Folder, LONE_NAME);
	if listen<>nil then setup.Port:=listen[0].Port;
	if IsTest then PrintLine(S_NET_TEST);
	for address in listen do PrintLine(Format(S_NET_LISTENS, [address.ToString]));
	if listen=nil then PrintLine(S_NET_DEAF);
	FNet:=TzNet.Create(FNode, setup, listen, FStore.Folder, PrintLine);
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
	setup.Listen:=Addresses(INI_LISTEN, INI_RPC);
	if setup.Listen=nil then Exit;
	for address in setup.Listen do TzNet.CheckAllowed(address);
	setup.User:=Setting(INI_RPC, 'user');
	setup.Password:=Setting(INI_RPC, 'password');
	setup.Origin:=Setting(INI_RPC, 'origin');
	FHost:=THost.Create;
	FHost.Console:=Self;
	FRpc:=TzRpc.Create(FNet.Node, FHost, Setting(INI_RPC, 'public')='1');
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
	for address in setup.Listen do PrintLine(Format(S_RPC_LISTENS, [address.ToString]));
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
// Мы сейчас в потоке узла, а ждать его конца он сам не может: закончит другой поток, и чуть позже, чтобы ответ успел уйти
procedure TzNodeConsole.THost.StopAll;
var
	console_: TzNodeConsole;
begin
	console_:=Console;
	TThread.CreateAnonymousThread(
		procedure
		begin
			Sleep(300);
			if Assigned(console_.OnStop) then console_.OnStop()
			else
				begin
					console_.CloseNet;
					ExitProcess(0);        // главный поток ждёт команды с клавиатуры, и разбудить его нечем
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
	address:=Setting(INI_MINE, INI_ADDRESS);
	threads:=StrToIntDef(Setting(INI_MINE, INI_THREADS), 1);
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
			FNet.StopMining;
			Exit;
		end;
	if not TzAddress.TryParse(_Words[1], address) then raise Exception.CreateFmt(S_NOT_ADDRESS, [_Words[1]]);
	threads:=1;
	if Length(_Words)>2 then threads:=Number(_Words[2]);
	if (Length(_Words)>3) or (threads=0) or (threads>256) then raise Exception.Create(S_USAGE_MINE);
	FNet.StartMining(address, Integer(threads));
	PrintLine(Format(S_MINE_STARTED, [address.ToString, threads]));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNodeConsole.ShowPool;
var
	item: TzWaiting;
begin
	if FNet=nil then raise Exception.Create(S_NET_OFF);
	Writeln(Format(S_POOL, [FNet.Node.Pool.Count, FNet.Node.Pool.Bytes]));
	for item in FNet.Node.Pool.All do Writeln(Format(S_POOL_LINE, [item.Hash.ToHex, item.Size, MoneyToStr(item.Fee)]));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNodeConsole.ShowPeers;
var
	n: TzNeighbour;
	peer: TzPeer;
	from, seen: string;
begin
	if FNet=nil then raise Exception.Create(S_NET_OFF);
	if FNet.Node.FriendCount=0 then Writeln(S_NOBODY);
	for n in FNet.Node.Neighbours do
		begin
			if not n.IsIntroduced or n.IsGone then Continue;
			if n.IsGuest then from:=S_CAME else from:=S_CALLED;
			Writeln(Format(S_NEIGHBOUR_LINE, [n.Address.ToString, from, NumberToStr(n.Tip.Count), (GetTickCount64-n.Opened) div 1000]));
		end;
	Writeln(Format(S_KNOWN, [Length(FNet.Node.Book.Known)]));
	for peer in FNet.Node.Book.Known do
		begin
			seen:=TimeToText(peer.Seen);
			Writeln(Format(S_KNOWN_LINE, [peer.Address.ToString, seen]));
		end;
	Writeln(Format(S_HEARD, [Length(FNet.Node.Book.Heard)]));
	for peer in FNet.Node.Book.Heard do Writeln('  ', peer.Address.ToString);
end;
//----------------------------------------------------------------------------------------------------------------------
// Отдать узлу блоки старой цепочки по одному, как отдавали бы соседи. Прервать можно в любой миг: следующий раз продолжит с того же места
procedure TzNodeConsole.Adopt(const _Words: TArray<string>);
var
	source: TzChainFile;
	stored: TzStoredBlock;
	txs: TArray<TzTx>;
	first, last, height: UInt32;
	i: Integer;
	watch: TStopwatch;
	shown: Int64;
begin
	source:=Node.Store.Old;
	if source=nil then raise Exception.CreateFmt(S_NO_FOLDER, [TzEnv.LocalIniFile, INI_OLD, INI_FOLDER]);
	last:=source.Count;
	if (Length(_Words)>1) and (Number(_Words[1])<last) then last:=Number(_Words[1])+1;
	first:=Node.Store.Count;
	if first>=last
	then
		begin
			Writeln(Format(S_NOTHING_NEW, [NumberToStr(first-1)]));
			Exit;
		end;
	SetPriorityClass(GetCurrentProcess, IDLE_PRIORITY_CLASS);
	Node.Store.Hurry(True);
	try
		watch:=TStopwatch.StartNew;
		shown:=0;
		for height:=first to last-1 do
			begin
				// подряд — кусками; те же куски потом берёт хранилище, когда ищет, нет ли такого блока в старом файле
				if not source.IsLoaded(height)
				then
					if last-height<PORTION then source.Load(height, last-height) else source.Load(height, PORTION);
				stored:=source.ReadLoaded(height);
				SetLength(txs, High(stored.Txs));
				for i:=0 to High(txs) do txs[i]:=stored.Txs[i+1].Tx;
				if Node.Take(stored.Block, txs)<>vdAdded
				then
					raise Exception.CreateFmt(S_NOT_TAKEN, [NumberToStr(height), Node.Reason]);
				if watch.ElapsedMilliseconds-shown>=PROGRESS_SECONDS*1000
				then
					begin
						shown:=watch.ElapsedMilliseconds;
						Writeln(Format(S_PROGRESS, [NumberToStr(height+1), NumberToStr(last), UInt64(height+1)*100 div last, shown div 1000]));
						Flush(Output);
					end;
			end;
		Node.Store.Commit;
		Writeln(Format(S_ADOPTED, [NumberToStr(last-first), watch.ElapsedMilliseconds div 1000, NumberToStr(Node.Judge.RingsChecked), NumberToStr(Node.Judge.WorksChecked)]));
		ShowStatus;
	finally
		Node.Store.Hurry(False);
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
	Writeln(Format(S_COIN, [MoneyToStr(amount), number_, NumberToStr(height)]));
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
	if command='info' then Write(ShowChain(Chain))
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
	else if command='checkpoints' then Result:=CheckCheckpoints
	else if command='rules' then Result:=CheckRules(_Words)
	else if command='work' then Result:=CheckWork(_Words)
	else if command='adopt' then Adopt(_Words)
	else if command='status'
	then
		begin
			Node;                                  // открыть
			ShowStatus;
		end
	else if command='rollback' then TakeBack(_Words)
	else if command='find' then ShowFound(_Words)
	else if command='coin' then ShowCoin(_Words)
	else if command='net' then SwitchNet(_Words)
	else if command='peers' then ShowPeers
	else if command='pool' then ShowPool
	else if command='mine' then SwitchMining(_Words)
	else if (command='help') or (command='?') then Writeln(HELP)
	else raise Exception.CreateFmt(S_UNKNOWN, [command]);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzNodeConsole.RunOnce(const _Words: TArray<string>): Integer;
begin
	try
		if Execute(_Words) then Result:=0 else Result:=1;
		Flush(Output);
	except
		on e: Exception do
			begin
				Writeln(e.Message);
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
procedure TzNodeConsole.RunPrompt;
var
	line: string;
	words: TArray<string>;
begin
	Writeln(S_HELLO);
	Writeln(HELP);
	repeat
		Writeln;
		Write('> ');
		if Eof(Input) then Exit;
		Readln(line);
		words:=line.Split([' ', #9], TStringSplitOptions.ExcludeEmpty);
		if words=nil then Continue;
		if SameText(words[0], 'exit') or SameText(words[0], 'quit') then Exit;
		RunOnce(words);
	until False;
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
