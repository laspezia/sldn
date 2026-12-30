//----------------------------------------------------------------------------------------------------------------------
// soldo.judge — суд над блоком: все правила по порядку
//----------------------------------------------------------------------------------------------------------------------
// Главный модуль узла. TzJudge.Judge — то, что случается с каждым новым блоком, по шагам:
//
//	1. продолжает ли он нашу цепочку	хеш предыдущего, контрольная точка
//	2. вид								версия, внешний блок, платёж майнера
//	3. время							не раньше середины последних тридцати и не из будущего
//	4. сложность						сколько работы с него спрашивать, и сделана ли она
//	5. платежи							каждый по отдельности, потом кольца, двойная трата и подписи; новые монеты — в книгу
//	6. деньги							взял ли майнер ровно положенное
//
// Прочесть блок и запомнить его — не дело судьи: читают soldo.block и soldo.tx, помнят soldo.tail и soldo.store.
//
// Судья не решает, что делать с виноватым, а только называет вину — вызывает OnFault. Узел (soldo.chain) на первой же вине бросает блок. Прогон старой
// цепочки (soldo.walk) записывает её и велит продолжать: там проверяют не блоки, а сами правила. Поэтому код у обоих один, и сойтись на
// 14 миллионах старых блоков — значит так же судить и новые.
//
// ДОВЕРИЕ. Два шага дороже всех остальных вместе: медленный хеш (6–10 мс на блок) и подписи (полторы мс на кольцо из десяти). До последней контрольной точки
// (TrustedTo) их не проверяют: её хеш уже ручается за всё, что ниже. Прогон, наоборот, умеет проверять их выборочно: RingStep, WorkStep.
//----------------------------------------------------------------------------------------------------------------------
unit soldo.judge;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils,
	soldo.hash,
	soldo.bytes,
	soldo.tx,
	soldo.block,
	soldo.coins,
	soldo.work,
	soldo.tail;
//----------------------------------------------------------------------------------------------------------------------
type
	// _Text — какое правило нарушено, _Detail — подробность, может быть пустой
	TzOnFault = reference to procedure(const _Text, _Detail: string);
//----------------------------------------------------------------------------------------------------------------------
	// Что судья насчитал. Всё это узел потом хранит рядом с блоком
	TzFacts = record
		Hash: TzHash;
		Size: UInt64;                  // байтов во всех платежах
		Fees: UInt64;
		Difficulty: UInt64;
		Work: UInt64;                  // цепочки вместе с этим блоком
		Generated: UInt64;             // всего монет вместе с этим блоком
		Numbers: TArray<TArray<UInt32>>; // номера новых монет: у платежа майнера, потом у остальных
	end;
//----------------------------------------------------------------------------------------------------------------------
	TzJudge = class
	private
		FBook: TzCoinBook;
		FProof: TzWork;
		FWriter: TzWriter;             // один на все блоки: память под него уже выделена
		FOnFault, FOnNote: TzOnFault;
		FTrustedTo: Int64;
		FRingStep, FWorkStep, FSlowFrom: UInt32;
		FNow: UInt64;
		FRingCount, FRingsChecked, FWorksChecked: UInt64;
		// то, о чём судят сейчас
		FTail: TzTail;
		FTime: UInt64;                 // который час для сроков
		procedure Fault(const _Text: string; const _Detail: string = '');
		procedure Note(const _Text: string; const _Detail: string = '');
		function IsTrusted: Boolean;
		procedure CheckLink(const _Block: TzBlock; const _Hash: TzHash);
		procedure CheckTime(const _Block: TzBlock);
		procedure CheckDifficulty(const _Block: TzBlock; var _Facts: TzFacts);
		procedure CheckTransactions(const _Block: TzBlock; const _Txs: TArray<TzTx>; var _Facts: TzFacts);
		procedure CheckTransaction(const _Tx: TzTx; const _Id: TzHash);
		procedure CheckCoin(const _Tx: TzTx; _Index: Integer; const _Id, _Message: TzHash);
		procedure CheckShared(const _Tx: TzTx; _Index: Integer; const _Id, _Message: TzHash);
		function AddCoins(const _Tx: TzTx): TArray<UInt32>;
		procedure CheckMoney(const _Block: TzBlock; var _Facts: TzFacts);
	public
		constructor Create(_Book: TzCoinBook; const _OnFault: TzOnFault; const _OnNote: TzOnFault = nil);
		destructor Destroy; override;
		// _Tail — конец цепочки перед блоком, _Txs — платежи блока без платежа майнера, в том же порядке. Новые монеты и образы попадают в книгу сразу, даже
		// если блок потом окажется негодным: вернуть книгу назад — дело того, кто её дал
		function Judge(const _Tail: TzTail; const _Block: TzBlock; const _Txs: TArray<TzTx>): TzFacts;
		procedure JudgePayment(const _Tail: TzTail; const _Tx: TzTx; const _Id: TzHash);
		// Шаги, которым книга не нужна. О блоке ветки судят сперва только по ним: книга описывает главную цепочку, а не её
		procedure CheckVersion(const _Block: TzBlock; _Height: UInt32);
		procedure CheckForm(const _Block: TzBlock; _Height: UInt32);
		procedure CheckWork(const _Block: TzBlock; _Difficulty: UInt64);
		// До этой высоты включительно за блок ручается контрольная точка. −1 — ни за какой
		property TrustedTo: Int64 read FTrustedTo write FTrustedTo;
		// Подпись каждого N-го кольца и работа каждого N-го блока. Ноль — не проверять, один — все (так у узла). SlowFrom — с какой высоты
		property RingStep: UInt32 read FRingStep write FRingStep;
		property WorkStep: UInt32 read FWorkStep write FWorkStep;
		property SlowFrom: UInt32 read FSlowFrom write FSlowFrom;
		// Который час, секунды с 1970 года. Ноль — не спрашивать: у старых блоков будущего уже нет
		property Now: UInt64 read FNow write FNow;
		// сколько было и сколько проверено медленно
		property RingCount: UInt64 read FRingCount;
		property RingsChecked: UInt64 read FRingsChecked;
		property WorksChecked: UInt64 read FWorksChecked;
	end;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
{$O+}
{$Q-}
//----------------------------------------------------------------------------------------------------------------------
uses
	soldo.params,
	soldo.money,
	soldo.difficulty,
	soldo.checkpoints,
	soldo.rules;
