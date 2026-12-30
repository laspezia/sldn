//----------------------------------------------------------------------------------------------------------------------
// soldo.coins.memory — книга монет в памяти, для прогона всей цепочки
//----------------------------------------------------------------------------------------------------------------------
// Прогону (soldo.walk) книга нужна на полчаса и без обратного хода, поэтому диск ей ни к чему: 16 миллионов монет и 15 миллионов образов занимают чуть
// больше гигабайта. Что такое книга монет и какие вопросы ей задают — soldo.coins.
//----------------------------------------------------------------------------------------------------------------------
unit soldo.coins.memory;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.Generics.Collections,
	soldo.hash,
	soldo.coins;
//----------------------------------------------------------------------------------------------------------------------
type
	TzMemoryBook = class(TzCoinBook)
	private type
		TCoin = packed record
			Key: TzHash;
			Unlock: UInt32;
		end;
		TShelf = record                // монеты одной суммы
			Count: UInt32;
			Boxes: TArray<TArray<TCoin>>;
		end;
	private const
		// Монеты лежат коробками: самая большая полка — 12 миллионов одинаковых наград, одним куском её пришлось бы каждый раз копировать, чтобы продлить
		BOX = 4096;
		// Почти все сроки — высоты и помещаются в 32 бита. Остальные лежат отдельно, а здесь отметка
		LONG_UNLOCK = High(UInt32);
	private
		FPlaces: TDictionary<UInt64, Integer>;             // сумма -> полка
		FShelves: TArray<TShelf>;
		FShelfCount: Integer;
		FLongUnlocks: TDictionary<UInt64, UInt64>;         // полка и номер -> срок
		FShared: TObjectDictionary<UInt64, TList<TzSharedCoin>>;
		FSpent: TzHashSet;
		FCoinCount: UInt64;
		function ShelfOf(_Amount: UInt64): Integer;
	public
		constructor Create;
		destructor Destroy; override;
		function AddCoin(_Amount, _Unlock: UInt64; const _Key: TzHash; _Height: UInt32): UInt32; override;
		function FindCoin(_Amount: UInt64; _Number: UInt32; out _Key: TzHash; out _Unlock: UInt64): Boolean; override;
		function AddShared(_Amount, _Unlock: UInt64; const _Keys: TArray<TzHash>; _Needed: Byte): UInt32; override;
		function FindShared(_Amount: UInt64; _Number: UInt32; out _Coin: TzSharedCoin): Boolean; override;
		procedure SpendShared(_Amount: UInt64; _Number: UInt32); override;
		function Spend(const _KeyImage: TzHash): Boolean; override;
		function IsSpent(const _KeyImage: TzHash): Boolean; override;
		function SpentCount: UInt32;
		property CoinCount: UInt64 read FCoinCount;
		property AmountCount: Integer read FShelfCount;    // сколько разных сумм
	end;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
{$O+}
//----------------------------------------------------------------------------------------------------------------------
constructor TzMemoryBook.Create;
begin
	inherited;
	FPlaces:=TDictionary<UInt64, Integer>.Create;
	FLongUnlocks:=TDictionary<UInt64, UInt64>.Create;
	FShared:=TObjectDictionary<UInt64, TList<TzSharedCoin>>.Create([doOwnsValues]);
	FSpent:=TzHashSet.Create;
end;
//----------------------------------------------------------------------------------------------------------------------
destructor TzMemoryBook.Destroy;
begin
	FSpent.Free;
	FShared.Free;
	FLongUnlocks.Free;
	FPlaces.Free;
	inherited;
end;
//----------------------------------------------------------------------------------------------------------------------
// ОБЫЧНЫЕ МОНЕТЫ
//----------------------------------------------------------------------------------------------------------------------
function TzMemoryBook.ShelfOf(_Amount: UInt64): Integer;
begin
	if FPlaces.TryGetValue(_Amount, Result) then Exit;
	Result:=FShelfCount;
	if FShelfCount=Length(FShelves) then SetLength(FShelves, FShelfCount*2+64);
	Inc(FShelfCount);
	FPlaces.Add(_Amount, Result);
