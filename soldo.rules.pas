//----------------------------------------------------------------------------------------------------------------------
// soldo.rules — правила: годится ли блок и годится ли платёж
//----------------------------------------------------------------------------------------------------------------------
// Узел никому не верит на слово. Всё, что пришло от соседей, он проверяет сам и по одним и тем же правилам: ответы разных узлов обязаны совпасть,
// иначе цепочек станет две. Здесь — вопросы, на которые отвечает сам блок или сам платёж, без памяти о прошлом; что зависит от прошлых блоков
// (время, сложность, награда, двойная трата), складывает вместе soldo.judge.
//
// Каждая проверка возвращает причину отказа, а пустая строка — «годится». Проверки идут от дешёвых к дорогим: подпись кольца считается в сотни раз
// дольше всего остального, и тратить её на заведомо негодный платёж незачем.
//----------------------------------------------------------------------------------------------------------------------
unit soldo.rules;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	soldo.hash,
	soldo.tx,
	soldo.block,
	soldo.coins;
//----------------------------------------------------------------------------------------------------------------------
// Какой версии должен быть блок на этой высоте. Версия — не выбор майнера: по ней узнают, по каким правилам читать
function BlockVersion(_Height: UInt32): Byte;
// Какой она была бы без перехода: её и поставит программа, которая о нём не знает
function OldBlockVersion(_Height: UInt32): Byte;
// Обычный платёж
function TxFault(const _Tx: TzTx): string;
// Платёж майнера: вид, срок, выходы. Верна ли сумма, решает награда (soldo.money)
function MinerTxFault(const _Tx: TzTx; _Height: UInt32): string;
// Кольцо: все его монеты существуют и уже созрели. _Height и _Time — блока, в котором лежит платёж. _Keys — ключи монет, для подписи
function RingFault(const _Input: TzInput; _Book: TzCoinBook; _Height: UInt32; _Time: UInt64; out _Keys: TArray<TzHash>): string;
// Подпись кольца и образ ключа. _Message — хеш платежа без подписей
function RingSignatureFault(const _Input: TzInput; const _Keys: TArray<TzHash>; const _Signatures: TArray<TzSignature>;
	const _Message: TzHash; _Height: UInt32): string;
// Общая монета: названа прямо, поэтому и «уже потрачена» видно сразу
function SharedFault(const _Input: TzInput; _Book: TzCoinBook; _Height: UInt32; _Time: UInt64; out _Coin: TzSharedCoin): string;
function AreSharedSignaturesRight(const _Coin: TzSharedCoin; const _Signatures: TArray<TzSignature>; const _Message: TzHash): Boolean;
// Одна монета названа в кольце дважды: спрятаться помогает меньше, чем обещано. До перехода это никто не запрещал
function HasRepeatInRing(const _Tx: TzTx): Boolean;
function IsUnlocked(_Unlock: UInt64; _Height: UInt32; _Time: UInt64): Boolean;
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
	soldo.curve,
	soldo.signature;
//----------------------------------------------------------------------------------------------------------------------
function BlockVersion(_Height: UInt32): Byte;
begin
	if IsForked(_Height) then Result:=BLOCK_VERSION_FORK else Result:=OldBlockVersion(_Height);
end;
//----------------------------------------------------------------------------------------------------------------------
function OldBlockVersion(_Height: UInt32): Byte;
begin
	if _Height>=VERSION_4_HEIGHT then Result:=4
	else if _Height>=VERSION_3_HEIGHT then Result:=3
	else if _Height>=VERSION_2_HEIGHT then Result:=2
	else Result:=1;
end;
//----------------------------------------------------------------------------------------------------------------------
// ВЫХОДЫ
//----------------------------------------------------------------------------------------------------------------------
// Два выхода с одним ключом — потеря денег: образ у них общий, и потратить удастся только один
function HasSameKeys(const _Keys: TArray<TzHash>): Boolean;
var
	seen: TzHashSet;
	i, k: Integer;
begin
	Result:=False;
	// Обычно ключей два-три. Множество окупается, только когда их сотни
	if Length(_Keys)<=32
	then
		begin
			for i:=1 to High(_Keys) do
				for k:=0 to i-1 do
					if _Keys[i]=_Keys[k] then Exit(True);
			Exit;
		end;
	seen:=TzHashSet.Create;
	try
		for i:=0 to High(_Keys) do
			if not seen.Add(_Keys[i]) then Exit(True);
	finally
		seen.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// Ключ, который не точка кривой, — случайные байты: монету на нём никто никогда не потратит, а в чужом кольце она сломала бы проверку подписи
