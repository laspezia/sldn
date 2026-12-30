//----------------------------------------------------------------------------------------------------------------------
// soldo.tx — платёж (transaction): какие монеты тратятся и какие появляются вместо них
//----------------------------------------------------------------------------------------------------------------------
// Счетов с остатками в цепочке нет. Есть только монеты: у каждой своя сумма и свой одноразовый ключ. Платёж берёт несколько монет (входы),
// уничтожает их и создаёт новые (выходы). Сумма входов не меньше суммы выходов; разница — комиссия, её забирает майнер.
//
// ВЫХОД — новая монета: сумма и одноразовый открытый ключ. Адреса получателя в ней нет: отправитель выводит ключ из адреса и случайного числа, и
// узнать «это мне» может только получатель своим закрытым ключом. Монета получает номер среди монет ТОЙ ЖЕ суммы: первая монета в 1 SLD —
// номер 0, вторая — номер 1. Поэтому сумму дробят на круглые части (1, 2 … 9, 10, 20 …): чем больше одинаковых монет, тем легче в них затеряться.
//
// ВХОД не говорит, какая монета тратится. Он называет кольцо — несколько монет одной суммы, своя среди чужих, — и подпись доказывает только,
// что подписал хозяин одной из них. Чтобы ту же монету не потратили второй раз, вход несёт образ ключа: по монете он всегда один и тот же, а
// монету по нему не найти. Узел помнит все образы, и повтор — отказ.
//
// Особый вход — у платежа майнера: монет он не тратит, вместо них стоит высота блока. Высота же и делает хеши таких платежей разными.
//
// Есть ещё общие монеты (несколько ключей, нужно несколько подписей) и вклады со сроком. Soldo достался код монеты, где они были; в нашей цепочке
// не встретилось ни одной, но прочесть их узел обязан: чужой блок с такой монетой правил не нарушает. Вклады запрещены.
//----------------------------------------------------------------------------------------------------------------------
unit soldo.tx;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils,
	soldo.hash,
	soldo.bytes;
//----------------------------------------------------------------------------------------------------------------------
type
	TzSignature = packed record
		Bytes: array[0..63] of Byte;
	end;
//----------------------------------------------------------------------------------------------------------------------
	TzInputKind = (
		ikMined,                       // из ничего: платёж майнера
		ikCoin,                        // обычная монета, спрятанная в кольце
		ikShared                       // общая монета, названа прямо
	);
	TzInput = record
		Kind: TzInputKind;
		Height: UInt32;                // ikMined: высота блока
		Amount: UInt64;                // ikCoin и ikShared: сумма видна всем
		Steps: TArray<UInt32>;         // ikCoin: кольцо. Первое число — номер монеты, каждое следующее — шаг от предыдущей: так короче
		KeyImage: TzHash;              // ikCoin
		Signers: Byte;                 // ikShared: сколько подписей
		Index: UInt32;                 // ikShared: номер монеты
		Term: UInt32;                  // ikShared: срок вклада, у нас всегда ноль
		// номера монет кольца, уже без шагов
		function Ring: TArray<UInt32>;
		// у каждого входа свои подписи: по одной на монету кольца
		function SignatureCount: Integer;
	end;
//----------------------------------------------------------------------------------------------------------------------
	TzOutputKind = (okCoin, okShared);
	TzOutput = record
		Kind: TzOutputKind;
		Amount: UInt64;
		Key: TzHash;                   // okCoin: одноразовый ключ
		Keys: TArray<TzHash>;          // okShared
		Needed: Byte;                  // okShared: скольких подписей хватит
		Term: UInt32;                  // okShared: срок вклада
	end;
