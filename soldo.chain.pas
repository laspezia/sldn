//----------------------------------------------------------------------------------------------------------------------
// soldo.chain — цепочка: принять блок, выбрать ветку, вернуться назад
//----------------------------------------------------------------------------------------------------------------------
// Блок приходит, и возможны четыре ответа на вопрос «куда его»:
//
//	к концу нашей цепочки		обычное дело: осудить (soldo.judge) и записать (soldo.store);
//	в сторону					его предыдущий — не последний наш, но мы его знаем. Значит, два майнера нашли блок почти разом, и сеть на время
//								разошлась. Блок кладётся в ветки;
//	неизвестно куда				предыдущего мы не знаем: пропустили что-то или отстали. Спросить соседей — дело сети;
//	никуда						такой уже есть или он негоден.
//
// ВЕТКИ. Верна та, за которой больше работы. Пока ветка слабее, она лежит в памяти. Обогнала — узел снимает свои блоки до развилки и ставит её.
// Полный суд над блоками ветки — только тут: до этого проверить можно вид, время и работу, а кто что тратил, видно лишь тогда, когда книга монет
// дошла до развилки. Хоть один блок ветки негоден — возвращается всё как было.
//
// ПРЕДЕЛЫ. Ветку, отошедшую глубже 18 блоков (с перехода — 12) или ниже контрольной точки, узел не берёт, сколько бы за ней ни было работы: столько же ждёт
// созревания награда, и столько же получатель ждёт, пока платёж станет окончательным.
//
// СТРАННОСТЬ ДО ПЕРЕХОДА. Ветка, где нет хоть одного нашего платежа, — отказ, даже если работы за ней больше. Задумано против тех, кто платит и
// отыгрывает назад, а выходит, что узлы, видевшие платёж, и не видевшие его расходятся навсегда. С блока 14 500 000 этого правила нет.
//----------------------------------------------------------------------------------------------------------------------
unit soldo.chain;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils,
	System.Generics.Collections,
	soldo.tone,
	soldo.hash,
	soldo.tx,
	soldo.block,
	soldo.tail,
	soldo.judge,
	soldo.chainfile,
	soldo.store;
//----------------------------------------------------------------------------------------------------------------------
type
	TzVerdict = (
		vdAdded,                       // стал последним в нашей цепочке
		vdSwitched,                    // и ради него узел перешёл на другую ветку
		vdBranch,                      // лежит в ветке
		vdKnown,                       // такой уже есть
		vdOrphan,                      // предыдущий неизвестен
		vdRefused                      // негоден, почему — Reason
	);
//----------------------------------------------------------------------------------------------------------------------
	// Вина, на которой узел бросает блок
	EzRefused = class(Exception);
	// Блок, может быть, и верен, но он из ветки, на которую переходить поздно. Приславший не виноват
	EzOtherBranch = class(EzRefused);
//----------------------------------------------------------------------------------------------------------------------
	TzBranchBlock = class
	public
		Hash: TzHash;
		Height: UInt32;
		Work: UInt64;                  // всей цепочки, если идти по этой ветке
		Size: UInt64;
		Block: TzBlock;
		Txs: TArray<TzTx>;
	end;
