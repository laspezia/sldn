//----------------------------------------------------------------------------------------------------------------------
// soldolab — лаборатория: маленькая цепочка с ветками, платежами и нарушениями, сделанная с нуля
//----------------------------------------------------------------------------------------------------------------------
// Настоящая цепочка прямая: веток в ней не осталось, а негодных блоков и не было. Поэтому блоки приходится делать самим: добывать (сложность здесь — единицы),
// подписывать платежи, ветвить и портить ровно в одном месте. Одну и ту же череду блоков получают наш узел и ядро C++-узла (oracle chain), и после каждого
// блока у них должны совпасть приговор, высота и последний хеш.
//
// Здесь есть подпись кольца — единственная во всём проекте. Она годится только для проверок: время зависит от секрета, случайность — из счётчика.
//----------------------------------------------------------------------------------------------------------------------
unit soldolab;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils,
	System.Generics.Collections,
	soldo.params,
	soldo.hash,
	soldo.bytes,
	soldo.tx,
	soldo.block,
	soldo.money,
	soldo.difficulty,
	soldo.scalar,
	soldo.curve,
	soldo.signature,
	soldo.rules,
	soldo.work,
	soldo.tail;
//----------------------------------------------------------------------------------------------------------------------
type
	// Что испортить в блоке. Всё остальное в нём верно, и работа сделана
	TzLabFault = (
		lfNone,
		lfRewardMore, lfRewardLess, lfFeesTwice,           // последнее до перехода разрешено
		lfMinerUnlock, lfMinerHeight, lfVersion, lfEarly, lfNoWork, lfOtherRoot,
		lfSignature, lfSpentTwice, lfLockedCoin, lfNoCoin, lfRepeatInRing, lfOwnCoin,
		lfMissingTx, lfExtraTx, lfMoreMoney
	);
//----------------------------------------------------------------------------------------------------------------------
	TzLabCoin = record
		Amount: UInt64;
		Number: UInt32;                // на той дороге, где её нашли
		Key, Secret: TzHash;
		Unlock: UInt64;
		Height: UInt32;
	end;
//----------------------------------------------------------------------------------------------------------------------
	TzLabBlock = class
	public
		Parent: TzLabBlock;
		Block: TzBlock;
		Txs: TArray<TzTx>;             // те, что идут вместе с блоком; у испорченного — не те, что в нём названы
		Hash: TzHash;
		Tail: TzTail;                  // конец цепочки вместе с этим блоком
		Fault: TzLabFault;
	end;
//----------------------------------------------------------------------------------------------------------------------
	TzLab = class
	private
		FSeed: UInt64;
		FWork: TzWork;
		FBlocks: TObjectList<TzLabBlock>;
		FSecrets: TDictionary<TzHash, TzHash>;             // ключ -> его секрет
		FImages: TDictionary<TzHash, TzHash>;              // ключ -> его образ: считать его каждый раз заново долго
		function ImageOf(const _Coin: TzLabCoin): TzHash;
		function NewKey: TzHash;
		function MakePayment(const _Coins: TArray<TzLabCoin>; const _Spent: TzHashSet; _Height: UInt32; _Fault: TzLabFault;
			out _Tx: TzTx): Boolean;
		procedure Mine(var _Block: TzBlock; _Difficulty: UInt64; _IsEnough: Boolean);
		function Ripe(const _Coins: TArray<TzLabCoin>; const _Spent: TzHashSet; _Height: UInt32; _IsLocked: Boolean): TArray<Integer>;
	public
		Lifetime: UInt64;                  // не ноль — платежи сами назначают себе этот час смерти и идут без комиссии
		constructor Create(_Seed: UInt64);
		destructor Destroy; override;
		function Rnd(_Limit: UInt64): UInt64;
		function RndHash: TzHash;
		// _Step — сколько секунд шёл блок, _Payments — сколько в нём новых платежей, _Old — чужие платежи, которые надо в него взять, если здесь они годны
		function Make(_Parent: TzLabBlock; _Step: UInt64; _Payments: Integer; const _Old: TArray<TzTx>; _Fault: TzLabFault): TzLabBlock;
		// Один платёж, годный в блок после этого; False — потратить нечего. _Busy — образы, которые трогать нельзя, и свои он туда добавит
		function Pay(_Parent: TzLabBlock; _Busy: TzHashSet; _Fault: TzLabFault; out _Tx: TzTx; _WithFee: Boolean = False): Boolean;
		// Все монеты и все образы дороги от первого блока до этого
		procedure Follow(_Block: TzLabBlock; out _Coins: TArray<TzLabCoin>; _Spent: TzHashSet);
		property Blocks: TObjectList<TzLabBlock> read FBlocks;
	end;
