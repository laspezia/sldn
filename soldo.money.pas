//----------------------------------------------------------------------------------------------------------------------
// soldo.money — деньги: сколько новых монет даёт блок и когда их можно тратить
//----------------------------------------------------------------------------------------------------------------------
// Новые монеты берутся только из награды майнеру. Её размер — не его дело: правило одно на всех, и блок, где взято лишнее, сеть не примет.
//
// ЛОТЕРЕЯ. Обычная награда умножается на число, которое зависит от хеша предыдущего блока. Из записи хеша (64 знака) берут семь, каждый шестой:
// 7-й, 13-й … 43-й, и смотрят, сколько из них совпало. Семь одинаковых — в сто тысяч раз больше обычного:
//
//	совпало	множитель	примерно раз в … блоков
//	1–2		1			—
//	3		2			10
//	4		100			140
//	5		1 000		3 500
//	6		10 000		160 000
//	7		100 000		17 миллионов
//
// Подделать лотерею нельзя: предыдущий блок уже найден. А вот решать, стоит ли сейчас добывать, можно — множитель следующего блока виден заранее.
//
// ШТРАФ. Блок больше мегабайта (или середины последних ста, если они больше) теряет часть награды, вдвое больший не примут вовсе. Иначе один
// майнер бесплатно раздул бы цепочку, которую хранить всем.
//
// Комиссии платежей в новые монеты не входят: это уже существующие монеты, они переходят майнеру сверх награды.
//----------------------------------------------------------------------------------------------------------------------
unit soldo.money;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	soldo.hash;
//----------------------------------------------------------------------------------------------------------------------
type
	TzReward = record
		NewCoins: UInt64;              // появилось из ничего, уже со штрафом
		Due: UInt64;                   // причитается майнеру: они же и комиссии
	end;
//----------------------------------------------------------------------------------------------------------------------
// Сколько знаков совпало, от 1 до 7; у нулевого хеша — 0, лотереи ещё нет
function LotteryLevel(const _Previous: TzHash): Integer;
function LotteryFactor(_Level: Integer): UInt64;
// Награда без штрафа и комиссий. _Generated — сколько монет вышло до этого блока, _Previous — хеш предыдущего
function BaseReward(_Height: UInt32; _Generated: UInt64; const _Previous: TzHash): UInt64;
// _MedianSize — середина размеров последних SIZE_WINDOW блоков. False — блок слишком велик, награды нет никакой
function FindReward(_Height: UInt32; _Size, _MedianSize, _Generated, _Fees: UInt64; const _Previous: TzHash;
	out _Reward: TzReward): Boolean;
// Взял ли майнер положенное
function IsRewardRight(_Height: UInt32; _Taken, _Due, _Fees: UInt64): Boolean;
// С какой высоты можно тратить награду этого блока
function RewardUnlock(_Height: UInt32): UInt64;
// Предел размера блока со всеми платежами. Растёт на 100 КБ в год: память дешевеет
function MaxBlockSize(_Height: UInt64): UInt64;
// Сумма — в круглые монеты: 1234 — это 4, 30, 200 и 1000, от мелких к крупным. Круглых сумм мало, у каждой много одинаковых монет, и есть среди чего прятаться.
// Мелочь меньше DUST остаётся одной монетой
function DigitsOfAmount(_Amount: UInt64): TArray<UInt64>;
//----------------------------------------------------------------------------------------------------------------------
// «12 345.678900»: для человека, тысячи отделены пробелом
function MoneyToStr(_Amount: UInt64): string;
// «1», «0.01»: точка — разделитель, знаков после неё не больше шести
function TryStrToMoney(const _Text: string; out _Amount: UInt64): Boolean;
// число с тысячами
function NumberToStr(_Value: UInt64): string;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
{$O+}
{$Q-}
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils,
	soldo.params,
	soldo.wide;
//----------------------------------------------------------------------------------------------------------------------
function LotteryLevel(const _Previous: TzHash): Integer;
var
	count: array[0..15] of Byte;
	i, digit: Integer;
begin
	Result:=0;
	if _Previous.IsZero then Exit;
	FillChar(count, SizeOf(count), 0);
	for i:=1 to 7 do
		begin
			// знаки записи с номерами 6, 12 … 42 от нуля; номера чётные, значит, это старшие половины байтов 3, 6 … 21
			digit:=_Previous.Bytes[3*i] shr 4;
			Inc(count[digit]);
			if count[digit]>Result then Result:=count[digit];
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
function LotteryFactor(_Level: Integer): UInt64;
const
	FACTORS: array[0..7] of UInt64 = (1, 1, 1, 2, 100, 1000, 10000, 100000);
begin
	Result:=FACTORS[_Level];
end;
//----------------------------------------------------------------------------------------------------------------------
function BaseReward(_Height: UInt32; _Generated: UInt64; const _Previous: TzHash): UInt64;
var
	factor: UInt64;
