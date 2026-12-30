//----------------------------------------------------------------------------------------------------------------------
// soldo.template — заготовка: следующий блок, в котором не хватает только работы
//----------------------------------------------------------------------------------------------------------------------
// Майнер ищет число, при котором хеш блока достаточно мал. Но сперва нужен сам блок: кто предыдущий, который час, какие платежи и сколько взять себе. Собирает его узел — майнеру
// остаётся перебирать.
//
//	1. платежи		из очереди, лучшие за байт (soldo.pool)
//	2. награда		лотерея и комиссии. Возьмёшь на единицу больше — блок не примет никто, поэтому считает её тот же код, что и проверяет (soldo.money)
//	3. кому			каждая монета награды — на одноразовый ключ, выведенный из адреса майнера
//	4. метка		хеш блока кладётся во внешний блок: работа делается для него (soldo.root)
//
// Награда зависит от размера блока, а размер — от награды: сколько в сумме цифр, столько в платеже монет. Поэтому подбираем: посчитать для одного размера, измерить, что вышло, и
// ещё раз. Почти всегда хватает двух попыток.
//
// Метку надо ставить заново после любой правки блока, кроме числа, которое подбирают.
//----------------------------------------------------------------------------------------------------------------------
unit soldo.template;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils,
	soldo.tx,
	soldo.block,
	soldo.address,
	soldo.chain,
	soldo.pool;
//----------------------------------------------------------------------------------------------------------------------
type
	EzTemplate = class(Exception);
	TzTemplate = record
		Block: TzBlock;                    // без метки и без работы
		Height: UInt32;
		Difficulty: UInt64;
		// _Reserve — байты в «разном» платежа майнера: пул майнеров пишет туда, что хочет, чтобы у всех его участников блоки были разные
		class function Make(_Chain: TzChain; _Pool: TzPool; const _Address: TzAddress; const _Reserve: TBytes = nil): TzTemplate; static;
	end;
//----------------------------------------------------------------------------------------------------------------------
// Назвать блок во внешнем
procedure MarkInRoot(var _Block: TzBlock);
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
uses
	soldo.params,
	soldo.hash,
	soldo.bytes,
	soldo.scalar,
	soldo.curve,
	soldo.difficulty,
	soldo.money,
	soldo.rules,
	z.crypto.random;
//----------------------------------------------------------------------------------------------------------------------
const
	EXTRA_KEY = $01;
	EXTRA_NONCE = $02;
	EXTRA_MARK = $03;
	TRIES = 10;
//----------------------------------------------------------------------------------------------------------------------
resourcestring
	S_NO_REWARD = 'The block is too big for a reward';
	S_NO_SIZE = 'The size of the block does not settle';
	S_BIG_RESERVE = 'Not more than 255 bytes may be reserved';
//----------------------------------------------------------------------------------------------------------------------
procedure WriteMark(var _Block: TzBlock; const _Hash: TzHash);
var
	w, mark: TzWriter;
begin
	mark.Clear;
	mark.Num(0);                           // высота дерева монет: наша в нём одна
	mark.Hash(_Hash);
	w.Clear;
	w.Tag(EXTRA_MARK);
	w.Blob(mark.ToBytes);
	_Block.Root.Miner.Tx.Extra:=w.ToBytes;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure MarkInRoot(var _Block: TzBlock);
begin
	if _Block.HasRoot then WriteMark(_Block, _Block.MarkHash);
end;
//----------------------------------------------------------------------------------------------------------------------
// Одноразовый ключ монеты. Общий секрет — 8·r·V: отправитель знает r, хозяин — закрытую половину V, и у обоих выходит одна и та же точка. Из неё и номера монеты — число, и на
// столько ключ монеты сдвинут от ключа траты.
//
// r здесь закрытый, а умножение (soldo.curve) идёт разное время на разных числах. Для ключа, которым тратят, так нельзя; здесь r живёт один блок, потратить им ничего нельзя, а
// узнавший его узнал бы только, что блок добыт на этот адрес.
function CoinKey(const _Secret: TzHash; const _Address: TzAddress; _Index: Integer): TzHash;
var
	view, spend, shared: TzPoint;
	i: Integer;
	w: TzWriter;
begin
	if not ReadPoint(_Address.View, view) or not ReadPoint(_Address.Spend, spend) then raise EzTemplate.Create('Wrong keys of the address');
	shared:=TwoProducts(_Secret, MultiplesOf(view), TzHash.Zero, BaseMultiples);
	for i:=1 to 3 do shared:=PointDouble(shared);
	w.Clear;
	w.Hash(WritePoint(shared));
	w.Num(UInt64(_Index));
	Result:=WritePoint(PointAdd(TwoProducts(ScalarOf(w.ToHash), BaseMultiples, TzHash.Zero, BaseMultiples), spend));