//----------------------------------------------------------------------------------------------------------------------
	TzChain = class
	private const
		BRANCHES_KEPT = 1000;          // мёртвые ветки помнят столько блоков, потом забывают
	private
		FStore: TzStore;
		FJudge: TzJudge;
		FTail: TzTail;
		FBranches: TObjectDictionary<TzHash, TzBranchBlock>;
		FReason: string;
		FIsOtherBranch: Boolean;
		FIsOfOldRules: Boolean;
		FOnLog: TProc<string>;
		FClock: TFunc<UInt64>;
		FOnTaken, FOnReturned: TProc<TArray<TzTx>>;
		procedure Tell(const _Whom: TProc<TArray<TzTx>>; const _Txs: TArray<TzTx>);
		procedure Log(_Tone: TzTone; const _Text: string);
		procedure Refuse(const _Text: string);
		function Arrange(const _Block: TzBlock; const _Txs: TArray<TzTx>): TArray<TzTx>;
		procedure Append(const _Block: TzBlock; const _Txs: TArray<TzTx>);
		function TakeAside(const _Block: TzBlock; const _Txs: TArray<TzTx>; const _Hash: TzHash): TzVerdict;
		function BranchTo(const _Hash: TzHash; out _Root: UInt32; out _Branch: TArray<TzBranchBlock>): Boolean;
		procedure CheckAside(const _Block: TzBlock; const _Hash: TzHash; _Root: UInt32; const _Branch: TArray<TzBranchBlock>; _Fresh: TzBranchBlock);
		procedure SwitchTo(const _Branch: TArray<TzBranchBlock>; _IsCheckpoint: Boolean);
		procedure CheckPaymentsKept(const _Branch: TArray<TzBranchBlock>);
		procedure ForgetOldBranches;
		procedure FollowCheckpoints;
	public
		constructor Create(_Store: TzStore; const _OnLog: TProc<string> = nil);
		destructor Destroy; override;
		// Блок и его платежи, без платежа майнера; порядок любой
		function Take(const _Block: TzBlock; const _Txs: TArray<TzTx>): TzVerdict;
		// Оставить блоки до _Height включительно. Возвращает, сколько снято
		function RollBack(_Height: UInt32): UInt32;
		property Reason: string read FReason;
		property IsOtherBranch: Boolean read FIsOtherBranch;
		// Негодный блок сделан по правилам, которые были до перехода: прислала его старая программа
		property IsOfOldRules: Boolean read FIsOfOldRules;
		// Знаем ли мы такой блок — в главной цепочке или в ветках
		function Has(const _Hash: TzHash): Boolean;
		// Блок по хешу: из цепочки или из ветки
		function FindBlock(const _Hash: TzHash; out _Stored: TzStoredBlock; out _IsBranch: Boolean): Boolean;
		property Tail: TzTail read FTail;
		property Store: TzStore read FStore;
		property Judge: TzJudge read FJudge;
		function BranchCount: Integer;
		// Чем плох платёж, если бы он попал в следующий блок; пусто — годен
		function PaymentFault(const _Tx: TzTx; const _Hash: TzHash): string;
		// Середина размеров последних блоков, но не меньше бесплатного
		function MedianSize: UInt64;
		// Сложность следующего блока
		function NextWork: UInt64;
		// Платежи блока вошли в цепочку; вышли из неё или лежат в ветке. Слушает их очередь (soldo.pool). Во время перехода с ветки на ветку молчит и говорит в конце:
		// неудачный переход ничего не меняет
		property OnTaken: TProc<TArray<TzTx>> read FOnTaken write FOnTaken;
		property OnReturned: TProc<TArray<TzTx>> read FOnReturned write FOnReturned;
		// Который час. По умолчанию — часы компьютера; проверкам нужны свои
		property Clock: TFunc<UInt64> read FClock write FClock;
	end;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
{$O+}
{$Q-}
//----------------------------------------------------------------------------------------------------------------------
uses
	System.DateUtils,
	soldo.params,
	soldo.money,
	soldo.difficulty,
	soldo.checkpoints,
	soldo.rules;
//----------------------------------------------------------------------------------------------------------------------
constructor TzChain.Create(_Store: TzStore; const _OnLog: TProc<string>);
begin
	inherited Create;
	FStore:=_Store;
	FOnLog:=_OnLog;
	FClock:=
		function: UInt64
		begin
			Result:=UInt64(DateTimeToUnix(Now, False));
		end;
	FBranches:=TObjectDictionary<TzHash, TzBranchBlock>.Create([doOwnsValues]);
	FJudge:=TzJudge.Create(FStore.Book,
		procedure(const _Text, _Detail: string)
		begin
			if _Detail='' then Refuse(_Text) else Refuse(_Text+' ('+_Detail+')');
		end);
	FJudge.TrustedTo:=LastCheckpoint;
	FTail:=FStore.LoadTail(FStore.Count);
	if FStore.Count=0 then Append(GenesisBlock, nil)
	else if FStore.BlockHash(0)<>GenesisHash then raise Exception.Create('The base is of another coin or of the test network');
	FollowCheckpoints;
end;
//----------------------------------------------------------------------------------------------------------------------
destructor TzChain.Destroy;
begin
	FJudge.Free;
	FBranches.Free;
	inherited;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzChain.Log(_Tone: TzTone; const _Text: string);
begin
	if Assigned(FOnLog) then FOnLog(Told(_Tone, 'chain', _Text));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzChain.Refuse(const _Text: string);
