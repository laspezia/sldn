//----------------------------------------------------------------------------------------------------------------------
// soldo.root — внешний блок: чужая обёртка, для которой на самом деле делается работа
//----------------------------------------------------------------------------------------------------------------------
// Добыть блок — значит перебирать числа, пока медленный хеш блока не выйдет достаточно маленьким. Работа, сделанная для одной монеты, может
// заодно пойти другой: в блок большой сети кладут метку — хеш нашего блока, и перебирают хеш большого. Нашли — блок принимает та сеть, до чьей
// сложности дотянули, а может, и обе. Это совместная добыча (merge mining), Soldo достался её задел: с версии 3 каждый наш блок везёт внутри себя
// внешний. Настоящей второй сети за ним нет, обёртку делает сам майнер, но форма обязательна.
//
// Доказательство читается по цепочке:
//
//	хеш внешнего блока мал  →  в нём корень его платежей  →  по ветке к корню приходит платёж его майнера  →  в «разном» этого
//	платежа метка  →  метка равна хешу нашего блока
//
// Пустой внешний блок (один платёж, ветки пустые) — обычный случай. Ветки нужны, когда внешний блок настоящий: тогда его платежей
// много, а сами они сюда не едут — хватает дороги от нужного листа до корня.
//
// Время и подобранное число тоже живут здесь: у нашего блока с версии 3 своих нет.
//
// Отдельная обуза — платёж майнера версии 2, как у Monero с 2017 года: у него другие подписи (RingCT) и имя считается из трёх хешей. Нам их
// содержимое безразлично, но прочесть такой блок надо в точности: длины этих подписей нигде не записаны, они следуют из числа входов и выходов.
//----------------------------------------------------------------------------------------------------------------------
unit soldo.root;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils,
	soldo.hash,
	soldo.bytes,
	soldo.tx;
//----------------------------------------------------------------------------------------------------------------------
type
	// Платёж майнера внешнего блока
	TzRootTx = record
	private
		procedure ReadRingCt(var _R: TzReader);
	public
		Tx: TzTx;
		// Только у версии 2: подписи двумя кусками, байты как есть. Хеш берут от каждого куска
		RingCtBase: TBytes;
		RingCtRest: TBytes;
		procedure Read(var _R: TzReader);
		procedure Write(var _W: TzWriter);
		function Hash: TzHash;
	end;
//----------------------------------------------------------------------------------------------------------------------
	TzRootBlock = record
		Major, Minor: Byte;
		Previous: TzHash;              // предыдущий блок внешней сети. Мы его не проверяем и проверить не можем
		TxCount: Word;                 // сколько платежей во внешнем блоке
		MinerBranch: TArray<TzHash>;   // дорога от платежа майнера к корню всех платежей
		Miner: TzRootTx;
		ChainBranch: TArray<TzHash>;   // дорога от нашего блока к метке: в одной метке может быть несколько монет
		// Время и число принадлежат нашему блоку (soldo.block), а лежат здесь
		procedure Read(var _R: TzReader; out _Time: UInt64; out _Nonce: UInt32);
		procedure Write(var _W: TzWriter; _Time: UInt64; _Nonce: UInt32);
		// То, от чего берут медленный хеш: вместо платежей — один их корень
		procedure WriteWork(var _W: TzWriter; _Time: UInt64; _Nonce: UInt32);
		// То же и всё остальное: это входит в хеш нашего блока
		procedure WriteForHash(var _W: TzWriter; _Time: UInt64; _Nonce: UInt32);
		// Метка в «разном» платежа майнера: корень и высота дерева монет. False — метки нет
		function FindMark(out _Root: TzHash; out _Depth: UInt64): Boolean;
	private
		procedure WriteHead(var _W: TzWriter; _Time: UInt64; _Nonce: UInt32);
		procedure WriteTail(var _W: TzWriter);
	end;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
{$O+}
//----------------------------------------------------------------------------------------------------------------------
uses
	soldo.extra;
//----------------------------------------------------------------------------------------------------------------------
const
	RCT_NONE = 0;                          // у платежа майнера подписывать нечего
	RCT_FULL = 1;
	RCT_SIMPLE = 2;
	// доказательство, что сумма выхода не отрицательна: 64 бита, на каждый бит — четыре числа по 32 байта, и одно общее
	RCT_RANGE_SIZE = (64+64+1+64)*32;
	MAX_MARK_DEPTH = 256;
//----------------------------------------------------------------------------------------------------------------------
// TzRootTx
//----------------------------------------------------------------------------------------------------------------------
procedure TzRootTx.ReadRingCt(var _R: TzReader);
var
	w: TzWriter;
	kind: Byte;
	inputs, outputs, signers, rows, columns: UInt64;
	size: UInt64;
	i: UInt64;
