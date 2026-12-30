//----------------------------------------------------------------------------------------------------------------------
// z.crypto.groestl — хэши Groestl-512 и Groestl-256 (Gauravaram, Knudsen, Matusiewicz, Mendel, Rechberger, Schläffer, Thomsen;
// финалист SHA-3, окончательная версия с поправками третьего тура)
//----------------------------------------------------------------------------------------------------------------------
// Зачем: Groestlcoin считает суммы адреса и WIF не двойным SHA-256, а двойным Groestl-512 (groestlcoin-hash.cpp, HashGroestl:
// groestl512(groestl512(x)), первые 32 байта; от них сумма — первые 4). В RTL Delphi его нет.
//
// Groestl-256 — четвёртый из хэшей, которыми кончает CryptoNight (узел Soldo, Z:\DEV\SoldoD). Он тот же, только состояние вдвое меньше: 8 столбцов,
// 10 раундов, сдвиги P — 0..7, Q — 1 3 5 7 0 2 4 6. Сверен с C-кодом CryptoNote: Z:\DEV\SoldoD\tests\soldotest.
//
// Как в спецификации: состояние 1024 бита — 8 строк × 16 столбцов байтов, байты блока ложатся по столбцам; сжатие
// f(h, m) = P(h ⊕ m) ⊕ Q(m) ⊕ h; выход — последние 512 бит P(h) ⊕ h. P и Q — 14 раундов: константа раунда, S-блок AES,
// сдвиг строк (P: 0 1 2 3 4 5 6 11, Q: 1 3 5 11 0 2 4 6), MixBytes — циркулянт (02 02 03 04 05 03 05 07) над GF(2^8) с
// многочленом AES. Дополнение: байт 80, нули, число блоков (64 бита, старший байт первым). Начальное значение — 512
// в последних байтах.
//
// S-блок не набран, а считается при загрузке из определения AES (обратный в GF(2^8) и аффинное преобразование). Вектор
// спецификации Groestl-512("") и двойные хэши Groestlcoin (groestlcoinjs-lib, test/fixtures/crypto.json) проверяет пробник
// BitCalc tests\hashtest. Столбец перемешивается по таблице, посчитанной при загрузке: узлу Soldo этот хеш нужен на каждом четвёртом блоке.
//----------------------------------------------------------------------------------------------------------------------
unit z.crypto.groestl;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils;
//----------------------------------------------------------------------------------------------------------------------
const
	ZGROESTL512_SIZE = 64;
	ZGROESTL256_SIZE = 32;
//----------------------------------------------------------------------------------------------------------------------
function zGroestl512(const _Data: TBytes): TBytes;
function zGroestl256(const _Data: TBytes): TBytes;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
{$Q-}
{$R-}
{$O+}
//----------------------------------------------------------------------------------------------------------------------
type
	// байт строки i столбца j — [j*8 + i]; у Groestl-256 занята первая половина
	TState = array[0..127] of Byte;
//----------------------------------------------------------------------------------------------------------------------
const
	// сдвиг последней строки у P и четвёртой у Q зависит от ширины: 11 при шестнадцати столбцах, 7 при восьми
	SHIFT_P: array[Boolean, 0..7] of Byte = ((0, 1, 2, 3, 4, 5, 6, 7), (0, 1, 2, 3, 4, 5, 6, 11));
	SHIFT_Q: array[Boolean, 0..7] of Byte = ((1, 3, 5, 7, 0, 2, 4, 6), (1, 3, 5, 11, 0, 2, 4, 6));
	MIX: array[0..7] of Byte = ($02, $02, $03, $04, $05, $03, $05, $07);
//----------------------------------------------------------------------------------------------------------------------
var
	SBox: array[0..255] of Byte;
	// что даёт байт строки k всему столбцу после MixBytes: восемь ответов одним словом
	Columns: array[0..7, 0..255] of UInt64;
//----------------------------------------------------------------------------------------------------------------------
// умножение в GF(2^8) по модулю x^8 + x^4 + x^3 + x + 1
function GMul(_A, _B: Byte): Byte;
var
	a, b, r: Cardinal;
begin
	a:=_A;
	b:=_B;
	r:=0;
	while b<>0 do
		begin
			if b and 1<>0 then r:=r xor a;
			a:=a shl 1;
			if a and $100<>0 then a:=a xor $11B;
			b:=b shr 1;
		end;
	Result:=r;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure BuildSBox;
var
	x, inv, y: Integer;
	s, b: Cardinal;