//----------------------------------------------------------------------------------------------------------------------
	TzTx = record
		Version: Byte;
		Unlock: UInt64;                // раньше этой высоты (или времени) новые монеты не потратить
		Inputs: TArray<TzInput>;
		Outputs: TArray<TzOutput>;
		Extra: TBytes;                 // разное, о чём правила почти ничего не говорят: soldo.extra
		Signatures: TArray<TArray<TzSignature>>;
		procedure Read(var _R: TzReader);
		procedure Write(var _W: TzWriter);
		// Всё, кроме подписей: его хеш и подписывают. Подписать вместе с подписью нельзя — её ещё нет
		procedure ReadPrefix(var _R: TzReader);
		procedure WritePrefix(var _W: TzWriter);
		procedure ReadSignatures(var _R: TzReader);
		procedure WriteSignatures(var _W: TzWriter);
		// имя платежа
		function Hash: TzHash;
		function PrefixHash: TzHash;
		function Size: NativeInt;
		// Суммы. Переполнение ловят правила (soldo.rules), здесь сложение идёт по модулю 2^64, как и в C++-узле
		function InputSum: UInt64;
		function OutputSum: UInt64;
	end;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
{$O+}
{$Q-}
{$R-}
//----------------------------------------------------------------------------------------------------------------------
uses
	soldo.params;
//----------------------------------------------------------------------------------------------------------------------
const
	// метки перед входом и выходом: по ним читатель узнаёт, что дальше
	TAG_MINED = $FF;
	TAG_COIN = $02;
	TAG_SHARED = $03;
//----------------------------------------------------------------------------------------------------------------------
// TzInput
//----------------------------------------------------------------------------------------------------------------------
function TzInput.Ring: TArray<UInt32>;
var
	i: Integer;
begin
	Result:=Copy(Steps);
	for i:=1 to High(Result) do Result[i]:=Result[i-1]+Result[i];
end;
//----------------------------------------------------------------------------------------------------------------------
function TzInput.SignatureCount: Integer;
begin
	case Kind of
		ikCoin: Result:=Length(Steps);
		ikShared: Result:=Signers;
	else
		Result:=0;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure ReadInput(var _R: TzReader; out _Input: TzInput);
var
	i: Integer;
begin
	case _R.Tag of
		TAG_MINED:
			begin
				_Input.Kind:=ikMined;
				_Input.Height:=_R.Num32;
			end;
		TAG_COIN:
			begin
				_Input.Kind:=ikCoin;
				_Input.Amount:=_R.Num64;
				SetLength(_Input.Steps, _R.Count);
				for i:=0 to High(_Input.Steps) do _Input.Steps[i]:=_R.Num32;
				_Input.KeyImage:=_R.Hash;
			end;
		TAG_SHARED:
			begin
				_Input.Kind:=ikShared;
				_Input.Amount:=_R.Num64;
				_Input.Signers:=_R.Num8;
				_Input.Index:=_R.Num32;
				_Input.Term:=_R.Num32;
			end;
	else
		raise EzBroken.Create('An input of an unknown kind');
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure WriteInput(var _W: TzWriter; const _Input: TzInput);
var
	step: UInt32;
begin
	case _Input.Kind of
		ikMined:
			begin
				_W.Tag(TAG_MINED);
				_W.Num(_Input.Height);
			end;
		ikCoin:
			begin
				_W.Tag(TAG_COIN);
				_W.Num(_Input.Amount);
				_W.Num(Length(_Input.Steps));
				for step in _Input.Steps do _W.Num(step);
				_W.Hash(_Input.KeyImage);
			end;
		ikShared:
			begin
				_W.Tag(TAG_SHARED);
				_W.Num(_Input.Amount);
				_W.Num(_Input.Signers);
				_W.Num(_Input.Index);
				_W.Num(_Input.Term);
			end;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure ReadOutput(var _R: TzReader; out _Output: TzOutput);
