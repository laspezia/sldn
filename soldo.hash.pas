//----------------------------------------------------------------------------------------------------------------------
// soldo.hash — хеш: отпечаток данных в 32 байта, на котором держится вся цепочка
//----------------------------------------------------------------------------------------------------------------------
// Хеш (Keccak-256) — короткий отпечаток любых данных. Два разных куска с одним хешем найти нельзя, а изменить данные, не изменив хеша, тоже.
// Отсюда три применения:
//
//	имя         платёж и блок зовут по хешу, номеров им никто не раздаёт;
//	цепочка     каждый блок хранит хеш предыдущего. Изменить старый блок — значит переделать все следующие;
//	дерево      хеши всех платежей блока сворачиваются в один (дерево Меркла), и он входит в хеш блока. Подменить платёж нельзя,
//	            а доказать, что он в блоке есть, можно короткой веткой, не показывая остальных.
//
// Этот хеш считается быстро. Медленный, на котором держится добыча (CryptoNight, с перехода — Argon2d), — другой, ему место в отдельном модуле.
//----------------------------------------------------------------------------------------------------------------------
unit soldo.hash;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils;
//----------------------------------------------------------------------------------------------------------------------
type
	// 32 байта. Тем же типом держим открытые ключи и образы ключей: для узла без подписей это просто 32 байта, которые сравнивают
	TzHash = packed record
	public
		class operator Equal(const _A, _B: TzHash): Boolean; inline;
		class operator NotEqual(const _A, _B: TzHash): Boolean; inline;
		function IsZero: Boolean;
		function ToHex: string;
		// начало и конец: для человека, которому нужно узнать, а не переписать
		function Short: string;
		class function FromHex(const _Hex: string): TzHash; static;
		class function TryFromHex(const _Hex: string; out _Hash: TzHash): Boolean; static;
		class function Zero: TzHash; static;
	case Integer of
		0: (Bytes: array[0..31] of Byte);
		1: (Words: array[0..3] of UInt64);
	end;
	PzHash = ^TzHash;
//----------------------------------------------------------------------------------------------------------------------
	// Множество отпечатков: «видели ли мы такой». Цепочка хранит 15 миллионов образов ключей, словарю RTL на это нужно намного больше памяти
	TzHashSet = class
	private const
		CHUNK = 1024;
	private
		FChunks: TArray<TArray<TzHash>>;       // сами хеши, кусками: один массив пришлось бы копировать целиком, когда он растёт
		FSlots: TArray<UInt32>;                // где искать: номер хеша плюс один, ноль — пусто
		FCount: UInt32;
		function Place(const _Hash: TzHash): UInt32;
		procedure Grow;
		function GetItem(_Index: UInt32): PzHash; inline;
	public
		constructor Create;
		// False — такой уже есть
		function Add(const _Hash: TzHash): Boolean;
		function Has(const _Hash: TzHash): Boolean;
		property Count: UInt32 read FCount;
	end;
//----------------------------------------------------------------------------------------------------------------------
function HashOf(_Data: Pointer; _Size: NativeInt): TzHash; overload;
function HashOf(const _Data: TBytes): TzHash; overload;
// хеш двух хешей подряд — один узел дерева
function HashOfPair(const _Left, _Right: TzHash): TzHash;
//----------------------------------------------------------------------------------------------------------------------
// Дерево Меркла: много хешей в один
function TreeRoot(const _Leaves: TArray<TzHash>): TzHash;
// сколько хешей в ветке, которая доказывает место первого листа среди стольких
function TreeDepth(_Leaves: UInt64): Integer;
// Корень, к которому лист приводит по ветке. _Path говорит битами, с какой стороны лист на каждом этаже; без него — всегда слева
function RootFromBranch(const _Branch: TArray<TzHash>; const _Leaf: TzHash; _Path: PzHash = nil): TzHash;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
{$O+}
//----------------------------------------------------------------------------------------------------------------------
uses
	z.crypto.keccak;
//----------------------------------------------------------------------------------------------------------------------
// TzHash
//----------------------------------------------------------------------------------------------------------------------
class operator TzHash.Equal(const _A, _B: TzHash): Boolean;
begin
	Result:=(_A.Words[0]=_B.Words[0]) and (_A.Words[1]=_B.Words[1]) and (_A.Words[2]=_B.Words[2]) and (_A.Words[3]=_B.Words[3]);
end;
//----------------------------------------------------------------------------------------------------------------------
class operator TzHash.NotEqual(const _A, _B: TzHash): Boolean;
begin
	Result:=not (_A=_B);
end;
//----------------------------------------------------------------------------------------------------------------------
class function TzHash.Zero: TzHash;
begin
	FillChar(Result, SizeOf(Result), 0);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzHash.IsZero: Boolean;
begin
	Result:=(Words[0] or Words[1] or Words[2] or Words[3])=0;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzHash.ToHex: string;
const
	DIGITS: array[0..15] of Char = '0123456789abcdef';
var
	i: Integer;
begin
	SetLength(Result, 64);
	for i:=0 to 31 do
		begin
			Result[2*i+1]:=DIGITS[Bytes[i] shr 4];
			Result[2*i+2]:=DIGITS[Bytes[i] and 15];
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzHash.Short: string;
var
	s: string;
begin
	s:=ToHex;
	Result:=Copy(s, 1, 8)+'..'+Copy(s, 57, 8);
end;
//----------------------------------------------------------------------------------------------------------------------
class function TzHash.TryFromHex(const _Hex: string; out _Hash: TzHash): Boolean;
var
	i, v: Integer;
