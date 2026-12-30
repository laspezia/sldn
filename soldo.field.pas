//----------------------------------------------------------------------------------------------------------------------
// soldo.field — арифметика по модулю p = 2^255 − 19: числа, из которых сделаны точки кривой. Читать не обязательно
//----------------------------------------------------------------------------------------------------------------------
// Ключ — это точка кривой (soldo.curve), а координаты точки — целые числа от нуля до p. Складывают и умножают их как обычные, только от ответа берут
// остаток от деления на p. Числа длинные, по 256 бит, то есть четыре слова UInt64; действия — в столбик, где цифра — целое слово.
//
// Делить на p при этом не приходится. 2^255 даёт в остатке 19, значит, 2^256 — 38: всё, что не поместилось в четыре слова, умножают на 38 и
// прибавляют к младшим. Ради этого p таким и выбрано.
//
// Внутри расчёта число может быть и чуть больше p, лишь бы помещалось в четыре слова. Настоящий остаток нужен, только когда число пишут или
// сравнивают, — его даёт Reduced.
//
// Ассемблер — потому что у Delphi нет умножения, которое отдаёт все 128 бит, а на одну подпись их нужны сотни тысяч. Тела умножений развёрнуты
// скриптом, а не набраны руками; сверены с C++-узлом (tests\soldotest).
//
// НЕ ПОСТОЯННОЕ ВРЕМЯ: узел только проверяет чужие подписи, секретов у него нет. Подписывать этим кодом нельзя.
//----------------------------------------------------------------------------------------------------------------------
unit soldo.field;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	soldo.hash;
//----------------------------------------------------------------------------------------------------------------------
type
	// Младшее слово первым: байты числа лежат в памяти ровно так, как записаны в ключе
	TzField = array[0..3] of UInt64;
//----------------------------------------------------------------------------------------------------------------------
// Ответ может лечь на место любого из чисел
procedure FieldAdd(out _R: TzField; const _A, _B: TzField);
procedure FieldSub(out _R: TzField; const _A, _B: TzField);
procedure FieldMul(out _R: TzField; const _A, _B: TzField);
procedure FieldSquare(out _R: TzField; const _A: TzField);
//----------------------------------------------------------------------------------------------------------------------
// число от 0 до p−1
function Reduced(const _A: TzField): TzField;
function IsReduced(const _A: TzField): Boolean;
function FieldIsZero(const _A: TzField): Boolean;
function FieldIsEqual(const _A, _B: TzField): Boolean;
// У всякого корня есть второй, с обратным знаком. «Отрицательным» зовут тот, что нечётен
function FieldIsNegative(const _A: TzField): Boolean;
function FieldNegative(const _A: TzField): TzField;
function FieldOfInt(_Value: UInt64): TzField;
// 1/A; у нуля — ноль
function FieldInverse(const _A: TzField): TzField;
// Корень из U/V, любой из двух. False — корня нет: он есть только у половины чисел. V — не ноль
function RootOfRatio(const _U, _V: TzField; out _Root: TzField): Boolean;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
{$O+}
{$Q-}
{$R-}
//----------------------------------------------------------------------------------------------------------------------
const
	P: TzField = ($FFFFFFFFFFFFFFED, $FFFFFFFFFFFFFFFF, $FFFFFFFFFFFFFFFF, $7FFFFFFFFFFFFFFF);
	ZERO: TzField = (0, 0, 0, 0);
//----------------------------------------------------------------------------------------------------------------------
var
	RootOfMinusOne: TzField;           // квадрат этого числа — минус единица: по модулю p такое бывает
//----------------------------------------------------------------------------------------------------------------------
procedure FieldAdd(out _R: TzField; const _A, _B: TzField);
asm
	MOV RAX, [RDX]
	MOV R9, [RDX+8]
	MOV R10, [RDX+16]
	MOV R11, [RDX+24]
	ADD RAX, [R8]
	ADC R9, [R8+8]
	ADC R10, [R8+16]
	ADC R11, [R8+24]
	// перенос за 256 бит — это 38. Прибавка может перелиться ещё раз, но тогда младшее слово маленькое
	SBB RDX, RDX
	AND RDX, 38
	ADD RAX, RDX
	ADC R9, 0
	ADC R10, 0
	ADC R11, 0
	SBB RDX, RDX
	AND RDX, 38
	ADD RAX, RDX
	MOV [RCX], RAX
	MOV [RCX+8], R9
	MOV [RCX+16], R10
	MOV [RCX+24], R11