begin
	if _Generated>MONEY_SUPPLY then Exit(1);
	factor:=LotteryFactor(LotteryLevel(_Previous));
	if IsForked(_Height) then Result:=FORK_REWARD*factor
	else if _Height>=SMALL_REWARD_HEIGHT then Result:=SMALL_REWARD*factor
	else if _Height>=RUSH_FIRST+RUSH_COUNT then Result:=COMMON_REWARD*factor
	else if _Height>=RUSH_FIRST
	then
		begin
			// выигрыш премиальных блоков впятеро больше
			if factor>1 then Result:=RUSH_REWARD*factor*5 else Result:=RUSH_REWARD;
		end
	else if _Height=PREMINE_HEIGHT then Result:=PREMINE_REWARD
	else Result:=0;
end;
//----------------------------------------------------------------------------------------------------------------------
// Награда × (1 − (лишний размер / середина)²): чуть больше нормы — почти даром, вдвое — ничего
function Penalized(_Amount, _Size, _Median: UInt64): UInt64;
var
	w: TzWide;
begin
	if (_Amount=0) or (_Size<=_Median) then Exit(_Amount);
	w:=WideMul(_Amount, _Size*(2*_Median-_Size));
	w:=WideDiv(WideDiv(w, UInt32(_Median)), UInt32(_Median));
	Result:=w.Low;
end;
//----------------------------------------------------------------------------------------------------------------------
function FindReward(_Height: UInt32; _Size, _MedianSize, _Generated, _Fees: UInt64; const _Previous: TzHash;
	out _Reward: TzReward): Boolean;
begin
	_Reward:=Default(TzReward);
	if _MedianSize<FREE_BLOCK_SIZE then _MedianSize:=FREE_BLOCK_SIZE;
	Result:=_Size<=2*_MedianSize;
	if not Result then Exit;
	_Reward.NewCoins:=Penalized(BaseReward(_Height, _Generated, _Previous), _Size, _MedianSize);
	_Reward.Due:=_Reward.NewCoins+_Fees;
end;
//----------------------------------------------------------------------------------------------------------------------
function IsRewardRight(_Height: UInt32; _Taken, _Due, _Fees: UInt64): Boolean;
begin
	if IsForked(_Height) then Result:=_Taken=_Due
	else
		// Старая ошибка: комиссии в _Due уже есть, а прибавлены ещё раз, и взять их можно было дважды. До перехода правило остаётся таким,
		// хотя в настоящей цепочке этим никто не воспользовался
		Result:=(_Taken>=_Due) and (_Taken<=_Due+_Fees);
end;
//----------------------------------------------------------------------------------------------------------------------
function RewardUnlock(_Height: UInt32): UInt64;
begin
	Result:=UInt64(_Height)+MaturityAt(_Height);
	if IsForked(_Height) then Exit;        // в пробной сети переход раньше конца премиальных блоков
	if _Height<RUSH_FIRST then Result:=UInt64(_Height)+1
	else if _Height<RUSH_FIRST+RUSH_COUNT then Result:=UInt64(_Height)+RUSH_MATURITY;
end;
//----------------------------------------------------------------------------------------------------------------------
function MaxBlockSize(_Height: UInt64): UInt64;
begin
	Result:=MAX_BLOCK_START+_Height*MAX_BLOCK_GROWTH div MAX_BLOCK_GROWTH_BLOCKS;
end;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
function NumberToStr(_Value: UInt64): string;
var
	at: Integer;
begin
	Result:=UIntToStr(_Value);
	at:=Length(Result)-2;
	while at>1 do
		begin
			Insert(' ', Result, at);
			Dec(at, 3);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
function MoneyToStr(_Amount: UInt64): string;
begin
	Result:=NumberToStr(_Amount div SLD)+'.'+Format('%.*d', [MONEY_DIGITS, Integer(_Amount mod SLD)]);
end;
//----------------------------------------------------------------------------------------------------------------------
function TryStrToMoney(const _Text: string; out _Amount: UInt64): Boolean;
var
	parts: TArray<string>;
	whole, rest: UInt64;
begin
	_Amount:=0;
	rest:=0;
	parts:=_Text.Split(['.']);
	Result:=(Length(parts) in [1, 2]) and TryStrToUInt64(parts[0], whole) and (whole<=High(UInt64) div SLD-1);
	if not Result then Exit;
	if Length(parts)=2
	then
		Result:=(Length(parts[1])<=MONEY_DIGITS) and TryStrToUInt64(parts[1].PadRight(MONEY_DIGITS, '0'), rest);
	if Result then _Amount:=whole*SLD+rest;
end;
//----------------------------------------------------------------------------------------------------------------------
function DigitsOfAmount(_Amount: UInt64): TArray<UInt64>;
var
	order, coin, small: UInt64;
	isSmallDone: Boolean;
begin
	Result:=nil;
	small:=0;
	isSmallDone:=False;
	order:=1;
	while _Amount<>0 do
		begin
			coin:=(_Amount mod 10)*order;
			_Amount:=_Amount div 10;
			order:=order*10;
			if small+coin<=DUST then Inc(small, coin)
			else
				begin
					if not isSmallDone and (small<>0)
					then
						begin
							Result:=Result+[small];
							isSmallDone:=True;
						end;
					if coin<>0 then Result:=Result+[coin];
				end;
		end;
	if not isSmallDone and (small<>0) then Result:=Result+[small];
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
