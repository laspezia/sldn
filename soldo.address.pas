//----------------------------------------------------------------------------------------------------------------------
// soldo.address — адрес: то, что человек диктует, чтобы ему заплатили
//----------------------------------------------------------------------------------------------------------------------
// В адресе два открытых ключа. Один — «трата»: закрытая половина от него нужна, чтобы потратить. Другой — «просмотр»: по его закрытой половине хозяин узнаёт
// в цепочке свои монеты.
//
// В самой цепочке адресов нет (soldo.tx), и узлу они почти не нужны. Единственный, кому узел платит сам, — майнер: награду надо кому-то выписать.
//
// ЗАПИСЬ. Байты: приставка монеты (117, поэтому адреса начинаются с SLD), два ключа и четыре байта проверки — начало хеша всего предыдущего. Опечатка почти наверняка
// их не пройдёт. Потом — Base58: цифры и буквы без похожих друг на друга 0, O, I, l. От биткойновской она отличается тем, что переводят не всё число сразу,
// а кусками по восемь байтов — в одиннадцать знаков: длина тогда всегда одна.
//----------------------------------------------------------------------------------------------------------------------
unit soldo.address;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils,
	soldo.hash;
//----------------------------------------------------------------------------------------------------------------------
type
	TzAddress = record
		Spend, View: TzHash;
		// False — это не адрес Soldo: опечатка, другая монета или негодные ключи
		class function TryParse(const _Text: string; out _Address: TzAddress): Boolean; static;
		function ToString: string;
	end;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
uses
	soldo.params,
	soldo.bytes,
	soldo.wide,
	soldo.curve;
//----------------------------------------------------------------------------------------------------------------------
const
	CHECK_SIZE = 4;
	DIGITS = '123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz';
	// сколько знаков займёт кусок из стольких байтов
	CHARS: array[0..8] of Integer = (0, 2, 3, 5, 6, 7, 9, 10, 11);
//----------------------------------------------------------------------------------------------------------------------
function Encode(const _Data: TBytes): string;
var
	at, size, i: Integer;
	number: UInt64;
	piece: string;
begin
	Result:='';
	at:=0;
	while at<Length(_Data) do
		begin
			size:=Length(_Data)-at;
			if size>8 then size:=8;
			number:=0;
			for i:=0 to size-1 do number:=number shl 8 or _Data[at+i];
			piece:=StringOfChar(DIGITS[1], CHARS[size]);
			i:=Length(piece);
			while number>0 do
				begin
					piece[i]:=DIGITS[number mod 58+1];
					number:=number div 58;
					Dec(i);
				end;
			Result:=Result+piece;
			Inc(at, size);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
function Decode(const _Text: string; out _Data: TBytes): Boolean;
var
	at, chars_, size, i, digit: Integer;
	number: UInt64;
	product: TzWide;
	piece: TBytes;
begin
	_Data:=nil;
	Result:=False;
	at:=1;
	while at<=Length(_Text) do
		begin
			chars_:=Length(_Text)-at+1;
			if chars_>11 then chars_:=11;
			size:=1;
			while (size<=8) and (CHARS[size]<>chars_) do Inc(size);
			if size>8 then Exit;               // такой длины у куска не бывает
			number:=0;
			for i:=at to at+chars_-1 do
				begin
					digit:=Pos(_Text[i], DIGITS)-1;
					if digit<0 then Exit;
					product:=WideMul(number, 58);
					if (product.High<>0) or (product.Low>High(UInt64)-UInt64(digit)) then Exit;
					number:=product.Low+UInt64(digit);
				end;
			// число не из этого куска: байтов у него меньше
			if (size<8) and (number shr (8*size)<>0) then Exit;
			SetLength(piece, size);
			for i:=size-1 downto 0 do
				begin
					piece[i]:=Byte(number);
					number:=number shr 8;
				end;
			_Data:=_Data+piece;
			Inc(at, chars_);
		end;
	Result:=True;
end;
//----------------------------------------------------------------------------------------------------------------------
class function TzAddress.TryParse(const _Text: string; out _Address: TzAddress): Boolean;
var
	data: TBytes;
	hash: TzHash;
	r: TzReader;
	size: Integer;
begin
	_Address:=Default(TzAddress);
	Result:=False;
	if not Decode(_Text, data) or (Length(data)<=CHECK_SIZE) then Exit;
	size:=Length(data)-CHECK_SIZE;
	hash:=HashOf(Pointer(data), size);
	if not CompareMem(@hash, @data[size], CHECK_SIZE) then Exit;
	try
		r:=TzReader.Create(Pointer(data), size);
		if r.Num64<>ADDRESS_PREFIX then Exit;
		_Address.Spend:=r.Hash;
		_Address.View:=r.Hash;
		Result:=r.IsEnd and IsPoint(_Address.Spend) and IsPoint(_Address.View);
	except
		on EzBroken do Result:=False;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzAddress.ToString: string;
var
	w: TzWriter;
	hash: TzHash;
begin
	w.Clear;
	w.Num(ADDRESS_PREFIX);
	w.Hash(Spend);
	w.Hash(View);
	hash:=w.ToHash;
	w.Raw(@hash, CHECK_SIZE);
	Result:=Encode(w.ToBytes);
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
