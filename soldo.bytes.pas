//----------------------------------------------------------------------------------------------------------------------
// soldo.bytes — байты: как числа и списки лежат в блоке, на диске и в сети
//----------------------------------------------------------------------------------------------------------------------
// Блок и платёж — это не записи Delphi, а строгая последовательность байтов: от неё берут хеш, и лишний ноль дал бы другой хеш. Правил три:
//
//	число     — по 7 бит на байт, младшие вперёд; старший бит байта говорит «ещё не всё» (varint). Мелкие числа, а их большинство,
//	            занимают один байт;
//	список    — сколько элементов, потом они сами;
//	хеш, ключ, подпись — байты как есть, без длины: размер и так известен.
//
// Байты приходят от чужих людей. Поэтому читатель проверяет каждый шаг: длина — это только обещание, и память выделяют под то, что действительно
// лежит дальше, а не под обещанное. Одно и то же число нельзя записать двумя способами (лишние нули отвергаются): иначе у одного платежа было бы
// два хеша, два имени.
//----------------------------------------------------------------------------------------------------------------------
unit soldo.bytes;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils,
	soldo.hash;
//----------------------------------------------------------------------------------------------------------------------
type
	// Байты не складываются в то, что обещали. Обычное дело для чужого блока: узел его отвергает и живёт дальше
	EzBroken = class(Exception);
//----------------------------------------------------------------------------------------------------------------------
	// Читает подряд из памяти, которую держит кто-то другой
	TzReader = record
	private
		FAt, FEnd: PByte;
		FStart: PByte;
		function Varint(_Bits: Integer): UInt64;
		function GetPosition: NativeInt;
		function GetLeft: NativeInt;
	public
		class function Create(_Data: Pointer; _Size: NativeInt): TzReader; overload; static;
		class function Create(const _Data: TBytes): TzReader; overload; static;
		procedure Raw(_Target: Pointer; _Size: NativeInt);
		procedure Skip(_Size: UInt64);
		// байт как есть, а не число: метки и длины старых полей
		function Tag: Byte;
		// числа. Чем уже число, тем короче самая длинная запись, поэтому у каждой ширины свой предел
		function Num8: Byte;
		function Num32: UInt32;
		function Num64: UInt64;
		function Hash: TzHash;
		// Сколько элементов в списке. Каждый займёт хотя бы _ItemSize байт, поэтому обещать больше, чем поместится, — обман
		function Count(_ItemSize: Integer = 1): Integer;
		function Hashes: TArray<TzHash>;
		// длина и столько байтов
		function Blob: TBytes;
		function IsEnd: Boolean;
		property Position: NativeInt read GetPosition;
		property Left: NativeInt read GetLeft;
	end;
//----------------------------------------------------------------------------------------------------------------------
	// Пишет те же вещи тем же порядком. Память растёт сама и живёт до следующего Clear: на миллионах блоков это заметно
	TzWriter = record
	private
		FData: TBytes;
		FSize: NativeInt;
		procedure Need(_Size: NativeInt);
	public
		procedure Clear;
		procedure Raw(_Source: Pointer; _Size: NativeInt);
		procedure Tag(_Value: Byte);
		procedure Num(_Value: UInt64);
		procedure Hash(const _Hash: TzHash);
		procedure Hashes(const _Hashes: TArray<TzHash>);
		procedure Blob(const _Data: TBytes);
		function ToBytes: TBytes;
		function ToHash: TzHash;
		// для сравнения с тем, что лежит на диске
		function IsSame(_Data: Pointer; _Size: NativeInt): Boolean;
		property Size: NativeInt read FSize;
	end;
