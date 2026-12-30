//----------------------------------------------------------------------------------------------------------------------
// soldo.difficulty — сложность: сколько хешей в среднем надо перебрать ради одного блока
//----------------------------------------------------------------------------------------------------------------------
// Блоки должны выходить с ровным шагом, сколько бы машин ни работало. Поэтому сеть сама ставит себе планку: хеш блока, прочитанный как число,
// должен быть меньше 2^256 / сложность. При сложности 1000 годится в среднем один хеш из тысячи. Блоки пошли чаще — планка поднимается, реже —
// опускается. Никто её не назначает: каждый узел считает её сам по времени прошлых блоков и должен получить то же число до единицы.
//
// РАБОТА ЦЕПОЧКИ — сумма сложностей всех её блоков. Из двух веток верна та, где работы больше, а не та, что длиннее: длинную можно
// намайнить дёшево, работу — нет. Поэтому узел помнит не сложность каждого блока, а сумму до него включительно; сложность — это разность соседних.
//
// Способов посчитать за историю монеты было три, и старые блоки обязаны проходить по своим:
//
//	до 24 000		по 360 блокам, без самых ранних и самых поздних времён. Ответ ещё и умножался на число прошедших дней плюс
//					два — зачем, по истории кода не узнать, но теперь это тоже правило
//	до 14 500 000	(работа 30 последних блоков × 20 с) / (время, за которое они вышли)
//	дальше			по одному последнему блоку: сложность идёт к нужной на одну двадцатую пути. У тридцати блоков была слабость: после
//					простоя сети они выходили почти даром, а майнер, который пишет время из прошлого, получал лишнее
//----------------------------------------------------------------------------------------------------------------------
unit soldo.difficulty;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	soldo.hash;
//----------------------------------------------------------------------------------------------------------------------
// Сложность блока на высоте _Height. _Times и _Work — время и накопленная работа последних DIFFICULTY_MEMORY блоков перед ним, от старых к новым,
// без первого блока цепочки: у него время — ноль. Ответ 0 — число не поместилось, такой блок не принимают.
function NextDifficulty(_Height: UInt32; const _Times, _Work: array of UInt64): UInt64;
// Хватает ли хеша: хеш × сложность < 2^256
function IsHashEnough(const _Hash: TzHash; _Difficulty: UInt64): Boolean;
//----------------------------------------------------------------------------------------------------------------------
// Середина чисел: половина меньше, половина больше. Один враль со странным временем её почти не сдвинет, в отличие от среднего
function MedianOf(const _Values: array of UInt64): UInt64;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
{$O+}
// сложение по модулю 2^64 — часть правил: так считал первый узел
{$Q-}
{$R-}
//----------------------------------------------------------------------------------------------------------------------
uses
	soldo.params,
	soldo.wide;
//----------------------------------------------------------------------------------------------------------------------
const
	MAX_VALUES = 512;
//----------------------------------------------------------------------------------------------------------------------
type
	TSorted = array[0..MAX_VALUES-1] of UInt64;
//----------------------------------------------------------------------------------------------------------------------
// Вставками: времена блоков уже почти по порядку, и это быстрее общей сортировки
procedure Sort(const _Values: array of UInt64; _Count: Integer; out _Sorted: TSorted);
var
	i, j: Integer;
	v: UInt64;
begin
	Assert(_Count<=MAX_VALUES);
	for i:=0 to _Count-1 do
		begin
			v:=_Values[i];
			j:=i;
			while (j>0) and (_Sorted[j-1]>v) do
				begin
					_Sorted[j]:=_Sorted[j-1];
					Dec(j);
				end;
			_Sorted[j]:=v;
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
function MedianOf(const _Values: array of UInt64): UInt64;
var
	sorted: TSorted;
	n: Integer;
begin
	n:=Length(_Values);
	if n=0 then Exit(0);
	Sort(_Values, n, sorted);
	if Odd(n) then Result:=sorted[n div 2] else Result:=(sorted[n div 2-1]+sorted[n div 2]) div 2;
end;
//----------------------------------------------------------------------------------------------------------------------
// СПОСОБ ПЕРВЫЙ, до 24 000
//----------------------------------------------------------------------------------------------------------------------
function OldDifficulty(_Height: UInt32; const _Times, _Work: array of UInt64): UInt64;
var
	sorted: TSorted;
	count, first, last: Integer;
	span, total: UInt64;