//----------------------------------------------------------------------------------------------------------------------
constructor TzJudge.Create(_Book: TzCoinBook; const _OnFault, _OnNote: TzOnFault);
begin
	inherited Create;
	FBook:=_Book;
	FOnFault:=_OnFault;
	FOnNote:=_OnNote;
	FTrustedTo:=-1;
	FRingStep:=1;
	FWorkStep:=1;
	FProof:=TzWork.Create;
end;
//----------------------------------------------------------------------------------------------------------------------
destructor TzJudge.Destroy;
begin
	FProof.Free;
	inherited;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzJudge.Fault(const _Text, _Detail: string);
begin
	FOnFault(_Text, _Detail);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzJudge.Note(const _Text, _Detail: string);
begin
	if Assigned(FOnNote) then FOnNote(_Text, _Detail);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzJudge.IsTrusted: Boolean;
begin
	Result:=Int64(FTail.Height)<=FTrustedTo;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzJudge.Judge(const _Tail: TzTail; const _Block: TzBlock; const _Txs: TArray<TzTx>): TzFacts;
begin
	Result:=Default(TzFacts);
	FTail:=_Tail;
	// Срок монеты, заданный временем, узел сверяет со своими часами, а не со временем блока. Лучше было бы наоборот: у двух узлов часы разные, и блок у самого
	// края срока один примет, другой нет. Но так судят все узлы сети. У старых блоков «сейчас» уже нет, для них — время блока
	if FNow>0 then FTime:=FNow else FTime:=_Block.Time;
	Result.Hash:=_Block.Hash;
	CheckLink(_Block, Result.Hash);
	CheckForm(_Block, FTail.Height);
	CheckTime(_Block);
	CheckDifficulty(_Block, Result);
	CheckTransactions(_Block, _Txs, Result);
	CheckMoney(_Block, Result);
end;
//----------------------------------------------------------------------------------------------------------------------
// ШАГ 1. НАША ЛИ ЭТО ЦЕПОЧКА
//----------------------------------------------------------------------------------------------------------------------
procedure TzJudge.CheckLink(const _Block: TzBlock; const _Hash: TzHash);
begin
	if FTail.Height=0
	then
		begin
			if _Hash<>GenesisHash then Fault('the first block is of another coin', _Hash.ToHex);
		end
	else if _Block.Previous<>FTail.Hash then Fault('the block does not follow the previous one', _Hash.ToHex);
	if not IsCheckpointRight(FTail.Height, _Hash) then Fault('the block is not the one from the checkpoints', _Hash.ToHex);
end;
//----------------------------------------------------------------------------------------------------------------------
// ШАГ 2. ВИД
//----------------------------------------------------------------------------------------------------------------------
procedure TzJudge.CheckVersion(const _Block: TzBlock; _Height: UInt32);
begin
	if _Block.Major<>BlockVersion(_Height) then Fault('a wrong version of the block', IntToStr(_Block.Major));
	if _Block.RootSize>MAX_ROOT_SIZE then Fault('the root block is too big');
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzJudge.CheckForm(const _Block: TzBlock; _Height: UInt32);
var
	reason: string;
