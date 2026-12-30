//----------------------------------------------------------------------------------------------------------------------
// soldo.curve — точки кривой: из чего сделаны ключи
//----------------------------------------------------------------------------------------------------------------------
// Кривая — все пары чисел (x, y), для которых −x² + y² = 1 + d·x²·y² по модулю p (soldo.field). У неё есть чудесное свойство: две точки можно
// «сложить», и получится третья. Это не сложение координат, а особая формула, но ведёт она себя как сложение: порядок не важен, есть ноль, можно
// вычитать. Значит, точку можно взять 5 раз или миллиард миллиардов раз — и быстро, удвоениями.
//
// А обратно — никак. Даны точка B и a·B; найти a не умеет никто, кроме перебора. На этой односторонности держится всё:
//
//	закрытый ключ		число a
//	открытый ключ		точка A = a·B, где B — базовая точка, одна на всех
//
// ЗАПИСЬ КЛЮЧА — 32 байта: y и один бит, какой из двух x брать. x находят из уравнения. Он есть лишь у половины чисел, поэтому случайные байты
// ключом не будут, и узел обязан это проверить: монету на такой «ключ» никто бы не потратил, а арифметика с ним не определена.
//
// ГЛАВНАЯ ПОДГРУППА. Точек на кривой 8·L, и хорошие среди них только кратные B. У каждой хорошей есть семь двойников: к ней прибавлена точка,
// которая после восьми сложений с собой даёт ноль. Подмени таким двойником образ ключа — выйдет другой образ той же монеты, и её потратят восемь
// раз. Эту дыру нашли в 2017 году во всех монетах CryptoNote. Отсюда проверка: образ, взятый L раз, должен дать ноль.
//----------------------------------------------------------------------------------------------------------------------
unit soldo.curve;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	soldo.hash,
	soldo.field;
//----------------------------------------------------------------------------------------------------------------------
type
	// Точка без деления: x = X/Z, y = Y/Z, а T = XY/Z посчитано заранее. Делить — самое дорогое, и делят один раз, когда точку пишут
	TzPoint = record
		X, Y, Z, T: TzField;
	end;
//----------------------------------------------------------------------------------------------------------------------
	// Точка, готовая к тому, что её будут прибавлять много раз
	TzAddend = record
		YPlusX, YMinusX, Z2, T2D: TzField;
	end;
	// 1, 3, 5 … 15 раз взятая точка: заготовка для умножения
	TzMultiples = array[0..7] of TzAddend;
//----------------------------------------------------------------------------------------------------------------------
// False — это не точка кривой
function ReadPoint(const _Key: TzHash; out _Point: TzPoint): Boolean;
function WritePoint(const _Point: TzPoint): TzHash;
function IsPoint(const _Key: TzHash): Boolean;
// образ ключа годен: точка, и из главной подгруппы
function IsInMainGroup(const _Key: TzHash): Boolean;
//----------------------------------------------------------------------------------------------------------------------
function PointAdd(const _P, _Q: TzPoint): TzPoint;
function PointDouble(const _P: TzPoint): TzPoint;
function MultiplesOf(const _P: TzPoint): TzMultiples;
function BaseMultiples: TzMultiples;
// a·P + b·Q за одно умножение: удвоения у них общие
function TwoProducts(const _A: TzHash; const _P: TzMultiples; const _B: TzHash; const _Q: TzMultiples): TzPoint;
//----------------------------------------------------------------------------------------------------------------------
// Точка, про которую никто не знает, сколько это раз по B. Нужна образу ключа: будь это известно, образ выдал бы свою монету
function HashToPoint(const _Key: TzHash): TzPoint;
// вторая половина той же дороги, без хеша и без умножения на 8: только для сверки
function NumberToPoint(const _Number: TzField): TzPoint;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
{$O+}
{$Q-}
{$R-}
//----------------------------------------------------------------------------------------------------------------------
uses
	soldo.scalar;
//----------------------------------------------------------------------------------------------------------------------
const
	BASE_KEY = '5866666666666666666666666666666666666666666666666666666666666666'; // y = 4/5
	A_OF_CURVE = 486662;               // та же кривая в другой записи, Curve25519: v² = u³ + A·u² + u