//----------------------------------------------------------------------------------------------------------------------
// a·b и a−b по модулю L, медленно и наглядно
function ScalarMul(const _A, _B: TzHash): TzHash;
function ScalarSub(const _A, _B: TzHash): TzHash;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
{$Q-}
{$R-}
//----------------------------------------------------------------------------------------------------------------------
const
	ROUND_COIN = 100000;               // монеты одной суммы, чтобы было среди чего прятаться
	START_TIME = 1510000000;
//----------------------------------------------------------------------------------------------------------------------
// ЧИСЛА ПО МОДУЛЮ L
//----------------------------------------------------------------------------------------------------------------------
function ScalarMul(const _A, _B: TzHash): TzHash;
var
	i: Integer;
begin
	Result:=TzHash.Zero;
	for i:=255 downto 0 do
		begin
			Result:=ScalarAdd(Result, Result);
			if (_B.Bytes[i shr 3] shr (i and 7)) and 1<>0 then Result:=ScalarAdd(Result, _A);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
function ScalarSub(const _A, _B: TzHash): TzHash;
var
	minusOne: TzHash;
begin
	// −b = (L−1)·b
	minusOne:=GROUP_ORDER;
	Dec(minusOne.Words[0]);
	Result:=ScalarAdd(_A, ScalarMul(minusOne, _B));
end;
//----------------------------------------------------------------------------------------------------------------------
function TimesBase(const _A: TzHash): TzPoint;
begin
	Result:=TwoProducts(TzHash.Zero, BaseMultiples, _A, BaseMultiples);
end;
//----------------------------------------------------------------------------------------------------------------------
function Times(const _A: TzHash; const _P: TzPoint): TzPoint;
begin
	Result:=TwoProducts(_A, MultiplesOf(_P), TzHash.Zero, BaseMultiples);
end;
//----------------------------------------------------------------------------------------------------------------------
// TzLab
//----------------------------------------------------------------------------------------------------------------------
constructor TzLab.Create(_Seed: UInt64);
var
	first: TzLabBlock;
begin
	inherited Create;
	FSeed:=_Seed;
	FWork:=TzWork.Create;
	FBlocks:=TObjectList<TzLabBlock>.Create;
	FSecrets:=TDictionary<TzHash, TzHash>.Create;
	FImages:=TDictionary<TzHash, TzHash>.Create;
	first:=TzLabBlock.Create;
	first.Block:=GenesisBlock;
	first.Hash:=GenesisHash;
	first.Tail.Clear;
	first.Tail.Push(GenesisHash, 0, first.Block.Miner.Size, 1, 0);
	FBlocks.Add(first);
end;
//----------------------------------------------------------------------------------------------------------------------
destructor TzLab.Destroy;
begin
	FImages.Free;
	FSecrets.Free;
	FBlocks.Free;
	FWork.Free;
	inherited;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzLab.Rnd(_Limit: UInt64): UInt64;
begin
	Result:=RndHash.Words[0] mod _Limit;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzLab.RndHash: TzHash;
begin
	Inc(FSeed);
	Result:=HashOf(@FSeed, SizeOf(FSeed));
end;
//----------------------------------------------------------------------------------------------------------------------
function TzLab.NewKey: TzHash;
var
	secret: TzHash;
