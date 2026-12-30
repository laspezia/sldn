//----------------------------------------------------------------------------------------------------------------------
// soldo.cryptonight — медленный хеш до блока перехода: CryptoNight, каким он вышел у Soldo
//----------------------------------------------------------------------------------------------------------------------
// Зачем хешу быть медленным и прожорливым — в шапке soldo.work. Шагов пять:
//
//	1. ГУБКА. Keccak от данных, но берут не 32 байта, а всё его состояние, 200 байт;
//	2. ЗАЛИВКА. Кусок состояния снова и снова шифруют AES и так заполняют 2 МБ;
//	3. БЛУЖДАНИЕ. 65 536 раз: прочесть 16 байт по адресу, перемешать, записать, по ним найти следующий адрес, прочесть, умножить,
//	   записать. Следующий адрес известен, только когда сделан предыдущий шаг, — это и нельзя ускорить параллельно;
//	4. СБОР. Все 2 МБ сворачивают обратно в тот же кусок состояния, снова через AES;
//	5. ПОСЛЕДНИЙ ХЕШ. Перемешать состояние и взять от него один из четырёх хешей: BLAKE, Grøstl, JH или Skein. Какой — решают два бита.
//
// У обычного CryptoNight блужданий 524 288, у Soldo в восемь раз меньше. Поэтому чужие майнеры для него не годятся, а шахтёрские микросхемы, убившие
// большинство таких монет, ошибаются.
//
// AES здесь не шифр, а мешалка: ни ключей, ни секретов. Умеет его и сам процессор, одной командой на раунд (AES-NI), — в восемь раз быстрее. Поэтому
// путей два: на Паскале, чтобы понять и чтобы было с чем сверить, и на ассемблере, которым и считают. Ответ один.
//----------------------------------------------------------------------------------------------------------------------
unit soldo.cryptonight;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils,
	soldo.hash;
//----------------------------------------------------------------------------------------------------------------------
type
	TzCryptoNight = class
	private
		FPad: TBytes;                  // те самые 2 МБ, одни на все хеши
		FIsFast: Boolean;
	public
		constructor Create;
		function Hash(const _Data: TBytes): TzHash;
		// команды AES процессора. При создании — если они есть; выключить можно, чтобы сверить два пути
		property IsFast: Boolean read FIsFast write FIsFast;
	end;
//----------------------------------------------------------------------------------------------------------------------
function HasAesCommands: Boolean;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
{$O+}
{$Q-}
{$R-}
//----------------------------------------------------------------------------------------------------------------------
uses
	z.crypto.keccak,
	z.crypto.blake256,
	z.crypto.groestl,
	z.crypto.jh,
	z.crypto.skein,
	soldo.wide;
//----------------------------------------------------------------------------------------------------------------------
const
	PAD_SIZE = 2*1024*1024;
	STEPS = 65536;
	ADDRESS_MASK = PAD_SIZE-16;        // адрес кратен 16 и не вылезает за край
	TEXT_BLOCKS = 8;
	ROUNDS = 10;
//----------------------------------------------------------------------------------------------------------------------
type
	TCell = packed record              // 16 байт: и блок AES, и пара чисел
	case Integer of
		0: (Low, High: UInt64);
		1: (Columns: array[0..3] of UInt32);
	end;
	PCell = ^TCell;
	TText = array[0..TEXT_BLOCKS-1] of TCell;
	TKeys = array[0..ROUNDS-1] of TCell;
	// состояние губки, как его делит CryptoNight
	TState = packed record
	case Integer of
		0: (Sponge: TzKeccakState);
		1: (Key1, Key2: array[0..31] of Byte; Text: TText);
		2: (Cells: array[0..3] of TCell);
	end;
//----------------------------------------------------------------------------------------------------------------------
var
	SBox: array[0..255] of Byte;
	Table: array[0..3, 0..255] of UInt32;      // раунд AES, посчитанный заранее для каждого байта
//----------------------------------------------------------------------------------------------------------------------
// AES НА ПАСКАЛЕ
//----------------------------------------------------------------------------------------------------------------------
// удвоить в поле из 256 элементов
function Twice(_X: Byte): Byte; inline;
begin
	Result:=Byte((_X shl 1) xor ($1B*(_X shr 7)));
end;
//----------------------------------------------------------------------------------------------------------------------
// S-блок и таблицы не набраны, а посчитаны из определения: опечатку в 256 числах не найти
procedure Init;
var
	p, q, s: Byte;
	i, k: Integer;