begin
	CheckVersion(_Block, _Height);
	if not _Block.IsNamedByRoot then Fault('the root block names another block');
	reason:=MinerTxFault(_Block.Miner, _Height);
	if reason<>'' then Fault(reason);
end;
//----------------------------------------------------------------------------------------------------------------------
// ШАГ 3. ВРЕМЯ
//----------------------------------------------------------------------------------------------------------------------
// Часы у всех разные, и точного времени блоку никто не требует: лишь бы не раньше середины последних. И не слишком далеко в будущем: таким временем
// майнер занижал бы сложность следующих блоков.
procedure TzJudge.CheckTime(const _Block: TzBlock);
var
	limit: UInt64;
begin
	if FNow>0
	then
		begin
			if FTail.Height>=FUTURE_HEIGHT then limit:=FUTURE_SECONDS_NOW else limit:=FUTURE_SECONDS;
			if _Block.Time>FNow+limit then Fault('the time is too far in the future', UIntToStr(_Block.Time-FNow)+' s');
		end;
	if FTail.LastTimes.IsFull and (_Block.Time<MedianOf(FTail.LastTimes.Values)) then Fault('the time is before the middle of the last blocks');
end;
//----------------------------------------------------------------------------------------------------------------------
// ШАГ 4. СЛОЖНОСТЬ
//----------------------------------------------------------------------------------------------------------------------
procedure TzJudge.CheckDifficulty(const _Block: TzBlock; var _Facts: TzFacts);
begin
	_Facts.Difficulty:=NextDifficulty(FTail.Height, FTail.Times.Values, FTail.Works.Values);
	_Facts.Work:=FTail.Work+_Facts.Difficulty;
	if _Facts.Difficulty=0 then Fault('the difficulty does not fit');

	// у первого блока работы нет: его никто не добывал
	if (FTail.Height=0) or IsTrusted or (FWorkStep=0) or (FTail.Height<FSlowFrom) or (FTail.Height mod FWorkStep<>0) then Exit;
	CheckWork(_Block, _Facts.Difficulty);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzJudge.CheckWork(const _Block: TzBlock; _Difficulty: UInt64);
var
	hash: TzHash;
begin
	Inc(FWorksChecked);
	if not FProof.IsDone(_Block, _Difficulty, hash) then Fault('the work is not done', hash.ToHex);
end;
//----------------------------------------------------------------------------------------------------------------------
// ШАГ 5. ПЛАТЕЖИ
//----------------------------------------------------------------------------------------------------------------------
procedure TzJudge.CheckTransactions(const _Block: TzBlock; const _Txs: TArray<TzTx>; var _Facts: TzFacts);
var
	i: Integer;
	id: TzHash;
begin
	_Facts.Size:=_Block.Miner.Size;
	if Length(_Txs)<>Length(_Block.TxHashes)
	then
		begin
			Fault('a wrong number of transactions');
			Exit;
		end;
	for i:=0 to High(_Txs) do
		begin
			FWriter.Clear;
			_Txs[i].Write(FWriter);
			id:=FWriter.ToHash;
			Inc(_Facts.Size, FWriter.Size);
			if id<>_Block.TxHashes[i] then Fault('a transaction is not the one named in the block', id.ToHex);
			CheckTransaction(_Txs[i], id);
			Inc(_Facts.Fees, _Txs[i].InputSum-_Txs[i].OutputSum);
		end;
	// Новые монеты — только когда проверены все платежи. Иначе один платёж блока мог бы потратить монету другого, а этого в сети не бывает: C++-узел на таком
	// блоке спотыкается, и принять его не смог бы никто
	SetLength(_Facts.Numbers, Length(_Txs)+1);
	_Facts.Numbers[0]:=AddCoins(_Block.Miner);
	for i:=0 to High(_Txs) do _Facts.Numbers[i+1]:=AddCoins(_Txs[i]);
end;
//----------------------------------------------------------------------------------------------------------------------
// Один платёж, который ещё не в блоке: годился бы он в следующий?
procedure TzJudge.JudgePayment(const _Tail: TzTail; const _Tx: TzTx; const _Id: TzHash);
begin
	FTail:=_Tail;
	FTime:=FNow;
	CheckTransaction(_Tx, _Id);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzJudge.CheckTransaction(const _Tx: TzTx; const _Id: TzHash);
var
	i: Integer;
	reason: string;
	message: TzHash;