begin
	secret:=ScalarOf(RndHash);
	Result:=WritePoint(TimesBase(secret));
	FSecrets.Add(Result, secret);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzLab.Follow(_Block: TzLabBlock; out _Coins: TArray<TzLabCoin>; _Spent: TzHashSet);
var
	way: TStack<TzLabBlock>;
	counts: TDictionary<UInt64, UInt32>;
	coins: TList<TzLabCoin>;
	height: UInt32;
	//------------------------------------------------------------------------------------------------------------------
	procedure Take(const _Tx: TzTx);
	var
		i: Integer;
		coin: TzLabCoin;
		count: UInt32;
	begin
		for i:=0 to High(_Tx.Inputs) do
			if _Tx.Inputs[i].Kind=ikCoin then _Spent.Add(_Tx.Inputs[i].KeyImage);
		for i:=0 to High(_Tx.Outputs) do
			begin
				if not counts.TryGetValue(_Tx.Outputs[i].Amount, count) then count:=0;
				counts.AddOrSetValue(_Tx.Outputs[i].Amount, count+1);
				coin.Amount:=_Tx.Outputs[i].Amount;
				coin.Number:=count;
				coin.Key:=_Tx.Outputs[i].Key;
				coin.Unlock:=_Tx.Unlock;
				coin.Height:=height;
				if not FSecrets.TryGetValue(coin.Key, coin.Secret) then coin.Secret:=TzHash.Zero;
				coins.Add(coin);
			end;
	end;
	//------------------------------------------------------------------------------------------------------------------
var
	block: TzLabBlock;
	tx: TzTx;
begin
	way:=TStack<TzLabBlock>.Create;
	counts:=TDictionary<UInt64, UInt32>.Create;
	coins:=TList<TzLabCoin>.Create;
	try
		block:=_Block;
		while block<>nil do
			begin
				way.Push(block);
				block:=block.Parent;
			end;
		height:=0;
		while way.Count>0 do
			begin
				block:=way.Pop;
				Take(block.Block.Miner);
				for tx in block.Txs do Take(tx);
				Inc(height);
			end;
		_Coins:=coins.ToArray;
	finally
		coins.Free;
		counts.Free;
		way.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// ПЛАТЁЖ
//----------------------------------------------------------------------------------------------------------------------
function TzLab.ImageOf(const _Coin: TzLabCoin): TzHash;
begin
	if FImages.TryGetValue(_Coin.Key, Result) then Exit;
	Result:=WritePoint(Times(_Coin.Secret, HashToPoint(_Coin.Key)));
	FImages.Add(_Coin.Key, Result);
end;
//----------------------------------------------------------------------------------------------------------------------
function PointOf(const _Key: TzHash): TzPoint;
begin
	ReadPoint(_Key, Result);
end;
//----------------------------------------------------------------------------------------------------------------------
// Свои ещё не потраченные монеты: зрелые или, наоборот, запертые
function TzLab.Ripe(const _Coins: TArray<TzLabCoin>; const _Spent: TzHashSet; _Height: UInt32; _IsLocked: Boolean): TArray<Integer>;
var
	i: Integer;
begin
	Result:=nil;
	for i:=0 to High(_Coins) do
		if not _Coins[i].Secret.IsZero and (IsUnlocked(_Coins[i].Unlock, _Height, 1800000000)<>_IsLocked) and not _Spent.Has(ImageOf(_Coins[i]))
		then
			Result:=Result+[i];
end;
//----------------------------------------------------------------------------------------------------------------------
function TzLab.MakePayment(const _Coins: TArray<TzLabCoin>; const _Spent: TzHashSet; _Height: UInt32; _Fault: TzLabFault;
	out _Tx: TzTx): Boolean;