end;
//----------------------------------------------------------------------------------------------------------------------
procedure FieldSub(out _R: TzField; const _A, _B: TzField);
asm
	MOV RAX, [RDX]
	MOV R9, [RDX+8]
	MOV R10, [RDX+16]
	MOV R11, [RDX+24]
	SUB RAX, [R8]
	SBB R9, [R8+8]
	SBB R10, [R8+16]
	SBB R11, [R8+24]
	// заняли 2^256 — вернуть 38
	SBB RDX, RDX
	AND RDX, 38
	SUB RAX, RDX
	SBB R9, 0
	SBB R10, 0
	SBB R11, 0
	SBB RDX, RDX
	AND RDX, 38
	SUB RAX, RDX
	MOV [RCX], RAX
	MOV [RCX+8], R9
	MOV [RCX+16], R10
	MOV [RCX+24], R11
end;
//----------------------------------------------------------------------------------------------------------------------
procedure FieldMul(out _R: TzField; const _A, _B: TzField);
asm
	.PUSHNV RBX
	.PUSHNV RSI
	.PUSHNV RDI
	.PUSHNV R12
	.PUSHNV R13
	.PUSHNV R14
	.PUSHNV R15
	MOV RSI, RDX
	// строка 0
	MOV RAX, [RSI+0]
	MUL QWORD PTR [R8+0]
	MOV R9, RAX
	MOV R10, RDX
	MOV RAX, [RSI+8]
	MUL QWORD PTR [R8+0]
	ADD R10, RAX
	ADC RDX, 0
	MOV R11, RDX
	MOV RAX, [RSI+16]
	MUL QWORD PTR [R8+0]
	ADD R11, RAX
	ADC RDX, 0
	MOV R12, RDX
	MOV RAX, [RSI+24]
	MUL QWORD PTR [R8+0]
	ADD R12, RAX
	ADC RDX, 0
	MOV R13, RDX
	// строка 1
	MOV RAX, [RSI+0]
	MUL QWORD PTR [R8+8]
	ADD R10, RAX
	ADC RDX, 0
	MOV RDI, RDX
	MOV RAX, [RSI+8]
	MUL QWORD PTR [R8+8]
	ADD RAX, RDI
	ADC RDX, 0
	ADD R11, RAX
	ADC RDX, 0
	MOV RDI, RDX
	MOV RAX, [RSI+16]
	MUL QWORD PTR [R8+8]
	ADD RAX, RDI
	ADC RDX, 0
	ADD R12, RAX
	ADC RDX, 0
	MOV RDI, RDX
	MOV RAX, [RSI+24]
	MUL QWORD PTR [R8+8]
	ADD RAX, RDI
	ADC RDX, 0
	ADD R13, RAX
	ADC RDX, 0
	MOV R14, RDX
	// строка 2
	MOV RAX, [RSI+0]
	MUL QWORD PTR [R8+16]
	ADD R11, RAX
	ADC RDX, 0
	MOV RDI, RDX
	MOV RAX, [RSI+8]
	MUL QWORD PTR [R8+16]
	ADD RAX, RDI
	ADC RDX, 0
	ADD R12, RAX
	ADC RDX, 0
	MOV RDI, RDX
	MOV RAX, [RSI+16]
	MUL QWORD PTR [R8+16]
	ADD RAX, RDI
	ADC RDX, 0
	ADD R13, RAX
	ADC RDX, 0
	MOV RDI, RDX
	MOV RAX, [RSI+24]
	MUL QWORD PTR [R8+16]
	ADD RAX, RDI
	ADC RDX, 0
	ADD R14, RAX
	ADC RDX, 0
	MOV R15, RDX
	// строка 3
	MOV RAX, [RSI+0]
	MUL QWORD PTR [R8+24]
	ADD R12, RAX
	ADC RDX, 0
	MOV RDI, RDX
	MOV RAX, [RSI+8]
	MUL QWORD PTR [R8+24]
	ADD RAX, RDI
	ADC RDX, 0
	ADD R13, RAX
	ADC RDX, 0
	MOV RDI, RDX
	MOV RAX, [RSI+16]
	MUL QWORD PTR [R8+24]
	ADD RAX, RDI
	ADC RDX, 0
	ADD R14, RAX
	ADC RDX, 0
	MOV RDI, RDX
	MOV RAX, [RSI+24]
	MUL QWORD PTR [R8+24]
	ADD RAX, RDI
	ADC RDX, 0
	ADD R15, RAX
	ADC RDX, 0
	MOV RBX, RDX
	// старшие четыре слова весят 2^256, а это 38: умножаем их на 38 и прибавляем к младшим
	MOV RDI, 38
	MOV RAX, R13
	MUL RDI
	ADD R9, RAX
	ADC RDX, 0
	MOV RSI, RDX
	MOV RAX, R14
	MUL RDI
	ADD RAX, RSI
	ADC RDX, 0
	ADD R10, RAX
	ADC RDX, 0
	MOV RSI, RDX
	MOV RAX, R15
	MUL RDI
	ADD RAX, RSI
	ADC RDX, 0
	ADD R11, RAX
	ADC RDX, 0
	MOV RSI, RDX
	MOV RAX, RBX
	MUL RDI
	ADD RAX, RSI
	ADC RDX, 0
	ADD R12, RAX
	ADC RDX, 0
	MOV RSI, RDX
	// остался перенос не больше 38, с ним то же
	IMUL RSI, RSI, 38
	ADD R9, RSI
	ADC R10, 0
	ADC R11, 0
	ADC R12, 0
	SBB RAX, RAX
	AND RAX, 38
	ADD R9, RAX
	MOV [RCX], R9
	MOV [RCX+8], R10
	MOV [RCX+16], R11
	MOV [RCX+24], R12