function OutputsFault(const _Tx: TzTx): string;
var
	keys: TArray<TzHash>;
	key: TzHash;
	i, n: Integer;
begin
	SetLength(keys, Length(_Tx.Outputs));
	n:=0;
	for i:=0 to High(_Tx.Outputs) do
		case _Tx.Outputs[i].Kind of
			okCoin:
				begin
					if _Tx.Outputs[i].Amount=0 then Exit('an output of nothing');
					if not IsPoint(_Tx.Outputs[i].Key) then Exit('a key that is not a point of the curve');
					if n=Length(keys) then SetLength(keys, 2*n);
					keys[n]:=_Tx.Outputs[i].Key;
					Inc(n);
				end;
			okShared:
				begin
					if _Tx.Version<TX_VERSION_MULTISIG then Exit('a shared output in an old transaction');
					for key in _Tx.Outputs[i].Keys do
						if not IsPoint(key) then Exit('a key that is not a point of the curve');
					if _Tx.Outputs[i].Needed>Length(_Tx.Outputs[i].Keys) then Exit('a shared output needs more signatures than it has keys');
					SetLength(keys, n);
					keys:=keys+_Tx.Outputs[i].Keys;
					n:=Length(keys);
				end;
		end;
	SetLength(keys, n);
	if HasSameKeys(keys) then Exit('the same key in two outputs');
	Result:='';
end;
//----------------------------------------------------------------------------------------------------------------------
// Сумма, которая не помещается в 64 бита, обернулась бы маленьким числом: так из ничего «напечатали» монеты в Bitcoin в 2010 году
function AddFits(var _Sum: UInt64; _Amount: UInt64): Boolean;
begin
	Inc(_Sum, _Amount);
	Result:=_Sum>=_Amount;
end;
//----------------------------------------------------------------------------------------------------------------------
function OutputSumFits(const _Tx: TzTx): Boolean;
var
	sum: UInt64;
	i: Integer;
begin
	sum:=0;
	for i:=0 to High(_Tx.Outputs) do
		if not AddFits(sum, _Tx.Outputs[i].Amount) then Exit(False);
	Result:=True;
end;
//----------------------------------------------------------------------------------------------------------------------
// ВХОДЫ
//----------------------------------------------------------------------------------------------------------------------
// Одну монету нельзя потратить и дважды в одном платеже. Второй раз в разных платежах ловит книга монет
function HasSameInputs(const _Tx: TzTx): Boolean;
var
	coins: TArray<TzHash>;
	shared: packed record
		Amount, Index: UInt64;
	end;
	i: Integer;
begin
	SetLength(coins, Length(_Tx.Inputs));
	for i:=0 to High(_Tx.Inputs) do
		case _Tx.Inputs[i].Kind of
			ikCoin: coins[i]:=_Tx.Inputs[i].KeyImage;
			ikShared:
				begin
					// у общей монеты образа нет, её имя — сумма и номер. Хеш от них годится на его место
					shared.Amount:=_Tx.Inputs[i].Amount;
					shared.Index:=_Tx.Inputs[i].Index;
					coins[i]:=HashOf(@shared, SizeOf(shared));
				end;
		end;
	Result:=HasSameKeys(coins);
end;
//----------------------------------------------------------------------------------------------------------------------
function HasRepeatInRing(const _Tx: TzTx): Boolean;
var
	i, k: Integer;
begin
	for i:=0 to High(_Tx.Inputs) do
		// шаг ноль — та же монета ещё раз
		for k:=1 to High(_Tx.Inputs[i].Steps) do
			if _Tx.Inputs[i].Steps[k]=0 then Exit(True);
	Result:=False;
end;
//----------------------------------------------------------------------------------------------------------------------
function IsUnlocked(_Unlock: UInt64; _Height: UInt32; _Time: UInt64): Boolean;
begin
	if _Unlock<LOCK_IS_TIME then Result:=_Height>=_Unlock
	else Result:=_Time+LOCK_SECONDS_AHEAD>=_Unlock;
end;
//----------------------------------------------------------------------------------------------------------------------
function RingFault(const _Input: TzInput; _Book: TzCoinBook; _Height: UInt32; _Time: UInt64; out _Keys: TArray<TzHash>): string;
var
	ring: TArray<UInt32>;
	i: Integer;
	unlock: UInt64;
begin
	if _Input.Steps=nil then Exit('an empty ring');
	ring:=_Input.Ring;
	SetLength(_Keys, Length(ring));
	for i:=0 to High(ring) do
		begin
			if not _Book.FindCoin(_Input.Amount, ring[i], _Keys[i], unlock) then Exit('a ring names a coin that does not exist yet');
			if not IsUnlocked(unlock, _Height, _Time) then Exit('a ring names a coin that is still locked');
		end;
	Result:='';