var
	own: TArray<Integer>;
	rings: TArray<TArray<Integer>>;    // номера в _Coins
	mine: TArray<Integer>;             // какая монета кольца своя
	i, k, at, count, tries: Integer;
	sum, fee, part: UInt64;
	message, c, r, k_, total: TzHash;
	pair: array[0..1] of TzHash;
	w: TzWriter;
	image: TzPoint;
	//------------------------------------------------------------------------------------------------------------------
	procedure AddToRing(var _Ring: TArray<Integer>; _Coin: Integer);
	var
		place: Integer;
	begin
		place:=0;
		while (place<Length(_Ring)) and (_Coins[_Ring[place]].Number<_Coins[_Coin].Number) do Inc(place);
		if (place<Length(_Ring)) and (_Ring[place]=_Coin) then Exit;
		Insert([_Coin], _Ring, place);
	end;
	//------------------------------------------------------------------------------------------------------------------
begin
	Result:=False;
	_Tx:=Default(TzTx);
	own:=Ripe(_Coins, _Spent, _Height, _Fault=lfLockedCoin);
	if own=nil then Exit;
	_Tx.Version:=1;
	case Rnd(12) of
		0: _Tx.Unlock:=_Height+3;
		1: _Tx.Unlock:=1500000000;                 // давно прошедшее время
		2: _Tx.Unlock:=UInt64(9000000000);         // не раньше 2255 года
	end;

	// входы
	count:=1+Integer(Rnd(3));
	if count>Length(own) then count:=Length(own);
	SetLength(rings, count);
	SetLength(mine, count);
	SetLength(_Tx.Inputs, count);
	sum:=0;
	for i:=0 to count-1 do
		begin
			at:=Integer(Rnd(Length(own)));
			mine[i]:=own[at];
			Delete(own, at, 1);
			AddToRing(rings[i], mine[i]);
			for tries:=1 to Integer(Rnd(6)) do
				begin
					k:=Integer(Rnd(Length(_Coins)));
					if (_Coins[k].Amount=_Coins[mine[i]].Amount) and IsUnlocked(_Coins[k].Unlock, _Height, 1800000000) then AddToRing(rings[i], k);
				end;
			_Tx.Inputs[i].Kind:=ikCoin;
			_Tx.Inputs[i].Amount:=_Coins[mine[i]].Amount;
			_Tx.Inputs[i].KeyImage:=ImageOf(_Coins[mine[i]]);
			if (_Fault=lfRepeatInRing) and (i=0) then Insert([mine[i]], rings[i], Length(rings[i]));
			if _Fault=lfRepeatInRing then TArray.Sort<Integer>(rings[i]);
			SetLength(_Tx.Inputs[i].Steps, Length(rings[i]));
			for k:=0 to High(rings[i]) do
				begin
					_Tx.Inputs[i].Steps[k]:=_Coins[rings[i][k]].Number;
					if k>0 then Dec(_Tx.Inputs[i].Steps[k], _Coins[rings[i][k-1]].Number);
				end;
			Inc(sum, _Tx.Inputs[i].Amount);
		end;

	// выходы: круглые монеты и остаток
	fee:=Rnd(3)*Rnd(1000);
	if (fee>=sum) or (Lifetime<>0) then fee:=0;
	Dec(sum, fee);
	count:=1+Integer(Rnd(12));
	while (sum>0) and (Length(_Tx.Outputs)<count) do
		begin
			part:=ROUND_COIN*(1+Rnd(2));
			if (part>sum) or (Length(_Tx.Outputs)=count-1) then part:=sum;
			SetLength(_Tx.Outputs, Length(_Tx.Outputs)+1);
			_Tx.Outputs[High(_Tx.Outputs)].Kind:=okCoin;
			_Tx.Outputs[High(_Tx.Outputs)].Amount:=part;
			_Tx.Outputs[High(_Tx.Outputs)].Key:=NewKey;
			Dec(sum, part);
		end;
	if _Fault=lfMoreMoney then Inc(_Tx.Outputs[0].Amount, fee+1);
	if _Fault=lfNoCoin then Inc(_Tx.Inputs[0].Steps[High(_Tx.Inputs[0].Steps)], 100000);
	w.Clear;
	w.Tag($01);
	w.Hash(NewKey);
	if Lifetime<>0
	then
		begin
			w.Tag($05);
			w.Tag(5);
			w.Num(Lifetime);
		end;
	_Tx.Extra:=w.ToBytes;

	// подписи
	message:=_Tx.PrefixHash;
	SetLength(_Tx.Signatures, Length(_Tx.Inputs));
	for i:=0 to High(_Tx.Inputs) do
		begin
			SetLength(_Tx.Signatures[i], Length(rings[i]));
			ReadPoint(_Tx.Inputs[i].KeyImage, image);
			at:=TArray.IndexOf<Integer>(rings[i], mine[i]);
			k_:=ScalarOf(RndHash);
			total:=TzHash.Zero;
			w.Clear;
			w.Hash(message);
			for k:=0 to High(rings[i]) do
				if k=at
				then
					begin
						w.Hash(WritePoint(TimesBase(k_)));
						w.Hash(WritePoint(Times(k_, HashToPoint(_Coins[mine[i]].Key))));
					end
				else
					begin
						c:=ScalarOf(RndHash);
						r:=ScalarOf(RndHash);
						pair[0]:=c;
						pair[1]:=r;
						Move(pair, _Tx.Signatures[i][k], SizeOf(TzSignature));
						total:=ScalarAdd(total, c);
						w.Hash(WritePoint(PointAdd(Times(c, PointOf(_Coins[rings[i][k]].Key)), TimesBase(r))));
						w.Hash(WritePoint(PointAdd(Times(c, image), Times(r, HashToPoint(_Coins[rings[i][k]].Key)))));
					end;
			c:=ScalarSub(ScalarOf(w.ToHash), total);
			pair[0]:=c;
			pair[1]:=ScalarSub(k_, ScalarMul(c, _Coins[mine[i]].Secret));
			Move(pair, _Tx.Signatures[i][at], SizeOf(TzSignature));
		end;
	if _Fault=lfSignature then _Tx.Signatures[0][0].Bytes[5]:=_Tx.Signatures[0][0].Bytes[5] xor 4;
	Result:=True;