begin
	reason:=TxFault(_Tx);
	if reason<>'' then Fault(reason, _Id.ToHex);
	if HasRepeatInRing(_Tx)
	then
		if IsForked(FTail.Height) then Fault('a ring names the same coin twice', _Id.ToHex)
		else Note('a ring names the same coin twice', _Id.ToHex);
	if Length(_Tx.Extra)>BIG_EXTRA then Note('a very long extra', _Id.ToHex);

	// одно сообщение на все подписи платежа: входов бывают тысячи
	message:=_Tx.PrefixHash;
	for i:=0 to High(_Tx.Inputs) do
		case _Tx.Inputs[i].Kind of
			ikCoin: CheckCoin(_Tx, i, _Id, message);
			ikShared: CheckShared(_Tx, i, _Id, message);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzJudge.CheckCoin(const _Tx: TzTx; _Index: Integer; const _Id, _Message: TzHash);
var
	reason: string;
	keys: TArray<TzHash>;
begin
	if not FBook.Spend(_Tx.Inputs[_Index].KeyImage) then Fault('a coin is spent twice', _Id.ToHex);
	Inc(FRingCount);
	if IsTrusted then Exit;
	reason:=RingFault(_Tx.Inputs[_Index], FBook, FTail.Height, FTime, keys);
	if reason<>'' then Fault(reason, _Id.ToHex);

	if (reason<>'') or (FRingStep=0) or (FTail.Height<FSlowFrom) or (FRingCount mod FRingStep<>0) then Exit;
	Inc(FRingsChecked);
	reason:=RingSignatureFault(_Tx.Inputs[_Index], keys, _Tx.Signatures[_Index], _Message, FTail.Height);
	if reason='' then Exit;
	if (FTail.Height=FORGERY_HEIGHT) and (_Id.ToHex=FORGERY_TX) then Note('the only forgery of the chain, let in in 2020', _Id.ToHex)
	else Fault(reason, _Id.ToHex);
end;
//----------------------------------------------------------------------------------------------------------------------
// Общие монеты проверяют и под контрольной точкой: их в цепочке нет, и спешить некуда
procedure TzJudge.CheckShared(const _Tx: TzTx; _Index: Integer; const _Id, _Message: TzHash);
var
	reason: string;
	coin: TzSharedCoin;
begin
	Note('a shared coin is spent', _Id.ToHex);
	reason:=SharedFault(_Tx.Inputs[_Index], FBook, FTail.Height, FTime, coin);
	if (reason='') and not AreSharedSignaturesRight(coin, _Tx.Signatures[_Index], _Message) then reason:='a wrong signature of a shared coin';
	if reason<>'' then Fault(reason, _Id.ToHex);
	FBook.SpendShared(_Tx.Inputs[_Index].Amount, _Tx.Inputs[_Index].Index);
end;
//----------------------------------------------------------------------------------------------------------------------
// Новые монеты платежа — в книгу. Возвращает их номера
function TzJudge.AddCoins(const _Tx: TzTx): TArray<UInt32>;
var
	i: Integer;
begin
	SetLength(Result, Length(_Tx.Outputs));
	for i:=0 to High(_Tx.Outputs) do
		if _Tx.Outputs[i].Kind=okCoin then Result[i]:=FBook.AddCoin(_Tx.Outputs[i].Amount, _Tx.Unlock, _Tx.Outputs[i].Key, FTail.Height)
		else
			begin
				Result[i]:=FBook.AddShared(_Tx.Outputs[i].Amount, _Tx.Unlock, _Tx.Outputs[i].Keys, _Tx.Outputs[i].Needed);
				Note('a shared coin is made');
			end;
end;
//----------------------------------------------------------------------------------------------------------------------
// ШАГ 6. ДЕНЬГИ
//----------------------------------------------------------------------------------------------------------------------
procedure TzJudge.CheckMoney(const _Block: TzBlock; var _Facts: TzFacts);
var
	reward: TzReward;
	previous: TzHash;
	taken: UInt64;
	sums: string;
begin
	if _Facts.Size>MaxBlockSize(FTail.Height) then Fault('the block is too big', UIntToStr(_Facts.Size));

	// Лотереи у первых двух блоков нет, и сколько взял их майнер, узел не смотрит: первый пустой, во втором — премайн
	previous:=FTail.Hash;
	if FTail.Height<=PREMINE_HEIGHT then previous:=TzHash.Zero;
	if not FindReward(FTail.Height, _Facts.Size, MedianOf(FTail.Sizes.Values), FTail.Generated, _Facts.Fees, previous, reward)
	then Fault('the block is twice as big as the last ones', UIntToStr(_Facts.Size))
	else if FTail.Height>PREMINE_HEIGHT
	then
		begin
			taken:=_Block.Miner.OutputSum;
			if taken<>reward.Due
			then
				begin
					sums:=MoneyToStr(taken)+', not '+MoneyToStr(reward.Due);
					if IsRewardRight(FTail.Height, taken, reward.Due, _Facts.Fees) then Note('the reward is not exact', sums)
					else Fault('a wrong reward', sums);
				end;
		end;
	_Facts.Generated:=FTail.Generated+reward.NewCoins;
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