begin
	// Помнят 380 блоков, берут 360 самых старых: последние двадцать в расчёт не идут
	count:=Length(_Times);
	if count>OLD_WINDOW then count:=OLD_WINDOW;
	if count<=1 then Exit(1);
	Sort(_Times, count, sorted);

	// по 60 самых ранних и самых поздних времён не считаются
	first:=0;
	last:=count-1;
	if count>OLD_WINDOW-2*OLD_CUT
	then
		begin
			first:=(count-(OLD_WINDOW-2*OLD_CUT)+1) div 2;
			last:=first+(OLD_WINDOW-2*OLD_CUT)-1;
		end;
	span:=sorted[last]-sorted[first];
	if span=0 then span:=1;
	total:=_Work[last]-_Work[first];
	if total>High(UInt64) div BLOCK_SECONDS then Exit(0);
	total:=total*BLOCK_SECONDS;
	if total+span-1<total then Exit(0);
	Result:=(total+span-1) div span;       // с округлением вверх
	// та самая прибавка за каждый день от начала цепочки
	if _Height>VERSION_4_HEIGHT then Inc(Result, Result*((BLOCKS_A_DAY+_Height) div BLOCKS_A_DAY));
end;
//----------------------------------------------------------------------------------------------------------------------
// СПОСОБ ВТОРОЙ, до перехода
//----------------------------------------------------------------------------------------------------------------------
function ZawyDifficulty(const _Times, _Work: array of UInt64; _BlockSeconds: UInt64): UInt64;
var
	count, first, i: Integer;
	earliest, latest, span, total: UInt64;
begin
	count:=Length(_Times);
	first:=0;
	if count>ZAWY_WINDOW then first:=count-ZAWY_WINDOW;
	if count-first<=1 then Exit(1);
	earliest:=_Times[first];
	latest:=earliest;
	for i:=first+1 to count-1 do
		begin
			if _Times[i]<earliest then earliest:=_Times[i];
			if _Times[i]>latest then latest:=_Times[i];
		end;
	span:=latest-earliest;
	if span=0 then span:=1;
	total:=_Work[count-1]-_Work[first];
	if total>High(UInt64) div _BlockSeconds then Exit(0);
	total:=total*_BlockSeconds;
	if High(UInt64)-total<span-1 then Exit(0);
	Result:=total div span;
end;
//----------------------------------------------------------------------------------------------------------------------
// СПОСОБ ТРЕТИЙ, с перехода
//----------------------------------------------------------------------------------------------------------------------
function ForkDifficulty(_Height: UInt32; const _Times, _Work: array of UInt64): UInt64;
var
	count, i: Integer;
	last, before, taken: UInt64;
	w: TzWide;
begin
	count:=Length(_Times);
	if count<2 then Exit(1);

	// Первый блок по новым правилам: машины те же, но хеш легче и времени на блок больше
	if not IsForked(_Height-1)
	then
		begin
			Result:=ZawyDifficulty(_Times, _Work, BLOCK_SECONDS_FORK)*FORK_SPEEDUP;
			if Result=0 then Result:=1;
			Exit;
		end;

	// Сколько шёл последний блок. Отсчёт — от самого позднего времени перед ним, а не от предыдущего блока: время из прошлого иначе засчиталось
	// бы дважды, в этом блоке и в следующем
	before:=0;
	i:=count-1-FORK_TIME_WINDOW;
	if i<0 then i:=0;
	while i<count-1 do
		begin
			if _Times[i]>before then before:=_Times[i];
			Inc(i);
		end;
	taken:=0;
	if _Times[count-1]>before then taken:=_Times[count-1]-before;
	if taken>FORK_LONGEST then taken:=FORK_LONGEST;

	// Блок в срок оставляет сложность прежней: 20×120 / (19×120 + 120) = 1
	last:=_Work[count-1]-_Work[count-2];
	w:=WideDiv(WideMul(last, FORK_PARTS*BLOCK_SECONDS_FORK), UInt32((FORK_PARTS-1)*BLOCK_SECONDS_FORK+taken));
	if w.High<>0 then Exit(0);
	Result:=w.Low;
	// Двадцатая часть маленького числа — ноль, и новая цепочка не сдвинулась бы с места
	if taken<BLOCK_SECONDS_FORK then Inc(last) else last:=1;
	if Result<last then Result:=last;
end;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
function NextDifficulty(_Height: UInt32; const _Times, _Work: array of UInt64): UInt64;
begin
	Assert(Length(_Times)=Length(_Work));
	if IsForked(_Height) then Result:=ForkDifficulty(_Height, _Times, _Work)
	else if _Height>=ZAWY_HEIGHT then Result:=ZawyDifficulty(_Times, _Work, BLOCK_SECONDS)
	else Result:=OldDifficulty(_Height, _Times, _Work);
end;
//----------------------------------------------------------------------------------------------------------------------
// Умножаем в столбик и смотрим только, вылез ли перенос за 256 бит
function IsHashEnough(const _Hash: TzHash; _Difficulty: UInt64): Boolean;
var
	i: Integer;
	carry: UInt64;
	w: TzWide;
begin
	carry:=0;
	for i:=0 to 3 do
		begin
			w:=WideMul(_Hash.Words[i], _Difficulty);
			Inc(w.Low, carry);
			if w.Low<carry then Inc(w.High);
			carry:=w.High;
		end;
	Result:=carry=0;
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