end;
//----------------------------------------------------------------------------------------------------------------------
// БЛОК
//----------------------------------------------------------------------------------------------------------------------
procedure TzLab.Mine(var _Block: TzBlock; _Difficulty: UInt64; _IsEnough: Boolean);
var
	w: TzWriter;
begin
	if _Block.HasRoot
	then
		begin
			_Block.Root.Major:=1;
			_Block.Root.TxCount:=1;
			_Block.Root.Miner.Tx.Version:=1;
			w.Clear;
			w.Tag($03);
			w.Num(33);
			w.Num(0);
			w.Hash(_Block.MarkHash);
			_Block.Root.Miner.Tx.Extra:=w.ToBytes;
		end;
	_Block.Nonce:=UInt32(Rnd(High(UInt32)));
	while IsHashEnough(FWork.HashOf(_Block), _Difficulty)<>_IsEnough do Inc(_Block.Nonce);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzLab.Pay(_Parent: TzLabBlock; _Busy: TzHashSet; _Fault: TzLabFault; out _Tx: TzTx; _WithFee: Boolean): Boolean;
var
	coins: TArray<TzLabCoin>;
	spent: TzHashSet;
	i: Integer;
begin
	spent:=TzHashSet.Create;
	try
		Follow(_Parent, coins, spent);
		// занятые монеты — как чужие: потратить нельзя, а спрятаться за ними можно
		for i:=0 to High(coins) do
			if not coins[i].Secret.IsZero and _Busy.Has(ImageOf(coins[i])) then coins[i].Secret:=TzHash.Zero;
		// комиссия случайная, бывает и нулевая
		repeat
			Result:=MakePayment(coins, spent, _Parent.Tail.Height, _Fault, _Tx);
		until not Result or not _WithFee or (_Tx.InputSum>_Tx.OutputSum);
		if Result and (_Fault=lfNone) then
			for i:=0 to High(_Tx.Inputs) do _Busy.Add(_Tx.Inputs[i].KeyImage);
	finally
		spent.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzLab.Make(_Parent: TzLabBlock; _Step: UInt64; _Payments: Integer; const _Old: TArray<TzTx>; _Fault: TzLabFault): TzLabBlock;