begin
	inputs:=Length(Tx.Inputs);
	outputs:=Length(Tx.Outputs);
	w.Clear;
	kind:=_R.Num8;
	w.Num(kind);
	if kind=RCT_NONE
	then
		begin
			RingCtBase:=w.ToBytes;
			Exit;
		end;
	if not (kind in [RCT_FULL, RCT_SIMPLE]) then raise EzBroken.Create('Unknown signatures of the root transaction');

	// первый кусок: комиссия, скрытые суммы входов, скрытые суммы и маски выходов
	w.Num(_R.Num64);
	size:=outputs*(64+32);
	if kind=RCT_SIMPLE then Inc(size, inputs*32);
	if size>UInt64(_R.Left) then raise EzBroken.Create('The data ends too early');
	RingCtBase:=w.ToBytes;
	SetLength(RingCtBase, NativeUInt(w.Size)+size);
	_R.Raw(@RingCtBase[w.Size], size);

	// второй кусок: доказательства сумм и кольцевые подписи
	if kind=RCT_SIMPLE then signers:=inputs else signers:=1;
	// Столько же подписей, сколько выходов, — случайность C++-кода, а не смысл; но другой блок он не примет, а мы обязаны отвечать так же.
	// Узлы до сборки 785 на блоке, где подписей больше, падали: место выделяли под выходы, а писали подписи
	if signers<>outputs then raise EzBroken.Create('Wrong number of signatures of the root transaction');
	rows:=1;
	if Tx.Inputs[0].Kind=ikCoin then rows:=Length(Tx.Inputs[0].Steps);
	if kind=RCT_SIMPLE then columns:=2 else columns:=inputs+1;
	size:=outputs*RCT_RANGE_SIZE;
	i:=0;
	while (i<signers) and (size<=UInt64(_R.Left)) do
		begin
			// rows и columns не больше размера данных, их произведение в 64 бита помещается
			Inc(size, rows*columns*32+32);
			Inc(i);
		end;
	if size>UInt64(_R.Left) then raise EzBroken.Create('The data ends too early');
	SetLength(RingCtRest, size);
	_R.Raw(Pointer(RingCtRest), size);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzRootTx.Read(var _R: TzReader);
begin
	RingCtBase:=nil;
	RingCtRest:=nil;
	Tx.ReadPrefix(_R);
	if Tx.Version<2 then Tx.ReadSignatures(_R)
	else
		begin
			Tx.Signatures:=nil;
			if Tx.Inputs<>nil then ReadRingCt(_R);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzRootTx.Write(var _W: TzWriter);
begin
	Tx.WritePrefix(_W);
	Tx.WriteSignatures(_W);
	_W.Raw(Pointer(RingCtBase), Length(RingCtBase));
	_W.Raw(Pointer(RingCtRest), Length(RingCtRest));
end;
//----------------------------------------------------------------------------------------------------------------------
function TzRootTx.Hash: TzHash;
var
	parts: array[0..2] of TzHash;
	nothing: TBytes;
begin
	if Tx.Version<2 then Exit(Tx.Hash);
	parts[0]:=Tx.PrefixHash;
	if RingCtBase<>nil then parts[1]:=HashOf(RingCtBase)
	else
		begin
			nothing:=[RCT_NONE];
			parts[1]:=HashOf(nothing);
		end;
	if RingCtRest<>nil then parts[2]:=HashOf(RingCtRest) else parts[2]:=TzHash.Zero;
	Result:=HashOf(@parts, SizeOf(parts));
end;
//----------------------------------------------------------------------------------------------------------------------
// TzRootBlock
//----------------------------------------------------------------------------------------------------------------------
function TzRootBlock.FindMark(out _Root: TzHash; out _Depth: UInt64): Boolean;
var
	field: TzExtraField;
begin
	Result:=TzExtra.Parse(Miner.Tx.Extra).Find(ekMergeMark, field);
	_Root:=field.Hash;
	_Depth:=field.Number;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzRootBlock.Read(var _R: TzReader; out _Time: UInt64; out _Nonce: UInt32);
var
	mark: TzHash;
	depth: UInt64;
begin
	Major:=_R.Num8;
	Minor:=_R.Num8;
	_Time:=_R.Num64;
	Previous:=_R.Hash;
	_R.Raw(@_Nonce, SizeOf(_Nonce));
	// Число приходит любым, а помнит узел его младшие 16 бит — так с первого узла сети
	TxCount:=Word(_R.Num64);
	if TxCount=0 then raise EzBroken.Create('The root block is empty');
	SetLength(MinerBranch, TreeDepth(TxCount));
	_R.Raw(Pointer(MinerBranch), Length(MinerBranch)*SizeOf(TzHash));
	Miner.Read(_R);
	if not FindMark(mark, depth) then raise EzBroken.Create('The root block has no mark of ours');
	if depth>MAX_MARK_DEPTH then raise EzBroken.Create('The mark in the root block is too deep');
	if depth*SizeOf(TzHash)>UInt64(_R.Left) then raise EzBroken.Create('The data ends too early');
	SetLength(ChainBranch, depth);
	_R.Raw(Pointer(ChainBranch), Length(ChainBranch)*SizeOf(TzHash));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzRootBlock.WriteHead(var _W: TzWriter; _Time: UInt64; _Nonce: UInt32);
begin
	_W.Num(Major);
	_W.Num(Minor);
	_W.Num(_Time);
	_W.Hash(Previous);
	_W.Raw(@_Nonce, SizeOf(_Nonce));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzRootBlock.WriteTail(var _W: TzWriter);
begin
	// длин у веток нет: одна следует из числа платежей, другая — из метки
	_W.Raw(Pointer(MinerBranch), Length(MinerBranch)*SizeOf(TzHash));
	Miner.Write(_W);
	_W.Raw(Pointer(ChainBranch), Length(ChainBranch)*SizeOf(TzHash));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzRootBlock.Write(var _W: TzWriter; _Time: UInt64; _Nonce: UInt32);
begin
	WriteHead(_W, _Time, _Nonce);
	_W.Num(TxCount);
	WriteTail(_W);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzRootBlock.WriteWork(var _W: TzWriter; _Time: UInt64; _Nonce: UInt32);
begin
	WriteHead(_W, _Time, _Nonce);
	_W.Hash(RootFromBranch(MinerBranch, Miner.Hash));
	_W.Num(TxCount);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzRootBlock.WriteForHash(var _W: TzWriter; _Time: UInt64; _Nonce: UInt32);
begin
	WriteWork(_W, _Time, _Nonce);
	WriteTail(_W);
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