begin
	raise EzRefused.Create(_Text);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzChain.BranchCount: Integer;
begin
	Result:=FBranches.Count;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzChain.Tell(const _Whom: TProc<TArray<TzTx>>; const _Txs: TArray<TzTx>);
begin
	if Assigned(_Whom) and (_Txs<>nil) then _Whom(_Txs);
end;
//----------------------------------------------------------------------------------------------------------------------
// Судья вносит потраченное в книгу, поэтому судим, как блок: поставить метку, осудить и всё вернуть
function TzChain.PaymentFault(const _Tx: TzTx; const _Hash: TzHash): string;
begin
	Result:='';
	FJudge.Now:=FClock();
	FStore.Mark;
	try
		FJudge.JudgePayment(FTail, _Tx, _Hash);
	except
		on e: EzRefused do Result:=e.Message;
		else
			begin
				FStore.Suspect(ExceptObject);
				FStore.Return;
				raise;
			end;
	end;
	FStore.Return;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzChain.MedianSize: UInt64;
begin
	Result:=MedianOf(FTail.Sizes.Values);
	if Result<FREE_BLOCK_SIZE then Result:=FREE_BLOCK_SIZE;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzChain.NextWork: UInt64;
begin
	Result:=NextDifficulty(FTail.Height, FTail.Times.Values, FTail.Works.Values);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzChain.Has(const _Hash: TzHash): Boolean;
var
	height: UInt32;
begin
	Result:=FBranches.ContainsKey(_Hash) or FStore.FindBlock(_Hash, height);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzChain.FindBlock(const _Hash: TzHash; out _Stored: TzStoredBlock; out _IsBranch: Boolean): Boolean;
var
	height: UInt32;
	item: TzBranchBlock;
	i: Integer;
begin
	_IsBranch:=FBranches.TryGetValue(_Hash, item);
	Result:=_IsBranch;
	if _IsBranch
	then
		begin
			_Stored:=Default(TzStoredBlock);
			_Stored.Block:=item.Block;
			_Stored.Height:=item.Height;
			_Stored.Size:=item.Size;
			_Stored.Work:=item.Work;
			SetLength(_Stored.Txs, Length(item.Txs)+1);
			_Stored.Txs[0].Tx:=item.Block.Miner;
			for i:=0 to High(item.Txs) do _Stored.Txs[i+1].Tx:=item.Txs[i];
		end
	else if FStore.FindBlock(_Hash, height)
	then
		begin
			_Stored:=FStore.ReadBlock(height);
			Result:=True;
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
// ПРИНЯТЬ БЛОК
//----------------------------------------------------------------------------------------------------------------------
function TzChain.Take(const _Block: TzBlock; const _Txs: TArray<TzTx>): TzVerdict;
var
	hash: TzHash;
	txs: TArray<TzTx>;
begin
	FReason:='';
	FIsOtherBranch:=False;
	FIsOfOldRules:=False;
	hash:=_Block.Hash;
	if Has(hash) then Exit(vdKnown);
	FJudge.Now:=FClock();
	try
		txs:=Arrange(_Block, _Txs);
		if _Block.Previous=FTail.Hash
		then
			begin
				Append(_Block, txs);
				Result:=vdAdded;
				Tell(FOnTaken, txs);
			end
		else Result:=TakeAside(_Block, txs, hash);
		FStore.CommitIfTime;
	except
		on e: EzRefused do
			begin
				FReason:=e.Message;
				FIsOtherBranch:=e is EzOtherBranch;
				FIsOfOldRules:=IsForked(_Block.Height) and (_Block.Major=OldBlockVersion(_Block.Height));
				Result:=vdRefused;
			end;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// Платежи — в том порядке, в каком их назвал блок. Недостающих и чужих быть не должно; один и тот же дважды — не беда
function TzChain.Arrange(const _Block: TzBlock; const _Txs: TArray<TzTx>): TArray<TzTx>;
var
	given: TDictionary<TzHash, Integer>;
	named: TzHashSet;
	i, place: Integer;
	hash: TzHash;