var
	height: UInt32;
	coins: TArray<TzLabCoin>;
	spent: TzHashSet;
	block: TzBlock;
	txs: TArray<TzTx>;
	tx: TzTx;
	size, fees, difficulty, medianTime: UInt64;
	reward: TzReward;
	previous: TzHash;
	w: TzWriter;
	i, known: Integer;
	//------------------------------------------------------------------------------------------------------------------
	procedure AddTx(const _Tx: TzTx);
	var
		k: Integer;
	begin
		txs:=txs+[_Tx];
		for k:=0 to High(_Tx.Inputs) do spent.Add(_Tx.Inputs[k].KeyImage);
		Inc(fees, _Tx.InputSum-_Tx.OutputSum);
		Inc(size, _Tx.Size);
	end;
	//------------------------------------------------------------------------------------------------------------------
	// годится ли здесь платёж, сделанный для другой ветки: монеты с теми же номерами и ключами уже есть и созрели, а образы не потрачены
	function IsPortable(const _Tx: TzTx): Boolean;
	var
		k, n: Integer;
		keys: TArray<TzHash>;
		number: UInt32;
	begin
		for k:=0 to High(_Tx.Inputs) do
			begin
				if spent.Has(_Tx.Inputs[k].KeyImage) then Exit(False);
				keys:=nil;
				for number in _Tx.Inputs[k].Ring do
					for n:=0 to High(coins) do
						if (coins[n].Amount=_Tx.Inputs[k].Amount) and (coins[n].Number=number) and IsUnlocked(coins[n].Unlock, height, 1800000000)
						then
							keys:=keys+[coins[n].Key];
				if (Length(keys)<>Length(_Tx.Inputs[k].Steps)) or not IsRingRight(_Tx.PrefixHash, _Tx.Inputs[k].KeyImage, keys, _Tx.Signatures[k])
				then
					Exit(False);
			end;
		Result:=True;
	end;
	//------------------------------------------------------------------------------------------------------------------