begin
	for x:=0 to 255 do
		begin
			// обратный по умножению (у нуля — ноль): перебором, при загрузке это доли миллисекунды
			inv:=0;
			if x<>0 then
				for y:=1 to 255 do
					if GMul(x, y)=1 then
						begin
							inv:=y;
							Break;
						end;
			// аффинное: b ⊕ rotl(b,1) ⊕ rotl(b,2) ⊕ rotl(b,3) ⊕ rotl(b,4) ⊕ 63
			s:=inv;
			b:=inv;
			s:=s xor (((b shl 1) or (b shr 7)) and $FF);
			s:=s xor (((b shl 2) or (b shr 6)) and $FF);
			s:=s xor (((b shl 3) or (b shr 5)) and $FF);
			s:=s xor (((b shl 4) or (b shr 4)) and $FF);
			SBox[x]:=Byte(s xor $63);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure BuildColumns;
var
	i, k, x: Integer;
begin
	for k:=0 to 7 do
		for x:=0 to 255 do
			begin
				Columns[k, x]:=0;
				for i:=7 downto 0 do Columns[k, x]:=Columns[k, x] shl 8 or GMul(MIX[(k-i+8) and 7], x);
			end;
end;
//----------------------------------------------------------------------------------------------------------------------
// _Columns — 16 или 8
procedure Permute(var _X: TState; _Q: Boolean; _Columns: Integer);
var
	r, i, j, k, rounds: Integer;
	t: TState;
	column: UInt64;
	shift: PByte;
begin
	if _Q
	then shift:=@SHIFT_Q[_Columns=16][0]
	else shift:=@SHIFT_P[_Columns=16][0];
	if _Columns=16 then rounds:=14 else rounds:=10;
	for r:=0 to rounds-1 do
		begin
			// константа раунда: у P — строка 0, (j shl 4) xor r; у Q — все байты FF, а строка 7 ещё (j shl 4) xor r
			if _Q
			then
				begin
					for i:=0 to 8*_Columns-1 do _X[i]:=_X[i] xor $FF;
					for j:=0 to _Columns-1 do _X[j*8+7]:=_X[j*8+7] xor Byte((j shl 4) xor r);
				end
			else
				for j:=0 to _Columns-1 do _X[j*8]:=_X[j*8] xor Byte((j shl 4) xor r);
			for i:=0 to 8*_Columns-1 do _X[i]:=SBox[_X[i]];
			// строка i — влево на shift[i]: в столбец j встаёт байт столбца j + shift[i]
			for j:=0 to _Columns-1 do
				for i:=0 to 7 do t[j*8+i]:=_X[((j+shift[i]) and (_Columns-1))*8+i];
			for j:=0 to _Columns-1 do
				begin
					column:=0;
					for k:=0 to 7 do column:=column xor Columns[k, t[j*8+k]];
					PUInt64(@_X[j*8])^:=column;
				end;
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure Compress(var _H: TState; _Block: PByte; _Columns: Integer);
var
	p, q: TState;
	i: Integer;
begin
	Move(_Block^, q, 8*_Columns);
	for i:=0 to 8*_Columns-1 do p[i]:=_H[i] xor q[i];
	Permute(p, False, _Columns);
	Permute(q, True, _Columns);
	for i:=0 to 8*_Columns-1 do _H[i]:=_H[i] xor p[i] xor q[i];
end;
//----------------------------------------------------------------------------------------------------------------------
// _Size — байт на выходе, 64 или 32; состояние вдвое больше
function Groestl(const _Data: TBytes; _Size: Integer): TBytes;
var
	h, p: TState;
	padded: TBytes;
	n, total, blocks, width, i: Integer;
begin
	width:=2*_Size;
	FillChar(h, SizeOf(h), 0);
	// начальное значение — длина выхода в битах, 512 = 0200 или 256 = 0100, в последних байтах
	h[width-2]:=Byte(_Size div 32);
	n:=Length(_Data);
	// сообщение, 80, нули, число блоков — в последних 8 байтах
	total:=((n+1+8+width-1) div width)*width;
	blocks:=total div width;
	SetLength(padded, total);
	FillChar(padded[0], total, 0);
	if n>0 then Move(_Data[0], padded[0], n);
	padded[n]:=$80;
	for i:=0 to 7 do padded[total-1-i]:=Byte(UInt64(blocks) shr (8*i));
	for i:=0 to blocks-1 do Compress(h, @padded[i*width], width div 8);
	// выход: вторая половина P(h) ⊕ h
	p:=h;
	Permute(p, False, width div 8);
	SetLength(Result, _Size);
	for i:=0 to _Size-1 do Result[i]:=p[_Size+i] xor h[_Size+i];
end;
//----------------------------------------------------------------------------------------------------------------------
function zGroestl512(const _Data: TBytes): TBytes;
begin
	Result:=Groestl(_Data, ZGROESTL512_SIZE);
end;
//----------------------------------------------------------------------------------------------------------------------
function zGroestl256(const _Data: TBytes): TBytes;
begin
	Result:=Groestl(_Data, ZGROESTL256_SIZE);
end;
//----------------------------------------------------------------------------------------------------------------------
initialization
	BuildSBox;
	BuildColumns;
end.
//----------------------------------------------------------------------------------------------------------------------