//----------------------------------------------------------------------------------------------------------------------
// До какой длины продлить список, в котором уже _Count элементов, а обещано _Promised. Элемент в памяти в десятки раз больше, чем в байтах: выделить
// сразу всё обещанное — значит дать чужому занять гигабайт пустым обещанием. Список растёт, пока элементы действительно приходят
function GrownCount(_Count, _Promised: Integer): Integer;
// сколько байтов займёт число
function NumSize(_Value: UInt64): Integer;
function BytesToHex(const _Data: TBytes): string;
function HexToBytes(const _Hex: string): TBytes;
// False — не байты, записанные цифрами
function TryHexToBytes(const _Hex: string; out _Data: TBytes): Boolean;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
{$O+}
//----------------------------------------------------------------------------------------------------------------------
const
	// больше этого C++-узел не читает, сколько бы ни лежало дальше
	MAX_COUNT = 1073741824;
//----------------------------------------------------------------------------------------------------------------------
// TzReader
//----------------------------------------------------------------------------------------------------------------------
class function TzReader.Create(_Data: Pointer; _Size: NativeInt): TzReader;
begin
	Result.FStart:=_Data;
	Result.FAt:=_Data;
	Result.FEnd:=Result.FAt+_Size;
end;
//----------------------------------------------------------------------------------------------------------------------
class function TzReader.Create(const _Data: TBytes): TzReader;
begin
	Result:=Create(Pointer(_Data), Length(_Data));
end;
//----------------------------------------------------------------------------------------------------------------------
function TzReader.GetPosition: NativeInt;
begin
	Result:=FAt-FStart;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzReader.GetLeft: NativeInt;
begin
	Result:=FEnd-FAt;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzReader.IsEnd: Boolean;
begin
	Result:=FAt=FEnd;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzReader.Raw(_Target: Pointer; _Size: NativeInt);
begin
	if (_Size<0) or (_Size>Left) then raise EzBroken.Create('The data ends too early');
	Move(FAt^, _Target^, _Size);
	Inc(FAt, _Size);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzReader.Skip(_Size: UInt64);
begin
	if _Size>UInt64(Left) then raise EzBroken.Create('The data ends too early');
	Inc(FAt, _Size);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzReader.Tag: Byte;
begin
	if FAt=FEnd then raise EzBroken.Create('The data ends too early');
	Result:=FAt^;
	Inc(FAt);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzReader.Varint(_Bits: Integer): UInt64;
var
	shift: Integer;
	piece: Byte;
begin
	Result:=0;
	shift:=0;
	repeat
		piece:=Tag;
		// последний байт длинного числа: в нём поместится уже не семь бит, а сколько осталось до ширины
		if (shift>_Bits-7) and (piece>=1 shl (_Bits-shift)) then raise EzBroken.Create('A number is too big');
		Result:=Result or (UInt64(piece and $7F) shl shift);
		if piece and $80=0
		then
			begin
				if (piece=0) and (shift<>0) then raise EzBroken.Create('A number has extra zeros');
				Exit;
			end;
		Inc(shift, 7);
	until False;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzReader.Num8: Byte;
begin
	Result:=Byte(Varint(8));
end;
//----------------------------------------------------------------------------------------------------------------------
function TzReader.Num32: UInt32;
begin
	Result:=UInt32(Varint(32));
end;
//----------------------------------------------------------------------------------------------------------------------
function TzReader.Num64: UInt64;
begin
	Result:=Varint(64);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzReader.Hash: TzHash;
begin
	Raw(@Result, SizeOf(Result));
end;
//----------------------------------------------------------------------------------------------------------------------
function TzReader.Count(_ItemSize: Integer): Integer;
var
	n: UInt64;
begin
	n:=Num64;
	if n>MAX_COUNT then raise EzBroken.Create('A list is too long');
	if n*UInt64(_ItemSize)>UInt64(Left) then raise EzBroken.Create('A list is longer than the data');
	Result:=Integer(n);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzReader.Hashes: TArray<TzHash>;
begin
	SetLength(Result, Count(SizeOf(TzHash)));
	Raw(Pointer(Result), Length(Result)*SizeOf(TzHash));
end;
//----------------------------------------------------------------------------------------------------------------------
function TzReader.Blob: TBytes;
begin
	SetLength(Result, Count);
	Raw(Pointer(Result), Length(Result));