//----------------------------------------------------------------------------------------------------------------------
var
	One, D, D2: TzField;               // d = −121665/121666 и 2d
	A, AA2, AA2Twice: TzField;         // A, A·(A+2) и 2·A·(A+2)
	BaseTable: TzMultiples;
//----------------------------------------------------------------------------------------------------------------------
function Neutral: TzPoint;
begin
	Result.X:=FieldOfInt(0);
	Result.Y:=One;
	Result.Z:=One;
	Result.T:=FieldOfInt(0);
end;
//----------------------------------------------------------------------------------------------------------------------
// ЗАПИСЬ
//----------------------------------------------------------------------------------------------------------------------
function ReadPoint(const _Key: TzHash; out _Point: TzPoint): Boolean;
var
	isNegative: Boolean;
	yy, u, v: TzField;
begin
	Result:=False;
	isNegative:=_Key.Words[3] shr 63<>0;
	_Point.Y:=TzField(_Key.Words);
	_Point.Y[3]:=_Point.Y[3] and $7FFFFFFFFFFFFFFF;
	// число не меньше p — вторая запись того же ключа, а запись должна быть одна
	if not IsReduced(_Point.Y) then Exit;

	// x² = (y² − 1) / (d·y² + 1)
	FieldSquare(yy, _Point.Y);
	FieldSub(u, yy, One);
	FieldMul(v, yy, D);
	FieldAdd(v, v, One);
	if not RootOfRatio(u, v, _Point.X) then Exit;
	if FieldIsNegative(_Point.X)<>isNegative
	then
		begin
			if FieldIsZero(_Point.X) then Exit; // у нуля знака нет
			_Point.X:=FieldNegative(_Point.X);
		end;
	_Point.Z:=One;
	FieldMul(_Point.T, _Point.X, _Point.Y);
	Result:=True;
end;
//----------------------------------------------------------------------------------------------------------------------
function IsPoint(const _Key: TzHash): Boolean;
var
	p: TzPoint;
begin
	Result:=ReadPoint(_Key, p);
end;
//----------------------------------------------------------------------------------------------------------------------
function WritePoint(const _Point: TzPoint): TzHash;
var
	inverse, x, y: TzField;
begin
	inverse:=FieldInverse(_Point.Z);
	FieldMul(x, _Point.X, inverse);
	FieldMul(y, _Point.Y, inverse);
	TzField(Result.Words):=Reduced(y);
	if FieldIsNegative(x) then Result.Words[3]:=Result.Words[3] or (UInt64(1) shl 63);
end;
//----------------------------------------------------------------------------------------------------------------------
// СЛОЖЕНИЕ. Формулы Hisil, Wong, Carter, Dawson (2008): одни и те же для любых двух точек, без особых случаев
//----------------------------------------------------------------------------------------------------------------------
function AddendOf(const _P: TzPoint): TzAddend;
begin
	FieldAdd(Result.YPlusX, _P.Y, _P.X);
	FieldSub(Result.YMinusX, _P.Y, _P.X);
	FieldAdd(Result.Z2, _P.Z, _P.Z);
	FieldMul(Result.T2D, _P.T, D2);
end;
//----------------------------------------------------------------------------------------------------------------------
// Вычесть точку — прибавить её же с обратным x: Y+X и Y−X меняются местами, T меняет знак
procedure AddTo(var _P: TzPoint; const _Q: TzAddend; _IsMinus: Boolean);
var
	a, b, c, z, e, f, g, h: TzField;
begin
	FieldSub(a, _P.Y, _P.X);
	FieldAdd(b, _P.Y, _P.X);
	if _IsMinus
	then
		begin
			FieldMul(a, a, _Q.YPlusX);
			FieldMul(b, b, _Q.YMinusX);
		end
	else
		begin
			FieldMul(a, a, _Q.YMinusX);
			FieldMul(b, b, _Q.YPlusX);
		end;
	FieldMul(c, _P.T, _Q.T2D);
	FieldMul(z, _P.Z, _Q.Z2);
	FieldSub(e, b, a);
	FieldAdd(h, b, a);
	if _IsMinus
	then
		begin
			FieldAdd(f, z, c);
			FieldSub(g, z, c);
		end
	else
		begin
			FieldSub(f, z, c);
			FieldAdd(g, z, c);
		end;
	FieldMul(_P.X, e, f);
	FieldMul(_P.Y, g, h);
	FieldMul(_P.T, e, h);
	FieldMul(_P.Z, f, g);