end;
//----------------------------------------------------------------------------------------------------------------------
function LongKey(_Shelf: Integer; _Number: UInt32): UInt64; inline;
begin
	Result:=UInt64(_Shelf) shl 32 or _Number;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzMemoryBook.AddCoin(_Amount, _Unlock: UInt64; const _Key: TzHash; _Height: UInt32): UInt32;
var
	place, last: Integer;
	coin: TCoin;
begin
	place:=ShelfOf(_Amount);
	Result:=FShelves[place].Count;
	last:=Result div BOX;
	if last=Length(FShelves[place].Boxes)
	then
		begin
			SetLength(FShelves[place].Boxes, last+1);
			SetLength(FShelves[place].Boxes[last], BOX);
		end;
	coin.Key:=_Key;
	if _Unlock<LONG_UNLOCK then coin.Unlock:=UInt32(_Unlock)
	else
		begin
			coin.Unlock:=LONG_UNLOCK;
			FLongUnlocks.Add(LongKey(place, Result), _Unlock);
		end;
	FShelves[place].Boxes[last][Result mod BOX]:=coin;
	Inc(FShelves[place].Count);
	Inc(FCoinCount);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzMemoryBook.FindCoin(_Amount: UInt64; _Number: UInt32; out _Key: TzHash; out _Unlock: UInt64): Boolean;
var
	place: Integer;
	coin: TCoin;
begin
	_Unlock:=0;
	Result:=FPlaces.TryGetValue(_Amount, place) and (_Number<FShelves[place].Count);
	if not Result then Exit;
	coin:=FShelves[place].Boxes[_Number div BOX][_Number mod BOX];
	_Key:=coin.Key;
	_Unlock:=coin.Unlock;
	if _Unlock=LONG_UNLOCK then _Unlock:=FLongUnlocks[LongKey(place, _Number)];
end;
//----------------------------------------------------------------------------------------------------------------------
// ОБЩИЕ МОНЕТЫ
//----------------------------------------------------------------------------------------------------------------------
function TzMemoryBook.AddShared(_Amount, _Unlock: UInt64; const _Keys: TArray<TzHash>; _Needed: Byte): UInt32;
var
	list: TList<TzSharedCoin>;
	coin: TzSharedCoin;
begin
	if not FShared.TryGetValue(_Amount, list)
	then
		begin
			list:=TList<TzSharedCoin>.Create;
			FShared.Add(_Amount, list);
		end;
	coin:=Default(TzSharedCoin);
	coin.Keys:=_Keys;
	coin.Needed:=_Needed;
	coin.Unlock:=_Unlock;
	Result:=UInt32(list.Add(coin));
end;
//----------------------------------------------------------------------------------------------------------------------
function TzMemoryBook.FindShared(_Amount: UInt64; _Number: UInt32; out _Coin: TzSharedCoin): Boolean;
var
	list: TList<TzSharedCoin>;
begin
	Result:=FShared.TryGetValue(_Amount, list) and (Int64(_Number)<list.Count);
	if Result then _Coin:=list[Integer(_Number)];
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzMemoryBook.SpendShared(_Amount: UInt64; _Number: UInt32);
var
	coin: TzSharedCoin;
begin
	if not FindShared(_Amount, _Number, coin) then Exit;
	coin.IsSpent:=True;
	FShared[_Amount][Integer(_Number)]:=coin;
end;
//----------------------------------------------------------------------------------------------------------------------
// ПОТРАЧЕННОЕ
//----------------------------------------------------------------------------------------------------------------------
function TzMemoryBook.IsSpent(const _KeyImage: TzHash): Boolean;
begin
	Result:=FSpent.Has(_KeyImage);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzMemoryBook.Spend(const _KeyImage: TzHash): Boolean;
begin
	Result:=FSpent.Add(_KeyImage);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzMemoryBook.SpentCount: UInt32;
begin
	Result:=FSpent.Count;
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