begin
	// p пробегает все элементы, кроме нуля (умножаем на 3), а q — обратные им (делим на 3)
	p:=1;
	q:=1;
	repeat
		p:=p xor Twice(p);
		q:=q xor (q shl 1);
		q:=q xor (q shl 2);
		q:=q xor (q shl 4);
		if q and $80<>0 then q:=q xor $09;
		s:=q xor Byte(q shl 1 or q shr 7) xor Byte(q shl 2 or q shr 6) xor Byte(q shl 3 or q shr 5) xor Byte(q shl 4 or q shr 4);
		SBox[p]:=s xor $63;
	until p=1;
	SBox[0]:=$63;
	for i:=0 to 255 do
		begin
			s:=SBox[i];
			Table[0, i]:=UInt32(Twice(s)) or UInt32(s) shl 8 or UInt32(s) shl 16 or UInt32(Twice(s) xor s) shl 24;
			for k:=1 to 3 do Table[k, i]:=Table[k-1, i] shl 8 or Table[k-1, i] shr 24;
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
// Один раунд: байты заменить по S-блоку, строки сдвинуть, столбцы перемешать, прибавить ключ. Первые три действия уже сидят в таблицах
procedure AesRound(var _Cell: TCell; const _Key: TCell);
var
	a: TCell;
	i: Integer;
begin
	a:=_Cell;
	for i:=0 to 3 do
		_Cell.Columns[i]:=Table[0, Byte(a.Columns[i])] xor Table[1, Byte(a.Columns[(i+1) and 3] shr 8)]
			xor Table[2, Byte(a.Columns[(i+2) and 3] shr 16)] xor Table[3, a.Columns[(i+3) and 3] shr 24] xor _Key.Columns[i];
end;
//----------------------------------------------------------------------------------------------------------------------
// 32 байта в десять ключей раундов — как у AES-256, у которого их пятнадцать
function KeysOf(const _Key: array of Byte): TKeys;
var
	w: array[0..4*ROUNDS-1] of UInt32;
	i: Integer;
	t: UInt32;
	roundBit: Byte;
	//------------------------------------------------------------------------------------------------------------------
	function Replaced(_X: UInt32): UInt32;
	begin
		Result:=SBox[Byte(_X)] or UInt32(SBox[Byte(_X shr 8)]) shl 8 or UInt32(SBox[Byte(_X shr 16)]) shl 16 or UInt32(SBox[_X shr 24]) shl 24;
	end;
	//------------------------------------------------------------------------------------------------------------------
begin
	Move(_Key[0], w, 32);
	roundBit:=1;
	for i:=8 to High(w) do
		begin
			t:=w[i-1];
			if i mod 8=0
			then
				begin
					t:=Replaced(t shr 8 or t shl 24) xor roundBit;
					roundBit:=roundBit shl 1;
				end
			else if i mod 8=4 then t:=Replaced(t);
			w[i]:=w[i-8] xor t;
		end;
	Move(w, Result, SizeOf(Result));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure StirText(var _Text: TText; const _Keys: TKeys);
var
	i, r: Integer;
begin
	for i:=0 to TEXT_BLOCKS-1 do
		for r:=0 to ROUNDS-1 do AesRound(_Text[i], _Keys[r]);
end;
//----------------------------------------------------------------------------------------------------------------------
// БЛУЖДАНИЕ НА ПАСКАЛЕ
//----------------------------------------------------------------------------------------------------------------------
procedure Wander(_Pad: PByte; _A, _B: TCell);
var
	i: Integer;
	c, d: TCell;
	p: PCell;
	w: TzWide;
begin
	for i:=1 to STEPS do
		begin
			// первая половина: раунд AES
			p:=PCell(_Pad+(_A.Low and ADDRESS_MASK));
			c:=p^;
			AesRound(c, _A);
			p^.Low:=_B.Low xor c.Low;
			p^.High:=_B.High xor c.High;
			_B:=c;
			// вторая: умножение
			p:=PCell(_Pad+(c.Low and ADDRESS_MASK));
			d:=p^;
			w:=WideMul(c.Low, d.Low);
			Inc(_A.Low, w.High);
			Inc(_A.High, w.Low);
			p^:=_A;
			_A.Low:=_A.Low xor d.Low;
			_A.High:=_A.High xor d.High;
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
// ТО ЖЕ КОМАНДАМИ ПРОЦЕССОРА
//----------------------------------------------------------------------------------------------------------------------
function HasAesCommands: Boolean;
asm
	.PUSHNV RBX
	MOV EAX, 1
	XOR ECX, ECX
	CPUID
	SHR ECX, 25
	AND ECX, 1
	MOV EAX, ECX
end;
//----------------------------------------------------------------------------------------------------------------------
// StirText: все восемь блоков сразу
procedure StirTextFast(var _Text: TText; const _Keys: TKeys);
asm
	.SAVENV XMM6
	.SAVENV XMM7
	.SAVENV XMM8
	MOVDQU XMM0, [RCX]
	MOVDQU XMM1, [RCX+16]
	MOVDQU XMM2, [RCX+32]
	MOVDQU XMM3, [RCX+48]
	MOVDQU XMM4, [RCX+64]
	MOVDQU XMM5, [RCX+80]
	MOVDQU XMM6, [RCX+96]
	MOVDQU XMM7, [RCX+112]
	MOV EAX, ROUNDS
