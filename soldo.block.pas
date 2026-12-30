//----------------------------------------------------------------------------------------------------------------------
// soldo.block — блок: страница общей книги, на которой записаны новые платежи
//----------------------------------------------------------------------------------------------------------------------
// Блок говорит: «после такого-то блока (хеш предыдущего) случились такие-то платежи». Самих платежей в нём нет, только их хеши; сами они едут по
// сети и лежат на диске рядом. Особый платёж — платёж майнера (Miner): им он забирает награду и комиссии, и лежит он в блоке целиком.
//
// Порядок событий и есть то, ради чего нужна цепочка: из двух платежей одной монетой прав тот, что раньше, а «раньше» решает только блок.
//
// ХЕШ БЛОКА берут от заголовка, корня дерева всех платежей и внешнего блока (soldo.root). Перед ними — длина этого куска: так вышло у первого
// узла, и теперь иначе нельзя.
//
// ВЕРСИИ. 1 и 2 — первые четыре блока цепочки: время и число майнера лежат в самом блоке, и работа делается прямо для него. С 3 всё это переезжает
// во внешний блок. 4 — то же, 5 — с перехода, другой только медленный хеш.
//----------------------------------------------------------------------------------------------------------------------
unit soldo.block;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils,
	soldo.hash,
	soldo.bytes,
	soldo.tx,
	soldo.root;
//----------------------------------------------------------------------------------------------------------------------
type
	TzBlock = record
		Major, Minor: Byte;
		Time: UInt64;                  // секунды с 1970 года, по часам майнера
		Nonce: UInt32;                 // число, которое майнер подбирал
		Previous: TzHash;
		Root: TzRootBlock;             // пустой у версий 1 и 2
		Miner: TzTx;
		TxHashes: TArray<TzHash>;      // остальные платежи, по порядку
		procedure Read(var _R: TzReader);
		procedure Write(var _W: TzWriter);
		function HasRoot: Boolean; inline;
		function Hash: TzHash;
		// от чего берут медленный хеш
		function WorkData: TBytes;
		// Наш блок без обёртки, одним хешем: его майнер и кладёт меткой во внешний
		function MarkHash: TzHash;
		// Метка внешнего блока действительно наша? Иначе работа сделана не для этого блока
		function IsNamedByRoot: Boolean;
		// высота, как её назвал майнер; ноль, если вход у его платежа не тот
		function Height: UInt32;
		function RootSize: NativeInt;
	private
		procedure WriteHead(var _W: TzWriter);
		procedure WriteBody(var _W: TzWriter);
	end;
//----------------------------------------------------------------------------------------------------------------------
// Первый блок. Его неоткуда получить, он собирается из чисел программы; чужой первый блок — чужая монета
function GenesisBlock: TzBlock;
function GenesisHash: TzHash;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
{$O+}
//----------------------------------------------------------------------------------------------------------------------
uses
	soldo.params;
//----------------------------------------------------------------------------------------------------------------------
var
	GenesisHashValue: TzHash;
//----------------------------------------------------------------------------------------------------------------------
function TzBlock.HasRoot: Boolean;
begin
	Result:=Major>=BLOCK_VERSION_ROOT;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzBlock.Read(var _R: TzReader);
begin
	Major:=_R.Num8;
	// Неизвестная версия — другой порядок байтов, дальше читать бессмысленно
	if Major>BLOCK_VERSION_LAST then raise EzBroken.Create('A block of an unknown version');
	Minor:=_R.Num8;
	if HasRoot
	then
		begin
			Previous:=_R.Hash;
			Root.Read(_R, Time, Nonce);
		end
	else
		begin
			Time:=_R.Num64;
			Previous:=_R.Hash;
			_R.Raw(@Nonce, SizeOf(Nonce));
			Root:=Default(TzRootBlock);
		end;
	Miner.Read(_R);
	TxHashes:=_R.Hashes;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzBlock.WriteHead(var _W: TzWriter);
begin
	_W.Num(Major);
	_W.Num(Minor);
	if not HasRoot then _W.Num(Time);
	_W.Hash(Previous);
	if not HasRoot then _W.Raw(@Nonce, SizeOf(Nonce));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzBlock.Write(var _W: TzWriter);
begin
	WriteHead(_W);
	if HasRoot then Root.Write(_W, Time, Nonce);
	Miner.Write(_W);
	_W.Hashes(TxHashes);
end;
//----------------------------------------------------------------------------------------------------------------------
// Наш блок без обёртки: заголовок, корень всех платежей, их число
procedure TzBlock.WriteBody(var _W: TzWriter);
begin
	WriteHead(_W);
	_W.Hash(TreeRoot([Miner.Hash]+TxHashes));
	_W.Num(Length(TxHashes)+1);
end;
//----------------------------------------------------------------------------------------------------------------------
// Хеш куска вместе с его длиной
function HashWithSize(var _W: TzWriter): TzHash;
var
	whole: TzWriter;
begin
	whole.Clear;
	whole.Blob(_W.ToBytes);
	Result:=whole.ToHash;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzBlock.Hash: TzHash;
var
	w: TzWriter;
begin
	w.Clear;
	WriteBody(w);
	if HasRoot then Root.WriteForHash(w, Time, Nonce);
	Result:=HashWithSize(w);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzBlock.WorkData: TBytes;
var
	w: TzWriter;
begin
	w.Clear;
	if HasRoot then Root.WriteWork(w, Time, Nonce) else WriteBody(w);
	Result:=w.ToBytes;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzBlock.MarkHash: TzHash;
var
	w: TzWriter;
begin
	w.Clear;
	WriteBody(w);
	Result:=HashWithSize(w);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzBlock.IsNamedByRoot: Boolean;
var
	mark, path: TzHash;
	depth: UInt64;
begin
	if not HasRoot then Exit(True);
	if not Root.FindMark(mark, depth) then Exit(False);
	// Место в дереве монет у каждой своё, его задаёт хеш её первого блока: две монеты не встанут на одно место случайно
	path:=GenesisHash;
	Result:=RootFromBranch(Root.ChainBranch, MarkHash, @path)=mark;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzBlock.Height: UInt32;
begin
	if (Length(Miner.Inputs)=1) and (Miner.Inputs[0].Kind=ikMined) then Result:=Miner.Inputs[0].Height else Result:=0;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzBlock.RootSize: NativeInt;
var
	w: TzWriter;
begin
	if not HasRoot then Exit(0);
	w.Clear;
	Root.Write(w, Time, Nonce);
	Result:=w.Size;
end;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
function GenesisBlock: TzBlock;
var
	r: TzReader;
	data: TBytes;
begin
	Result:=Default(TzBlock);
	Result.Major:=1;
	Result.Nonce:=GENESIS_NONCE;
	data:=HexToBytes(GENESIS_TX);
	r:=TzReader.Create(data);
	Result.Miner.Read(r);
end;
//----------------------------------------------------------------------------------------------------------------------
function GenesisHash: TzHash;
begin
	Result:=GenesisHashValue;
end;
//----------------------------------------------------------------------------------------------------------------------
initialization
	GenesisHashValue:=GenesisBlock.Hash;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