end;
//----------------------------------------------------------------------------------------------------------------------
class function TzTemplate.Make(_Chain: TzChain; _Pool: TzPool; const _Address: TzAddress; const _Reserve: TBytes): TzTemplate;
var
	secret, open: TzHash;
	extra: TBytes;
	fees, size, txsSize: UInt64;
	item: TzWaiting;
	w: TzWriter;
	try_: Integer;
	//------------------------------------------------------------------------------------------------------------------
	// Платёж майнера для блока такого размера
	procedure MakeMiner(_Size: UInt64);
	var
		reward: TzReward;
		sums: TArray<UInt64>;
		previous: TzHash;
		i: Integer;
	begin
		previous:=_Chain.Tail.Hash;
		if Result.Height<=PREMINE_HEIGHT then previous:=TzHash.Zero;      // лотереи ещё нет
		if not FindReward(Result.Height, _Size, MedianOf(_Chain.Tail.Sizes.Values), _Chain.Tail.Generated, fees, previous, reward) then raise EzTemplate.Create(S_NO_REWARD);
		sums:=DigitsOfAmount(reward.Due);
		// монет не больше стольких: лишние складываются в предпоследнюю
		while Length(sums)>MINER_OUTPUTS do
			begin
				Inc(sums[High(sums)-1], sums[High(sums)]);
				SetLength(sums, High(sums));
			end;
		SetLength(Result.Block.Miner.Outputs, Length(sums));
		for i:=0 to High(sums) do
			begin
				Result.Block.Miner.Outputs[i].Kind:=okCoin;
				Result.Block.Miner.Outputs[i].Amount:=sums[i];
				Result.Block.Miner.Outputs[i].Key:=CoinKey(secret, _Address, i);
			end;
		Result.Block.Miner.Extra:=extra;
	end;
	//------------------------------------------------------------------------------------------------------------------
begin
	Result:=Default(TzTemplate);
	if Length(_Reserve)>255 then raise EzTemplate.Create(S_BIG_RESERVE);
	Result.Height:=_Chain.Tail.Height;
	Result.Difficulty:=_Chain.NextWork;

	Result.Block.Major:=BlockVersion(Result.Height);
	Result.Block.Previous:=_Chain.Tail.Hash;
	Result.Block.Time:=_Chain.Clock();
	if Result.Block.HasRoot
	then
		begin
			Result.Block.Root.Major:=1;
			Result.Block.Root.TxCount:=1;
			WriteMark(Result.Block, TzHash.Zero);          // место под метку: размер блока от неё не изменится
		end;

	fees:=0;
	txsSize:=0;
	for item in _Pool.Choose(_Chain.MedianSize, MaxBlockSize(Result.Height)) do
		begin
			Result.Block.TxHashes:=Result.Block.TxHashes+[item.Hash];
			Inc(fees, item.Fee);
			Inc(txsSize, UInt64(item.Size));
		end;

	zRandomFill(@secret, SizeOf(secret));
	secret:=ScalarOf(secret);
	open:=WritePoint(TwoProducts(secret, BaseMultiples, TzHash.Zero, BaseMultiples));
	w.Clear;
	w.Tag(EXTRA_KEY);
	w.Hash(open);
	if _Reserve<>nil
	then
		begin
			w.Tag(EXTRA_NONCE);
			w.Tag(Byte(Length(_Reserve)));
			w.Raw(Pointer(_Reserve), Length(_Reserve));
		end;
	extra:=w.ToBytes;

	Result.Block.Miner.Version:=1;
	Result.Block.Miner.Unlock:=RewardUnlock(Result.Height);
	SetLength(Result.Block.Miner.Inputs, 1);
	Result.Block.Miner.Inputs[0].Kind:=ikMined;
	Result.Block.Miner.Inputs[0].Height:=Result.Height;
	SetLength(Result.Block.Miner.Signatures, 1);       // подписывать нечего: вход из ничего

	size:=txsSize;
	for try_:=1 to TRIES do
		begin
			MakeMiner(size);
			// Вышло меньше, чем считали, — добить нулями: в «разном» их не запрещает никто
			while txsSize+UInt64(Result.Block.Miner.Size)<size do Result.Block.Miner.Extra:=Result.Block.Miner.Extra+[0];
			if txsSize+UInt64(Result.Block.Miner.Size)=size then Exit;
			size:=txsSize+UInt64(Result.Block.Miner.Size);
		end;
	raise EzTemplate.Create(S_NO_SIZE);
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