begin
	if (_Txs=nil) and (_Block.TxHashes=nil) then Exit(nil);
	given:=TDictionary<TzHash, Integer>.Create;
	named:=TzHashSet.Create;
	try
		for hash in _Block.TxHashes do named.Add(hash);
		for i:=0 to High(_Txs) do
			begin
				hash:=_Txs[i].Hash;
				if not named.Has(hash) then Refuse('a transaction does not belong to the block it came with');
				given.AddOrSetValue(hash, i);
			end;
		SetLength(Result, Length(_Block.TxHashes));
		for i:=0 to High(Result) do
			begin
				if not given.TryGetValue(_Block.TxHashes[i], place) then Refuse('some transactions of the block are missing');
				Result[i]:=_Txs[place];
			end;
	finally
		named.Free;
		given.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// К концу главной цепочки. Не прошёл — в хранилище не остаётся ничего, а наружу идёт EzRefused
procedure TzChain.Append(const _Block: TzBlock; const _Txs: TArray<TzTx>);
var
	facts: TzFacts;
	stored: TzStoredBlock;
	i: Integer;
begin
	FStore.Mark;
	try
		facts:=FJudge.Judge(FTail, _Block, _Txs);
		stored.Block:=_Block;
		stored.Height:=FTail.Height;
		stored.Size:=facts.Size;
		stored.Work:=facts.Work;
		stored.Generated:=facts.Generated;
		SetLength(stored.Txs, Length(_Txs)+1);
		stored.Txs[0].Tx:=_Block.Miner;
		for i:=0 to High(_Txs) do stored.Txs[i+1].Tx:=_Txs[i];
		for i:=0 to High(stored.Txs) do stored.Txs[i].Numbers:=facts.Numbers[i];
		FStore.Push(stored, facts.Hash);
	except
		FStore.Suspect(ExceptObject);
		FStore.Return;
		raise;
	end;
	FStore.Keep;
	FTail.Push(facts.Hash, _Block.Time, facts.Size, facts.Work, facts.Generated);
	ForgetOldBranches;
end;
//----------------------------------------------------------------------------------------------------------------------
// ВЕТКИ
//----------------------------------------------------------------------------------------------------------------------
// Дорога от развилки до блока _Hash. _Root — высота последнего общего блока. False — дорога теряется: начала мы не знаем
function TzChain.BranchTo(const _Hash: TzHash; out _Root: UInt32; out _Branch: TArray<TzBranchBlock>): Boolean;
var
	parent: TzHash;
	item: TzBranchBlock;
begin
	_Branch:=nil;
	parent:=_Hash;
	while FBranches.TryGetValue(parent, item) do
		begin
			_Branch:=[item]+_Branch;
			parent:=item.Block.Previous;
		end;
	Result:=FStore.FindBlock(parent, _Root);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzChain.TakeAside(const _Block: TzBlock; const _Txs: TArray<TzTx>; const _Hash: TzHash): TzVerdict;
var
	root: UInt32;
	branch: TArray<TzBranchBlock>;
	fresh: TzBranchBlock;
	declared: UInt32;
	reason: string;
	i: Integer;
	isCheckpoint: Boolean;
begin
	// Дешёвое — раньше всего. Высоту блок называет сам, и сначала верим ей: у блока из далёкого прошлого и разбираться не в чем
	declared:=_Block.Height;
	if declared=0 then Refuse('the transaction of the miner has wrong inputs');
	if UInt64(declared)+MaturityAt(FTail.Height)<FTail.Height then raise EzOtherBranch.Create('the branch is too deep');
	// Tail.Height — высота блока, которого ещё нет. Точка на ней не пройдена, и с чужой ветки узел обязан иметь возможность уйти
	if (FTail.Height>0) and (CheckpointBelow(FTail.Height-1)>=declared) then raise EzOtherBranch.Create('the branch goes below a checkpoint');
	FJudge.CheckVersion(_Block, declared);
	fresh:=TzBranchBlock.Create;
	try
		fresh.Hash:=_Hash;
		fresh.Block:=_Block;
		fresh.Txs:=_Txs;
		fresh.Size:=_Block.Miner.Size;
		for i:=0 to High(_Txs) do
			begin
				reason:=TxFault(_Txs[i]);
				if reason<>'' then Refuse(reason);
				Inc(fresh.Size, _Txs[i].Size);
			end;
		if fresh.Size>MaxBlockSize(declared) then Refuse('the block is too big');
		if not BranchTo(_Block.Previous, root, branch)
		then
			begin
				fresh.Free;
				Exit(vdOrphan);
			end;
		CheckAside(_Block, _Hash, root, branch, fresh);
	except
		fresh.Free;
		raise;
	end;
	FBranches.Add(_Hash, fresh);

	isCheckpoint:=HasCheckpoint(fresh.Height);
	if not isCheckpoint and (fresh.Work<=FTail.Work)
	then
		begin
			Log(tnBranch, Format('A block of a branch, height %s of %s, work %s against %s', [NumberToStr(fresh.Height), NumberToStr(FTail.Height-1), NumberToStr(fresh.Work), NumberToStr(FTail.Work)]));
			Tell(FOnReturned, _Txs);
			Exit(vdBranch);
		end;
	SwitchTo(branch+[fresh], isCheckpoint);
	Result:=vdSwitched;