begin
	Result:=False;
	_Hash:=Zero;
	if Length(_Hex)<>64 then Exit;
	for i:=1 to 64 do
		begin
			case _Hex[i] of
				'0'..'9': v:=Ord(_Hex[i])-Ord('0');
				'a'..'f': v:=Ord(_Hex[i])-Ord('a')+10;
				'A'..'F': v:=Ord(_Hex[i])-Ord('A')+10;
			else
				Exit;
			end;
			_Hash.Bytes[(i-1) div 2]:=Byte(_Hash.Bytes[(i-1) div 2] shl 4 or v);
		end;
	Result:=True;
end;
//----------------------------------------------------------------------------------------------------------------------
class function TzHash.FromHex(const _Hex: string): TzHash;
begin
	if not TryFromHex(_Hex, Result) then raise EConvertError.CreateFmt('Not a hash: %s', [_Hex]);
end;
//----------------------------------------------------------------------------------------------------------------------
// TzHashSet
//----------------------------------------------------------------------------------------------------------------------
constructor TzHashSet.Create;
begin
	inherited;
	SetLength(FSlots, 64);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzHashSet.GetItem(_Index: UInt32): PzHash;
begin
	Result:=@FChunks[_Index div CHUNK][_Index mod CHUNK];
end;
//----------------------------------------------------------------------------------------------------------------------
// Клетка с этим хешем или первая пустая после его места. Хеш и так случаен: место — просто его первые байты
function TzHashSet.Place(const _Hash: TzHash): UInt32;
var
	mask, slot: UInt32;
begin
	mask:=UInt32(Length(FSlots)-1);
	Result:=UInt32(_Hash.Words[0]) and mask;
	repeat
		slot:=FSlots[Result];
		if (slot=0) or (GetItem(slot-1)^=_Hash) then Exit;
		Result:=(Result+1) and mask;
	until False;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzHashSet.Grow;
var
	i: UInt32;
	size: Integer;
begin
	size:=Length(FSlots)*2;
	FSlots:=nil;                           // старое место уже не нужно, а новое большое
	SetLength(FSlots, size);
	if FCount>0 then
		for i:=0 to FCount-1 do FSlots[Place(GetItem(i)^)]:=i+1;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzHashSet.Add(const _Hash: TzHash): Boolean;
var
	at: UInt32;
begin
	at:=Place(_Hash);
	Result:=FSlots[at]=0;
	if not Result then Exit;
	if FCount mod CHUNK=0
	then
		begin
			SetLength(FChunks, Length(FChunks)+1);
			SetLength(FChunks[High(FChunks)], CHUNK);
		end;
	GetItem(FCount)^:=_Hash;
	Inc(FCount);
	FSlots[at]:=FCount;
	// полупустая таблица: в тесной искать пришлось бы долго
	if UInt64(FCount)*3>UInt64(Length(FSlots))*2 then Grow;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzHashSet.Has(const _Hash: TzHash): Boolean;
begin
	Result:=FSlots[Place(_Hash)]<>0;
end;
//----------------------------------------------------------------------------------------------------------------------
// ХЕШИ
//----------------------------------------------------------------------------------------------------------------------
function HashOf(_Data: Pointer; _Size: NativeInt): TzHash;
begin
	zKeccak256To(_Data, _Size, @Result);
end;
//----------------------------------------------------------------------------------------------------------------------
function HashOf(const _Data: TBytes): TzHash;
begin
	zKeccak256To(Pointer(_Data), Length(_Data), @Result);
end;
//----------------------------------------------------------------------------------------------------------------------
function HashOfPair(const _Left, _Right: TzHash): TzHash;
var
	pair: array[0..1] of TzHash;
begin
	pair[0]:=_Left;
	pair[1]:=_Right;
	zKeccak256To(@pair, SizeOf(pair), @Result);
end;
//----------------------------------------------------------------------------------------------------------------------
// ДЕРЕВО
//----------------------------------------------------------------------------------------------------------------------
// Листьев редко ровно степень двойки. Здесь лишние сворачивают парами с конца, чтобы осталась степень двойки (меньшая, чем было листьев), а
// дальше идут пары без остатка. У Bitcoin не так: там одинокий лист сворачивают с самим собой.
function TreeRoot(const _Leaves: TArray<TzHash>): TzHash;
var
	level: TArray<TzHash>;
	count, width, whole, i: Integer;
begin
	count:=Length(_Leaves);
	if count=0 then raise EArgumentException.Create('A tree without leaves');
	if count=1 then Exit(_Leaves[0]);
	if count=2 then Exit(HashOfPair(_Leaves[0], _Leaves[1]));

	width:=1;
	while width*2<count do width:=width*2;
	whole:=2*width-count;                  // столько листьев поднимаются на этаж выше как есть
	SetLength(level, width);
	for i:=0 to whole-1 do level[i]:=_Leaves[i];
	for i:=whole to width-1 do level[i]:=HashOfPair(_Leaves[2*i-whole], _Leaves[2*i-whole+1]);
	while width>1 do
		begin
			width:=width div 2;
			for i:=0 to width-1 do level[i]:=HashOfPair(level[2*i], level[2*i+1]);
		end;
	Result:=level[0];
end;
//----------------------------------------------------------------------------------------------------------------------
function TreeDepth(_Leaves: UInt64): Integer;
begin
	Result:=0;
	while _Leaves>1 do
		begin
			_Leaves:=_Leaves shr 1;
			Inc(Result);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
function RootFromBranch(const _Branch: TArray<TzHash>; const _Leaf: TzHash; _Path: PzHash): TzHash;
var
	i: Integer;
	isRight: Boolean;
begin
	Result:=_Leaf;
	for i:=High(_Branch) downto 0 do
		begin
			isRight:=(_Path<>nil) and ((_Path.Bytes[i shr 3] shr (i and 7)) and 1<>0);
			if isRight then Result:=HashOfPair(_Branch[i], Result)
			else Result:=HashOfPair(Result, _Branch[i]);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