end;
//----------------------------------------------------------------------------------------------------------------------
// Квадрат: половина произведений одинакова, и умножений десять вместо шестнадцати
procedure FieldSquare(out _R: TzField; const _A: TzField);
asm
	.PUSHNV RBX
	.PUSHNV RSI
	.PUSHNV RDI
	.PUSHNV R12
	.PUSHNV R13
	.PUSHNV R14
	.PUSHNV R15
	MOV RSI, RDX
	// произведения разных слов: a0a1, a0a2, a0a3, a1a2, a1a3, a2a3
	MOV R8, [RSI]
	MOV RAX, [RSI+8]
	MUL R8
	MOV R10, RAX
	MOV R11, RDX
	MOV RAX, [RSI+16]
	MUL R8
	ADD R11, RAX
	ADC RDX, 0
	MOV R12, RDX
	MOV RAX, [RSI+24]
	MUL R8
	ADD R12, RAX
	ADC RDX, 0
	MOV R13, RDX
	MOV R8, [RSI+8]
	MOV RAX, [RSI+16]
	MUL R8
	ADD R12, RAX
	ADC RDX, 0
	MOV RDI, RDX
	MOV RAX, [RSI+24]
	MUL R8
	ADD RAX, RDI
	ADC RDX, 0
	ADD R13, RAX
	ADC RDX, 0
	MOV R14, RDX
	MOV RAX, [RSI+24]
	MUL QWORD PTR [RSI+16]
	ADD R14, RAX
	ADC RDX, 0
	MOV R15, RDX
	// каждое встречается дважды
	XOR RBX, RBX
	ADD R10, R10
	ADC R11, R11
	ADC R12, R12
	ADC R13, R13
	ADC R14, R14
	ADC R15, R15
	ADC RBX, RBX
	// квадраты слов
	MOV RAX, [RSI]
	MUL RAX
	MOV R9, RAX
	ADD R10, RDX
	ADC R11, 0
	ADC R12, 0
	ADC R13, 0
	ADC R14, 0
	ADC R15, 0
	ADC RBX, 0
	MOV RAX, [RSI+8]
	MUL RAX
	ADD R11, RAX
	ADC R12, RDX
	ADC R13, 0
	ADC R14, 0
	ADC R15, 0
	ADC RBX, 0
	MOV RAX, [RSI+16]
	MUL RAX
	ADD R13, RAX
	ADC R14, RDX
	ADC R15, 0
	ADC RBX, 0
	MOV RAX, [RSI+24]
	MUL RAX
	ADD R15, RAX
	ADC RBX, RDX
	// старшие четыре слова весят 2^256, а это 38: умножаем их на 38 и прибавляем к младшим
	MOV RDI, 38
	MOV RAX, R13
	MUL RDI
	ADD R9, RAX
	ADC RDX, 0
	MOV RSI, RDX
	MOV RAX, R14
	MUL RDI
	ADD RAX, RSI
	ADC RDX, 0
	ADD R10, RAX
	ADC RDX, 0
	MOV RSI, RDX
	MOV RAX, R15
	MUL RDI
	ADD RAX, RSI
	ADC RDX, 0
	ADD R11, RAX
	ADC RDX, 0
	MOV RSI, RDX
	MOV RAX, RBX
	MUL RDI
	ADD RAX, RSI
	ADC RDX, 0
	ADD R12, RAX
	ADC RDX, 0
	MOV RSI, RDX
	// остался перенос не больше 38, с ним то же
	IMUL RSI, RSI, 38
	ADD R9, RSI
	ADC R10, 0
	ADC R11, 0
	ADC R12, 0
	SBB RAX, RAX
	AND RAX, 38
	ADD R9, RAX
	MOV [RCX], R9
	MOV [RCX+8], R10
	MOV [RCX+16], R11
	MOV [RCX+24], R12