end;
//----------------------------------------------------------------------------------------------------------------------
// _WithT: T нужно только тому, кто дальше складывает. Между удвоениями его не считают
procedure DoubleIt(var _P: TzPoint; _WithT: Boolean);
var
	a, b, c, e, f, g, h: TzField;
begin
	FieldSquare(a, _P.X);
	FieldSquare(b, _P.Y);
	FieldSquare(c, _P.Z);
	FieldAdd(c, c, c);
	FieldAdd(h, a, b);
	FieldAdd(e, _P.X, _P.Y);
	FieldSquare(e, e);
	FieldSub(e, h, e);
	FieldSub(g, a, b);
	FieldAdd(f, c, g);
	FieldMul(_P.X, e, f);
	FieldMul(_P.Y, g, h);
	FieldMul(_P.Z, f, g);
	if _WithT then FieldMul(_P.T, e, h);
end;
//----------------------------------------------------------------------------------------------------------------------
function PointAdd(const _P, _Q: TzPoint): TzPoint;
begin
	Result:=_P;
	AddTo(Result, AddendOf(_Q), False);
end;
//----------------------------------------------------------------------------------------------------------------------
function PointDouble(const _P: TzPoint): TzPoint;
begin
	Result:=_P;
	DoubleIt(Result, True);
end;
//----------------------------------------------------------------------------------------------------------------------
// УМНОЖЕНИЕ
//----------------------------------------------------------------------------------------------------------------------
function MultiplesOf(const _P: TzPoint): TzMultiples;
var
	twice, p: TzPoint;
	i: Integer;
begin
	twice:=PointDouble(_P);
	p:=_P;
	Result[0]:=AddendOf(p);
	for i:=1 to 7 do
		begin
			AddTo(p, AddendOf(twice), False);
			Result[i]:=AddendOf(p);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
function BaseMultiples: TzMultiples;
begin
	Result:=BaseTable;
end;
//----------------------------------------------------------------------------------------------------------------------
type
	TDigits = array[0..256] of ShortInt;
//----------------------------------------------------------------------------------------------------------------------
// Число — в сумму ±1, ±3 … ±15, умноженных на степени двойки. По битам складывать пришлось бы на каждом втором, а так — на каждом шестом: пять бит
// подряд заменяет одна цифра, и вычитать точку так же легко, как прибавлять
function DigitsOf(const _A: TzHash): TDigits;
var
	i, digit, carry: Integer;
	//------------------------------------------------------------------------------------------------------------------
	function Bits(_From, _Count: Integer): Integer;
	var
		k: Integer;
	begin
		Result:=0;
		for k:=_From+_Count-1 downto _From do
			begin
				Result:=Result shl 1;
				if k<256 then Inc(Result, (_A.Bytes[k shr 3] shr (k and 7)) and 1);
			end;
	end;
	//------------------------------------------------------------------------------------------------------------------
begin
	FillChar(Result, SizeOf(Result), 0);
	carry:=0;
	i:=0;
	while i<=256 do
		begin
			digit:=Bits(i, 1)+carry;
			if not Odd(digit)
			then
				begin
					carry:=digit shr 1;
					Inc(i);
					Continue;
				end;
			digit:=Bits(i, 5)+carry;
			carry:=0;
			if digit>16
			then
				begin
					// 27 — это 32 − 5
					Dec(digit, 32);
					carry:=1;
				end;
			Result[i]:=ShortInt(digit);
			Inc(i, 5);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TwoProducts(const _A: TzHash; const _P: TzMultiples; const _B: TzHash; const _Q: TzMultiples): TzPoint;
var
	a, b: TDigits;
	i: Integer;