begin
	height:=_Parent.Tail.Height;
	spent:=TzHashSet.Create;
	try
		Follow(_Parent, coins, spent);
		txs:=nil;
		fees:=0;
		size:=0;
		for tx in _Old do
			if IsPortable(tx) then AddTx(tx);
		known:=Length(txs);
		for i:=1 to _Payments do
			if MakePayment(coins, spent, height, lfNone, tx) then AddTx(tx);
		if _Fault in [lfSignature, lfLockedCoin, lfNoCoin, lfRepeatInRing, lfMoreMoney]
		then
			if MakePayment(coins, spent, height, _Fault, tx) then AddTx(tx) else _Fault:=lfNone;
		if (_Fault=lfSpentTwice) and (txs<>nil)
		then
			begin
				// та же монета другим платежом: подписать можно, потратить второй раз — нет
				tx:=txs[High(txs)];
				spent.Free;
				spent:=TzHashSet.Create;
				Follow(_Parent, coins, spent);
				for i:=0 to High(coins) do
					if ImageOf(coins[i])<>tx.Inputs[0].KeyImage then coins[i].Secret:=TzHash.Zero;
				if MakePayment(coins, spent, height, lfNone, tx) then AddTx(tx) else _Fault:=lfNone;
			end;
		if (_Fault=lfOwnCoin) and (txs<>nil) and (txs[High(txs)].Unlock<=height)
		then
			begin
				// монета, которая появилась в этом же блоке одним платежом раньше
				Result:=TzLabBlock.Create;
				try
					Result.Parent:=_Parent;
					Result.Txs:=txs;
					spent.Free;
					spent:=TzHashSet.Create;
					Follow(Result, coins, spent);
				finally
					Result.Free;
				end;
				for i:=0 to High(coins) do
					if coins[i].Key<>txs[High(txs)].Outputs[0].Key then coins[i].Secret:=TzHash.Zero;
				if MakePayment(coins, spent, height, lfNone, tx) then AddTx(tx) else _Fault:=lfNone;
			end
		else if _Fault=lfOwnCoin then _Fault:=lfNone;
	finally
		spent.Free;
	end;

	block:=Default(TzBlock);
	block.Major:=BlockVersion(height);
	if _Fault=lfVersion then block.Major:=1+block.Major mod 5;
	block.Previous:=_Parent.Hash;
	block.Time:=_Parent.Block.Time+_Step;
	if height=1 then block.Time:=START_TIME;
	if _Parent.Tail.LastTimes.IsFull
	then
		begin
			medianTime:=MedianOf(_Parent.Tail.LastTimes.Values);
			if _Fault=lfEarly then block.Time:=medianTime-1 else if block.Time<medianTime then block.Time:=medianTime;
		end;
	for tx in txs do block.TxHashes:=block.TxHashes+[tx.Hash];

	// платёж майнера: его размер входит в размер блока, а награда от размера не зависит, пока блок маленький
	block.Miner.Version:=1;
	block.Miner.Unlock:=RewardUnlock(height);
	if _Fault=lfMinerUnlock then Inc(block.Miner.Unlock);
	SetLength(block.Miner.Inputs, 1);
	block.Miner.Inputs[0].Kind:=ikMined;
	block.Miner.Inputs[0].Height:=height;
	if _Fault=lfMinerHeight then Inc(block.Miner.Inputs[0].Height);
	previous:=_Parent.Hash;
	if height<=PREMINE_HEIGHT then previous:=TzHash.Zero;
	FindReward(height, 1000, 0, _Parent.Tail.Generated, fees, previous, reward);
	SetLength(block.Miner.Outputs, 1);
	block.Miner.Outputs[0].Kind:=okCoin;
	block.Miner.Outputs[0].Amount:=reward.Due;
	case _Fault of
		lfRewardMore: Inc(block.Miner.Outputs[0].Amount, fees+1);
		lfRewardLess: Dec(block.Miner.Outputs[0].Amount);
		lfFeesTwice: Inc(block.Miner.Outputs[0].Amount, fees);
	end;
	block.Miner.Outputs[0].Key:=NewKey;
	w.Clear;
	w.Tag($01);
	w.Hash(NewKey);
	block.Miner.Extra:=w.ToBytes;
	SetLength(block.Miner.Signatures, 1);

	difficulty:=NextDifficulty(height, _Parent.Tail.Times.Values, _Parent.Tail.Works.Values);
	if (_Fault=lfNoWork) and (difficulty<2) then _Fault:=lfNone;
	Mine(block, difficulty, _Fault<>lfNoWork);
	if (_Fault=lfOtherRoot) and block.HasRoot then block.Miner.Extra:=block.Miner.Extra+[0]
	else if _Fault=lfOtherRoot then _Fault:=lfNone;
	// Недостающий — обязательно новый: старый C++-узел мог запомнить с прошлого раза, и для него он нашёлся бы
	if (_Fault=lfMissingTx) and (Length(txs)>known) then Delete(txs, High(txs), 1)
	else if _Fault=lfMissingTx then _Fault:=lfNone;
	if _Fault=lfExtraTx
	then
		if _Old<>nil then txs:=txs+[_Old[0]] else _Fault:=lfNone;

	Result:=TzLabBlock.Create;
	Result.Parent:=_Parent;
	Result.Block:=block;
	Result.Txs:=txs;
	Result.Hash:=block.Hash;
	Result.Fault:=_Fault;
	Result.Tail:=_Parent.Tail.Clone;
	Inc(size, block.Miner.Size);
	Result.Tail.Push(Result.Hash, block.Time, size, _Parent.Tail.Work+difficulty, _Parent.Tail.Generated+reward.NewCoins);
	FBlocks.Add(Result);
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