end;
//----------------------------------------------------------------------------------------------------------------------
// Что можно проверить, не трогая главной цепочки: время, сложность и работу. Заполняет высоту и работу блока
procedure TzChain.CheckAside(const _Block: TzBlock; const _Hash: TzHash; _Root: UInt32; const _Branch: TArray<TzBranchBlock>; _Fresh: TzBranchBlock);
var
	tail: TzTail;
	item: TzBranchBlock;
	times: TArray<UInt64>;
	i, need: Integer;
	difficulty: UInt64;
begin
	tail:=FStore.LoadTail(_Root+1);
	// Правило о времени смотрит на все блоки ветки, сколько бы их ни было, и добирает до тридцати из главной цепочки. У главной цепочки иначе: там ровно
	// тридцать последних. Так вышло у первого узла, а ответить надо то же, что он
	times:=nil;
	for item in _Branch do times:=times+[item.Block.Time];
	need:=TIME_WINDOW-Length(times);
	i:=High(tail.Times.Values);
	while (need>0) and (i>=0) do
		begin
			times:=times+[tail.Times.Values[i]];
			Dec(i);
			Dec(need);
		end;
	if (Length(times)>=TIME_WINDOW) and (_Block.Time<MedianOf(times)) then Refuse('the time is before the middle of the last blocks');

	for item in _Branch do tail.Push(item.Hash, item.Block.Time, item.Size, item.Work, 0);
	_Fresh.Height:=tail.Height;
	if not IsCheckpointRight(tail.Height, _Hash) then Refuse('the block is not the one from the checkpoints');
	difficulty:=NextDifficulty(tail.Height, tail.Times.Values, tail.Works.Values);
	if difficulty=0 then Refuse('the difficulty does not fit');
	_Fresh.Work:=tail.Work+difficulty;
	FJudge.CheckWork(_Block, difficulty);
	// Теперь высота своя, а не названная блоком
	FJudge.CheckForm(_Block, tail.Height);
end;
//----------------------------------------------------------------------------------------------------------------------
// Правило, которого с перехода нет
procedure TzChain.CheckPaymentsKept(const _Branch: TArray<TzBranchBlock>);
var
	theirs: TzHashSet;
	item: TzBranchBlock;
	hash: TzHash;
	height: UInt32;
begin
	if IsForked(_Branch[High(_Branch)].Height) then Exit;
	theirs:=TzHashSet.Create;
	try
		for item in _Branch do
			for hash in item.Block.TxHashes do theirs.Add(hash);
		for height:=_Branch[0].Height to FTail.Height-1 do
			for hash in FStore.ReadBlock(height).Block.TxHashes do
				if not theirs.Has(hash) then raise EzOtherBranch.Create('the branch lacks our transaction '+hash.ToHex);
	finally
		theirs.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// За веткой больше работы. Снять свои блоки до развилки и поставить её; не вышло — вернуть всё как было
procedure TzChain.SwitchTo(const _Branch: TArray<TzBranchBlock>; _IsCheckpoint: Boolean);
var
	ours: TArray<TzStoredBlock>;
	before: TzTail;
	split: UInt32;
	i, k: Integer;
	txs, taken, returned: TArray<TzTx>;
	hashes: TArray<TzHash>;