begin
	a:=DigitsOf(_A);
	b:=DigitsOf(_B);
	Result:=Neutral;
	i:=256;
	while (i>=0) and (a[i]=0) and (b[i]=0) do Dec(i);
	// со старшего конца: удвоить всё накопленное, прибавить своё
	while i>=0 do
		begin
			DoubleIt(Result, (a[i]<>0) or (b[i]<>0) or (i=0));
			if a[i]<>0 then AddTo(Result, _P[Abs(a[i]) shr 1], a[i]<0);
			if b[i]<>0 then AddTo(Result, _Q[Abs(b[i]) shr 1], b[i]<0);
			Dec(i);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
function IsInMainGroup(const _Key: TzHash): Boolean;
var
	p, r: TzPoint;
	table: TzMultiples;
begin
	Result:=False;
	if not ReadPoint(_Key, p) then Exit;
	table:=MultiplesOf(p);
	r:=TwoProducts(GROUP_ORDER, table, TzHash.Zero, table);
	// ноль — это x = 0 и y = 1
	Result:=FieldIsZero(r.X) and FieldIsEqual(r.Y, r.Z);
end;
//----------------------------------------------------------------------------------------------------------------------
// ТОЧКА ИЗ ХЕША
//----------------------------------------------------------------------------------------------------------------------
// Взять хеш и объявить его ключом нельзя: в половине случаев это не точка. Приём Elligator в пересказе CryptoNote: по любому числу n строятся два
// кандидата, и ровно один из них лежит на кривой, потому что двойка по модулю p корня не имеет.
//
//	w = 2n² + 1,  v = w² − 2A²n²
//	первый:  x = n·√(2A(A+2)·w/v), чётный;  z = −2An²
//	второй:  x =   √( A(A+2)·w/v), нечётный; z = −A
//	точка:   X = x·(z + w),  Y = z − w,  Z = z + w
//
// Почему именно так, здесь не важно: важно, что все узлы получают одну точку, а сколько это раз по B, не знает никто.
function NumberToPoint(const _Number: TzField): TzPoint;
var
	nn2, w, v, u, x, z: TzField;
	isOdd: Boolean;
begin
	FieldSquare(nn2, _Number);
	FieldAdd(nn2, nn2, nn2);               // 2n²
	FieldAdd(w, nn2, One);
	FieldSquare(v, w);
	FieldSquare(u, A);
	FieldMul(u, u, nn2);
	FieldSub(v, v, u);

	FieldMul(u, AA2Twice, w);
	isOdd:=not RootOfRatio(u, v, x);
	if not isOdd
	then
		begin
			FieldMul(x, x, _Number);
			FieldMul(z, A, nn2);
			z:=FieldNegative(z);
		end
	else
		begin
			FieldMul(u, AA2, w);
			RootOfRatio(u, v, x);
			z:=FieldNegative(A);
		end;
	if FieldIsNegative(x)<>isOdd then x:=FieldNegative(x);

	FieldAdd(Result.Z, z, w);
	FieldSub(Result.Y, z, w);
	Result.X:=x;                           // это уже x, а не X: переведём вместе с T
	FieldMul(Result.T, x, Result.Y);
	FieldMul(Result.X, x, Result.Z);
end;
//----------------------------------------------------------------------------------------------------------------------
function HashToPoint(const _Key: TzHash): TzPoint;
var
	hash: TzHash;
	i: Integer;
begin
	hash:=HashOf(@_Key, SizeOf(_Key));
	Result:=NumberToPoint(TzField(hash.Words));
	// восемь раз — и вредная часть исчезла: осталась точка главной подгруппы
	for i:=1 to 3 do DoubleIt(Result, i=3);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure Init;
var
	base: TzPoint;
begin
	One:=FieldOfInt(1);
	FieldMul(D, FieldNegative(FieldOfInt(121665)), FieldInverse(FieldOfInt(121666)));
	FieldAdd(D2, D, D);
	A:=FieldOfInt(A_OF_CURVE);
	AA2:=FieldOfInt(UInt64(A_OF_CURVE)*(A_OF_CURVE+2));
	FieldAdd(AA2Twice, AA2, AA2);
	Assert(ReadPoint(TzHash.FromHex(BASE_KEY), base));
	BaseTable:=MultiplesOf(base);
end;
//----------------------------------------------------------------------------------------------------------------------
initialization
	Init;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