@@Round:
	MOVDQU XMM8, [RDX]
	AESENC XMM0, XMM8
	AESENC XMM1, XMM8
	AESENC XMM2, XMM8
	AESENC XMM3, XMM8
	AESENC XMM4, XMM8
	AESENC XMM5, XMM8
	AESENC XMM6, XMM8
	AESENC XMM7, XMM8
	ADD RDX, 16
	DEC EAX
	JNZ @@Round
	MOVDQU [RCX], XMM0
	MOVDQU [RCX+16], XMM1
	MOVDQU [RCX+32], XMM2
	MOVDQU [RCX+48], XMM3
	MOVDQU [RCX+64], XMM4
	MOVDQU [RCX+80], XMM5
	MOVDQU [RCX+96], XMM6
	MOVDQU [RCX+112], XMM7
end;
//----------------------------------------------------------------------------------------------------------------------
// Wander. RCX — память, R10 и R11 — a, XMM1 — b, XMM0 — c
procedure WanderFast(_Pad: PByte; const _A, _B: TCell);
asm
	.PUSHNV RBX
	.PUSHNV RSI
	.PUSHNV RDI
	MOV R10, [RDX]
	MOV R11, [RDX+8]
	MOVDQU XMM1, [R8]
	MOV R9D, STEPS
@@Step:
	// c = раунд AES от памяти по адресу a, ключ — a
	MOV RSI, R10
	AND ESI, ADDRESS_MASK
	MOVDQU XMM0, [RCX+RSI]
	MOVQ XMM2, R10
	MOVQ XMM3, R11
	PUNPCKLQDQ XMM2, XMM3
	AESENC XMM0, XMM2
	// туда же — b xor c, и b = c
	PXOR XMM1, XMM0
	MOVDQU [RCX+RSI], XMM1
	MOVDQA XMM1, XMM0
	// d = память по адресу c; a = a + c·d, половины произведения накрест
	MOVQ RAX, XMM0
	MOV RSI, RAX
	AND ESI, ADDRESS_MASK
	MOV RBX, [RCX+RSI]
	MOV RDI, [RCX+RSI+8]
	MUL RBX
	ADD R10, RDX
	ADD R11, RAX
	// туда — a, потом a = a xor d
	MOV [RCX+RSI], R10
	MOV [RCX+RSI+8], R11
	XOR R10, RBX
	XOR R11, RDI
	DEC R9D
	JNZ @@Step
end;
//----------------------------------------------------------------------------------------------------------------------
// TzCryptoNight
//----------------------------------------------------------------------------------------------------------------------
constructor TzCryptoNight.Create;
begin
	inherited;
	SetLength(FPad, PAD_SIZE);
	FIsFast:=HasAesCommands;
end;
//----------------------------------------------------------------------------------------------------------------------
function LastHash(const _State: TState): TzHash;
var
	data, hash: TBytes;
begin
	SetLength(data, SizeOf(_State.Sponge));
	Move(_State.Sponge, data[0], Length(data));
	case data[0] and 3 of
		0: hash:=zBlake256(data);
		1: hash:=zGroestl256(data);
		2: hash:=zJh256(data);
	else
		hash:=zSkein256(data);
	end;
	Move(hash[0], Result, SizeOf(Result));
end;
//----------------------------------------------------------------------------------------------------------------------
function TzCryptoNight.Hash(const _Data: TBytes): TzHash;
var
	state: TState;
	keys: TKeys;
	text: TText;
	a, b: TCell;
	at, i: Integer;
	pad: PByte;
begin
	pad:=Pointer(FPad);
	// 1
	zKeccakAbsorb(Pointer(_Data), Length(_Data), state.Sponge);
	// 2
	keys:=KeysOf(state.Key1);
	text:=state.Text;
	at:=0;
	while at<PAD_SIZE do
		begin
			if FIsFast then StirTextFast(text, keys) else StirText(text, keys);
			Move(text, pad[at], SizeOf(text));
			Inc(at, SizeOf(text));
		end;
	// 3
	a.Low:=state.Cells[0].Low xor state.Cells[2].Low;
	a.High:=state.Cells[0].High xor state.Cells[2].High;
	b.Low:=state.Cells[1].Low xor state.Cells[3].Low;
	b.High:=state.Cells[1].High xor state.Cells[3].High;
	if FIsFast then WanderFast(pad, a, b) else Wander(pad, a, b);
	// 4
	keys:=KeysOf(state.Key2);
	text:=state.Text;
	at:=0;
	while at<PAD_SIZE do
		begin
			for i:=0 to TEXT_BLOCKS-1 do
				begin
					text[i].Low:=text[i].Low xor PCell(pad+at)^.Low;
					text[i].High:=text[i].High xor PCell(pad+at)^.High;
					Inc(at, SizeOf(TCell));
				end;
			if FIsFast then StirTextFast(text, keys) else StirText(text, keys);
		end;
	state.Text:=text;
	// 5
	zKeccakPermute(state.Sponge);
	Result:=LastHash(state);
end;
//----------------------------------------------------------------------------------------------------------------------
initialization
	Init;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