end;
//----------------------------------------------------------------------------------------------------------------------
// TzWriter
//----------------------------------------------------------------------------------------------------------------------
procedure TzWriter.Clear;
begin
	FSize:=0;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzWriter.Need(_Size: NativeInt);
begin
	if FSize+_Size>Length(FData) then SetLength(FData, (FSize+_Size)*2+256);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzWriter.Raw(_Source: Pointer; _Size: NativeInt);
begin
	if _Size=0 then Exit;
	Need(_Size);
	Move(_Source^, FData[FSize], _Size);
	Inc(FSize, _Size);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzWriter.Tag(_Value: Byte);
begin
	Need(1);
	FData[FSize]:=_Value;
	Inc(FSize);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzWriter.Num(_Value: UInt64);
begin
	Need(10);
	while _Value>=$80 do
		begin
			FData[FSize]:=Byte(_Value) or $80;
			Inc(FSize);
			_Value:=_Value shr 7;
		end;
	FData[FSize]:=Byte(_Value);
	Inc(FSize);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzWriter.Hash(const _Hash: TzHash);
begin
	Raw(@_Hash, SizeOf(_Hash));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzWriter.Hashes(const _Hashes: TArray<TzHash>);
begin
	Num(Length(_Hashes));
	Raw(Pointer(_Hashes), Length(_Hashes)*SizeOf(TzHash));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzWriter.Blob(const _Data: TBytes);
begin
	Num(Length(_Data));
	Raw(Pointer(_Data), Length(_Data));
end;
//----------------------------------------------------------------------------------------------------------------------
function TzWriter.ToBytes: TBytes;
begin
	Result:=Copy(FData, 0, FSize);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzWriter.ToHash: TzHash;
begin
	Result:=HashOf(Pointer(FData), FSize);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzWriter.IsSame(_Data: Pointer; _Size: NativeInt): Boolean;
begin
	Result:=(_Size=FSize) and ((_Size=0) or CompareMem(_Data, Pointer(FData), _Size));
end;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
function GrownCount(_Count, _Promised: Integer): Integer;
begin
	Result:=_Promised;
	if _Promised-_Count>_Count+64 then Result:=2*_Count+64;
end;
//----------------------------------------------------------------------------------------------------------------------
function NumSize(_Value: UInt64): Integer;
begin
	Result:=1;
	while _Value>=$80 do
		begin
			_Value:=_Value shr 7;
			Inc(Result);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
function BytesToHex(const _Data: TBytes): string;
var
	b: Byte;
begin
	Result:='';
	for b in _Data do Result:=Result+LowerCase(IntToHex(b, 2));
end;
//----------------------------------------------------------------------------------------------------------------------
function HexToBytes(const _Hex: string): TBytes;
var
	i: Integer;
begin
	if Odd(Length(_Hex)) then raise EConvertError.Create('Half a byte at the end');
	SetLength(Result, Length(_Hex) div 2);
	for i:=0 to High(Result) do Result[i]:=Byte(StrToInt('$'+Copy(_Hex, 2*i+1, 2)));
end;
//----------------------------------------------------------------------------------------------------------------------
function TryHexToBytes(const _Hex: string; out _Data: TBytes): Boolean;
var
	i, digit: Integer;
begin
	_Data:=nil;
	Result:=False;
	if Odd(Length(_Hex)) then Exit;
	SetLength(_Data, Length(_Hex) div 2);
	for i:=1 to Length(_Hex) do
		begin
			case _Hex[i] of
				'0'..'9': digit:=Ord(_Hex[i])-Ord('0');
				'a'..'f': digit:=Ord(_Hex[i])-Ord('a')+10;
				'A'..'F': digit:=Ord(_Hex[i])-Ord('A')+10;
			else
				Exit;
			end;
			if Odd(i) then _Data[(i-1) div 2]:=Byte(digit shl 4) else _Data[(i-1) div 2]:=_Data[(i-1) div 2] or Byte(digit);
		end;
	Result:=True;
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