begin
	split:=_Branch[0].Height;
	Log(tnBranch, Format('Another branch from the height %s has more work, going over to it: %d blocks for ours %d', [NumberToStr(split), Length(_Branch), FTail.Height-split]));
	CheckPaymentsKept(_Branch);

	hashes:=nil;
	for i:=0 to High(_Branch) do hashes:=hashes+[_Branch[i].Hash];
	before:=FTail;
	ours:=nil;
	i:=0;
	FStore.Mark;
	try
		while FStore.Count>split do ours:=[FStore.Pop]+ours;
		FTail:=FStore.LoadTail(split);
		while i<=High(_Branch) do
			begin
				Append(_Branch[i].Block, _Branch[i].Txs);
				Inc(i);
			end;
	except
		// Не только отказ: какой бы ни была ошибка, полпути — не место для остановки
		on e: Exception do
			begin
				FTail:=before;
				FStore.Suspect(e);
				FStore.Return;
				// негодный блок и всё, что на нём стоит
				for k:=i to High(hashes) do FBranches.Remove(hashes[k]);
				Log(tnError, 'The branch is refused: '+e.Message);
				raise;
			end;
	end;
	FStore.Keep;
	Log(tnGood, Format('The other branch is the main one now, %s blocks', [NumberToStr(FTail.Height)]));
	taken:=nil;
	for i:=0 to High(_Branch) do taken:=taken+_Branch[i].Txs;
	for i:=0 to High(hashes) do FBranches.Remove(hashes[i]);

	// Наши прежние блоки — теперь сами ветка: сеть ещё может к ней вернуться. Под контрольной точкой — уже не может
	returned:=nil;
	for i:=0 to High(ours) do
		begin
			SetLength(txs, High(ours[i].Txs));
			for k:=0 to High(txs) do txs[k]:=ours[i].Txs[k+1].Tx;
			returned:=returned+txs;
			if _IsCheckpoint then Continue;
			try
				TakeAside(ours[i].Block, Copy(txs), ours[i].Block.Hash);
			except
				// нижний уже мог оказаться слишком глубоко; тогда ветка мертва, и жалеть не о чем
				on EzRefused do ;
			end;
		end;
	// Сперва всё снятое — в очередь, потом из неё — то, что есть и на новой ветке
	Tell(FOnReturned, returned);
	Tell(FOnTaken, taken);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzChain.ForgetOldBranches;
var
	pair: TPair<TzHash, TzBranchBlock>;
begin
	if (FBranches.Count=0) or (FTail.Height mod 100<>0) then Exit;
	for pair in FBranches.ToArray do
		if UInt64(pair.Value.Height)+BRANCHES_KEPT<FTail.Height then FBranches.Remove(pair.Key);
end;
//----------------------------------------------------------------------------------------------------------------------
// НАЗАД
//----------------------------------------------------------------------------------------------------------------------
function TzChain.RollBack(_Height: UInt32): UInt32;
const
	RETURNED_BLOCKS = 100;                 // платежи скольких снятых блоков вернуть в очередь; если снимают тысячи, их вернёт сеть вместе с блоками
var
	stored: TzStoredBlock;
	returned: TArray<TzTx>;
	i: Integer;
begin
	Result:=0;
	returned:=nil;
	if FStore.Count<=_Height+1 then Exit;
	// ветки висели на блоках, которых сейчас не станет
	FBranches.Clear;
	while FStore.Count>_Height+1 do
		begin
			stored:=FStore.Pop;
			if Result<RETURNED_BLOCKS then
				for i:=1 to High(stored.Txs) do returned:=returned+[stored.Txs[i].Tx];
			Inc(Result);
			FStore.CommitIfTime;
		end;
	FStore.Commit;
	FTail:=FStore.LoadTail(FStore.Count);
	Tell(FOnReturned, returned);
	Log(tnWarning, Format('%u blocks have been taken off, the last one is %u', [Result, _Height]));
end;
//----------------------------------------------------------------------------------------------------------------------
// Точка могла появиться позже блока. Не сошлось — нас увели на чужую ветку, и сама она никуда не денется: блоки лежат глубже любого предела. Вернуться к
// последнему верному и просить остальное у сети
procedure TzChain.FollowCheckpoints;
var
	point: TzCheckpoint;
	good: UInt32;
begin
	good:=0;
	for point in AllCheckpoints do
		begin
			if point.Height>=FStore.Count then Exit;
			if FStore.BlockHash(point.Height)<>point.Hash
			then
				begin
					Log(tnWarning, Format('The block %u is not the one from the checkpoints, going back to %u', [point.Height, good]));
					RollBack(good);
					Exit;
				end;
			good:=point.Height;
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