end;
//----------------------------------------------------------------------------------------------------------------------
// ПОДПИСИ
//----------------------------------------------------------------------------------------------------------------------
function RingSignatureFault(const _Input: TzInput; const _Keys: TArray<TzHash>; const _Signatures: TArray<TzSignature>;
	const _Message: TzHash; _Height: UInt32): string;
begin
	// До этой высоты образ с вредной добавкой не проверяли, и та же монета прошла бы восемь раз. В цепочке таких нет, но правило есть правило
	if (_Height>IMAGE_CHECK_HEIGHT) and not IsInMainGroup(_Input.KeyImage) then Exit('a forged key image');
	if not IsRingRight(_Message, _Input.KeyImage, _Keys, _Signatures) then Exit('a wrong ring signature');
	Result:='';
end;
//----------------------------------------------------------------------------------------------------------------------
function SharedFault(const _Input: TzInput; _Book: TzCoinBook; _Height: UInt32; _Time: UInt64; out _Coin: TzSharedCoin): string;
begin
	if not _Book.FindShared(_Input.Amount, _Input.Index, _Coin) then Exit('a shared coin that does not exist yet');
	if _Coin.IsSpent then Exit('a shared coin is spent twice');
	if not IsUnlocked(_Coin.Unlock, _Height, _Time) then Exit('a shared coin that is still locked');
	if _Input.Signers<>_Coin.Needed then Exit('a wrong number of signatures of a shared coin');
	Result:='';
end;
//----------------------------------------------------------------------------------------------------------------------
// Подписи идут в порядке ключей, но у части ключей подписи может не быть: ключ, к которому подпись не подошла, пропускают
function AreSharedSignaturesRight(const _Coin: TzSharedCoin; const _Signatures: TArray<TzSignature>; const _Message: TzHash): Boolean;
var
	i, done: Integer;
begin
	done:=0;
	for i:=0 to High(_Coin.Keys) do
		if (done<Length(_Signatures)) and IsSignatureRight(_Message, _Coin.Keys[i], _Signatures[done]) then Inc(done);
	Result:=done=Length(_Signatures);
end;
//----------------------------------------------------------------------------------------------------------------------
// ПЛАТЕЖИ
//----------------------------------------------------------------------------------------------------------------------
function TxFault(const _Tx: TzTx): string;
var
	i: Integer;
	sum: UInt64;
begin
	if _Tx.Inputs=nil then Exit('a transaction without inputs');
	sum:=0;
	for i:=0 to High(_Tx.Inputs) do
		begin
			case _Tx.Inputs[i].Kind of
				ikMined: Exit('coins from nothing in an ordinary transaction');
				ikShared: if _Tx.Version<TX_VERSION_MULTISIG then Exit('a shared input in an old transaction');
			end;
			// Вклады с процентами остались от другой монеты, правил для них у Soldo нет
			if (_Tx.Inputs[i].Kind=ikShared) and (_Tx.Inputs[i].Term<>0) then Exit('a deposit');
		end;
	for i:=0 to High(_Tx.Outputs) do
		if (_Tx.Outputs[i].Kind=okShared) and (_Tx.Outputs[i].Term<>0) then Exit('a deposit');

	Result:=OutputsFault(_Tx);
	if Result<>'' then Exit;
	for i:=0 to High(_Tx.Inputs) do
		if not AddFits(sum, _Tx.Inputs[i].Amount) then Exit('the sum of the inputs is too big');
	if not OutputSumFits(_Tx) then Exit('the sum of the outputs is too big');
	if _Tx.InputSum<_Tx.OutputSum then Exit('more coins come out than go in');
	if HasSameInputs(_Tx) then Exit('the same coin twice in one transaction');
end;
//----------------------------------------------------------------------------------------------------------------------
function MinerTxFault(const _Tx: TzTx; _Height: UInt32): string;
begin
	if (Length(_Tx.Inputs)<>1) or (_Tx.Inputs[0].Kind<>ikMined) then Exit('the transaction of the miner has wrong inputs');
	if _Tx.Inputs[0].Height<>_Height then Exit('the transaction of the miner names another height');
	if _Tx.Unlock<>RewardUnlock(_Height) then Exit('the reward is locked for a wrong time');
	Result:=OutputsFault(_Tx);
	if Result<>'' then Exit;
	if not OutputSumFits(_Tx) then Exit('the sum of the outputs is too big');
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