end;
//----------------------------------------------------------------------------------------------------------------------
// ОСТАТОК И СРАВНЕНИЕ
//----------------------------------------------------------------------------------------------------------------------
function IsReduced(const _A: TzField): Boolean;
var
	i: Integer;
begin
	for i:=3 downto 0 do
		if _A[i]<>P[i] then Exit(_A[i]<P[i]);
	Result:=False;
end;
//----------------------------------------------------------------------------------------------------------------------
function Reduced(const _A: TzField): TzField;
var
	i: Integer;
	borrow, next: UInt64;
begin
	Result:=_A;
	// в четыре слова p помещается дважды, поэтому вычитать придётся не больше двух раз
	while not IsReduced(Result) do
		begin
			borrow:=0;
			for i:=0 to 3 do
				begin
					next:=Ord((Result[i]<P[i]) or ((Result[i]=P[i]) and (borrow<>0)));
					Result[i]:=Result[i]-P[i]-borrow;
					borrow:=next;
				end;
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
function FieldIsZero(const _A: TzField): Boolean;
var
	r: TzField;
begin
	r:=Reduced(_A);
	Result:=(r[0] or r[1] or r[2] or r[3])=0;
end;
//----------------------------------------------------------------------------------------------------------------------
function FieldIsEqual(const _A, _B: TzField): Boolean;
var
	d: TzField;
begin
	FieldSub(d, _A, _B);
	Result:=FieldIsZero(d);
end;
//----------------------------------------------------------------------------------------------------------------------
function FieldIsNegative(const _A: TzField): Boolean;
begin
	Result:=Reduced(_A)[0] and 1<>0;
end;
//----------------------------------------------------------------------------------------------------------------------
function FieldNegative(const _A: TzField): TzField;
begin
	FieldSub(Result, ZERO, _A);
end;
//----------------------------------------------------------------------------------------------------------------------
function FieldOfInt(_Value: UInt64): TzField;
begin
	Result:=ZERO;
	Result[0]:=_Value;
end;
//----------------------------------------------------------------------------------------------------------------------
// СТЕПЕНИ
//----------------------------------------------------------------------------------------------------------------------
procedure SquareTimes(var _A: TzField; _Times: Integer);
var
	i: Integer;