begin
	_Output.Amount:=_R.Num64;
	case _R.Tag of
		TAG_COIN:
			begin
				_Output.Kind:=okCoin;
				_Output.Key:=_R.Hash;
			end;
		TAG_SHARED:
			begin
				_Output.Kind:=okShared;
				_Output.Keys:=_R.Hashes;
				_Output.Needed:=_R.Num8;
				_Output.Term:=_R.Num32;
			end;
	else
		raise EzBroken.Create('An output of an unknown kind');
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure WriteOutput(var _W: TzWriter; const _Output: TzOutput);
begin
	_W.Num(_Output.Amount);
	case _Output.Kind of
		okCoin:
			begin
				_W.Tag(TAG_COIN);
				_W.Hash(_Output.Key);
			end;
		okShared:
			begin
				_W.Tag(TAG_SHARED);
				_W.Hashes(_Output.Keys);
				_W.Num(_Output.Needed);
				_W.Num(_Output.Term);
			end;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// TzTx
//----------------------------------------------------------------------------------------------------------------------
procedure TzTx.ReadPrefix(var _R: TzReader);
var
	i, count: Integer;
begin
	Version:=_R.Num8;
	Unlock:=_R.Num64;
	// самый короткий вход — метка и высота, самый короткий выход — сумма, метка и пустая общая монета
	Inputs:=nil;
	count:=_R.Count(2);
	for i:=0 to count-1 do
		begin
			if i=Length(Inputs) then SetLength(Inputs, GrownCount(i, count));
			ReadInput(_R, Inputs[i]);
		end;
	Outputs:=nil;
	count:=_R.Count(5);
	for i:=0 to count-1 do
		begin
			if i=Length(Outputs) then SetLength(Outputs, GrownCount(i, count));
			ReadOutput(_R, Outputs[i]);
		end;
	Extra:=_R.Blob;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzTx.WritePrefix(var _W: TzWriter);
var
	i: Integer;
begin
	_W.Num(Version);
	_W.Num(Unlock);
	_W.Num(Length(Inputs));
	for i:=0 to High(Inputs) do WriteInput(_W, Inputs[i]);
	_W.Num(Length(Outputs));
	for i:=0 to High(Outputs) do WriteOutput(_W, Outputs[i]);
	_W.Blob(Extra);
end;
//----------------------------------------------------------------------------------------------------------------------
// Подписи идут подряд, без единой длины: сколько их, уже сказали входы
procedure TzTx.ReadSignatures(var _R: TzReader);
var
	i, n: Integer;
begin
	Signatures:=nil;
	SetLength(Signatures, Length(Inputs));
	for i:=0 to High(Inputs) do
		begin
			n:=Inputs[i].SignatureCount;
			if NativeInt(n)*SizeOf(TzSignature)>_R.Left then raise EzBroken.Create('Signatures are missing');
			SetLength(Signatures[i], n);
			_R.Raw(Pointer(Signatures[i]), NativeInt(n)*SizeOf(TzSignature));
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzTx.WriteSignatures(var _W: TzWriter);
var
	i: Integer;
begin
	for i:=0 to High(Signatures) do _W.Raw(Pointer(Signatures[i]), NativeInt(Length(Signatures[i]))*SizeOf(TzSignature));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzTx.Read(var _R: TzReader);
begin
	ReadPrefix(_R);
	if Version>TX_VERSION_LAST then raise EzBroken.Create('A transaction of an unknown version');
	ReadSignatures(_R);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzTx.Write(var _W: TzWriter);
begin
	WritePrefix(_W);
	WriteSignatures(_W);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzTx.Hash: TzHash;
var
	w: TzWriter;
begin
	w.Clear;
	Write(w);
	Result:=w.ToHash;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzTx.PrefixHash: TzHash;
var
	w: TzWriter;
begin
	w.Clear;
	WritePrefix(w);
	Result:=w.ToHash;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzTx.Size: NativeInt;
var
	w: TzWriter;
begin
	w.Clear;
	Write(w);
	Result:=w.Size;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzTx.InputSum: UInt64;
var
	i: Integer;
begin
	Result:=0;
	for i:=0 to High(Inputs) do
		if Inputs[i].Kind<>ikMined then Inc(Result, Inputs[i].Amount);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzTx.OutputSum: UInt64;
var
	i: Integer;
begin
	Result:=0;
	for i:=0 to High(Outputs) do Inc(Result, Outputs[i].Amount);
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