begin
	for i:=1 to _Times do FieldSquare(_A, _A);
end;
//----------------------------------------------------------------------------------------------------------------------
// A^(2^250 − 1): общая часть двух степеней ниже. Прямо по битам вышло бы вдвое дольше. Попутно отдаёт A^11
function PowerCore(const _A: TzField; out _A11: TzField): TzField;
var
	a9, t, p5, p10, p20, p50, p100: TzField;
begin
	FieldSquare(t, _A);                    // 2
	a9:=t;
	SquareTimes(a9, 2);                    // 8
	FieldMul(a9, a9, _A);                  // 9
	FieldMul(_A11, a9, t);                 // 11
	FieldSquare(p5, _A11);                 // 22
	FieldMul(p5, p5, a9);                  // 31 = 2^5 − 1
	p10:=p5;
	SquareTimes(p10, 5);
	FieldMul(p10, p10, p5);                // 2^10 − 1
	p20:=p10;
	SquareTimes(p20, 10);
	FieldMul(p20, p20, p10);               // 2^20 − 1
	t:=p20;
	SquareTimes(t, 20);
	FieldMul(t, t, p20);                   // 2^40 − 1
	p50:=t;
	SquareTimes(p50, 10);
	FieldMul(p50, p50, p10);               // 2^50 − 1
	p100:=p50;
	SquareTimes(p100, 50);
	FieldMul(p100, p100, p50);             // 2^100 − 1
	t:=p100;
	SquareTimes(t, 100);
	FieldMul(t, t, p100);                  // 2^200 − 1
	SquareTimes(t, 50);
	FieldMul(Result, t, p50);              // 2^250 − 1
end;
//----------------------------------------------------------------------------------------------------------------------
// По малой теореме Ферма A^(p−1) = 1, поэтому A^(p−2) и есть 1/A
function FieldInverse(const _A: TzField): TzField;
var
	a11: TzField;
begin
	Result:=PowerCore(_A, a11);
	SquareTimes(Result, 5);
	FieldMul(Result, Result, a11);         // 2^255 − 32 + 11 = p − 2
end;
//----------------------------------------------------------------------------------------------------------------------
// Корень — степень (p+3)/8, а деление прячется в ту же степень: r = U·V³·(U·V⁷)^((p−5)/8). Тогда V·r² — это либо U, либо −U, либо корня нет
function RootOfRatio(const _U, _V: TzField; out _Root: TzField): Boolean;
var
	v3, uv7, power, check, ignored: TzField;
begin
	FieldSquare(v3, _V);
	FieldMul(v3, v3, _V);
	FieldSquare(uv7, v3);
	FieldMul(uv7, uv7, _V);
	FieldMul(uv7, uv7, _U);
	power:=PowerCore(uv7, ignored);
	SquareTimes(power, 2);
	FieldMul(power, power, uv7);           // 2^252 − 3 = (p−5)/8
	FieldMul(_Root, _U, v3);
	FieldMul(_Root, _Root, power);

	FieldSquare(check, _Root);
	FieldMul(check, check, _V);
	Result:=FieldIsEqual(check, _U);
	if Result then Exit;
	// вышло −U: домножить на корень из минус единицы
	Result:=FieldIsEqual(check, FieldNegative(_U));
	FieldMul(_Root, _Root, RootOfMinusOne);
end;
//----------------------------------------------------------------------------------------------------------------------
// Корень из −1 — это 2^((p−1)/4): двойка корня не имеет, поэтому её половинная степень равна −1. (p−1)/4 = 2^253 − 5 = 8·(2^250 − 1) + 3
procedure Init;
var
	two, ignored: TzField;
begin
	two:=FieldOfInt(2);
	RootOfMinusOne:=PowerCore(two, ignored);
	SquareTimes(RootOfMinusOne, 3);
	FieldMul(RootOfMinusOne, RootOfMinusOne, FieldOfInt(8));
end;
//----------------------------------------------------------------------------------------------------------------------
initialization
	Init;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
