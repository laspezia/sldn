//----------------------------------------------------------------------------------------------------------------------
// soldo.parcel — посылка: чем узлы обмениваются, пока это ещё не блок и не платёж
//----------------------------------------------------------------------------------------------------------------------
// Посылка — набор именованных значений, как ini или JSON, только в байтах:
//
//	current_height	= 14365613
//	top_id			= 32 байта
//	node_data		= раздел, внутри опять имена и значения
//
// Имена едут вместе со значениями, поэтому новое поле старому узлу не мешает: незнакомое имя он просто не спросит. У блоков и платежей так нельзя — там каждый
// байт входит в хеш (soldo.bytes), а здесь важен только смысл.
//
// Как лежит. Девять байтов приметы и версии, потом раздел: сколько в нём значений и сами значения — длина имени, имя, вид, данные. Чисел восемь видов, по ширине и
// знаку; байты — длина и содержимое; список — вид с поднятым старшим битом, количество и элементы без имён. Длины записаны своим способом: два младших бита первого
// байта говорят, сколько байтов займёт число.
//
// ЧУЖИЕ ДАННЫЕ. Посылку прислал неизвестно кто, поэтому: память — под то, что действительно пришло, а не под обещанное; глубина вложенности — не больше
// шестнадцати, иначе разбор кончился бы вместе со стеком; значений — не больше двух миллионов.
//----------------------------------------------------------------------------------------------------------------------
unit soldo.parcel;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils,
	soldo.hash,
	soldo.bytes;
//----------------------------------------------------------------------------------------------------------------------
type
	// Собирает раздел. Порядок и ширина чисел — те же, что у C++-узла: понять его можно и иначе, но одинаковые байты легче сличать
	TzParcelWriter = record
	private
		FBody: TzWriter;
		FCount: Integer;
		procedure Name(const _Name: AnsiString; _Kind: Byte);
		procedure Blob(_Data: Pointer; _Size: NativeInt);
	public
		procedure Clear;
		procedure Num8(const _Name: AnsiString; _Value: Byte);
		procedure Num32(const _Name: AnsiString; _Value: UInt32);
		procedure Num64(const _Name: AnsiString; _Value: UInt64);
		procedure Bytes(const _Name: AnsiString; const _Data: TBytes);
		// то же, но пустое не пишется вовсе
		procedure Raw(const _Name: AnsiString; _Data: Pointer; _Size: NativeInt);
		procedure Hash(const _Name: AnsiString; const _Hash: TzHash);
		procedure Hashes(const _Name: AnsiString; const _Hashes: TArray<TzHash>);
		procedure Bool(const _Name: AnsiString; _Value: Boolean);
		procedure Nums32(const _Name: AnsiString; const _Values: TArray<UInt32>);
		procedure Nums64(const _Name: AnsiString; const _Values: TArray<UInt64>);
		procedure Section(const _Name: AnsiString; const _Section: TzParcelWriter);
		// Пустой список не пишется: ноль элементов и нет поля — одно и то же
		procedure List(const _Name: AnsiString; const _Items: TArray<TBytes>);
		procedure Sections(const _Name: AnsiString; const _Items: TArray<TzParcelWriter>);
		function ToBytes: TBytes;
	end;
//----------------------------------------------------------------------------------------------------------------------
	TzParcelKind = (pkNumber, pkBytes, pkSection, pkList, pkOther);
	// Прочитанное значение. Спросить можно любое имя: нет такого — ноль или пусто. Но если оно есть и другого вида, это обман, и посылка негодна вся (EzBroken)
	TzParcel = class
	private
		FKind: TzParcelKind;
		FNumber: UInt64;
		FBytes: TBytes;
		FNames: TArray<AnsiString>;        // у раздела
		FItems: TArray<TzParcel>;
		function Find(const _Name: AnsiString; _Kind: TzParcelKind): TzParcel;
	public
		destructor Destroy; override;
		class function Read(const _Data: TBytes): TzParcel; static;
		function Num(const _Name: AnsiString): UInt64;
		function Bytes(const _Name: AnsiString): TBytes;
		// ровно столько байтов или ничего
		procedure Raw(const _Name: AnsiString; _Target: Pointer; _Size: NativeInt);
		function Hash(const _Name: AnsiString): TzHash;
		function Hashes(const _Name: AnsiString): TArray<TzHash>;
		// Раздела нет — nil
		function Section(const _Name: AnsiString): TzParcel;
		function Sections(const _Name: AnsiString): TArray<TzParcel>;
		function List(const _Name: AnsiString): TArray<TBytes>;
		function Nums(const _Name: AnsiString): TArray<UInt64>;
	end;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
const
	SIGN: array[0..8] of Byte = ($01, $11, $01, $01, $01, $01, $02, $01, 1);   // приметы и версия
	KIND_INT64 = 1;
	KIND_INT32 = 2;
	KIND_INT16 = 3;
	KIND_INT8 = 4;
	KIND_UINT64 = 5;
	KIND_UINT32 = 6;
	KIND_UINT16 = 7;
	KIND_UINT8 = 8;
	KIND_DOUBLE = 9;
	KIND_BYTES = 10;
	KIND_BOOL = 11;
	KIND_SECTION = 12;
	KIND_LIST = 13;
	LIST_FLAG = $80;
	MAX_DEPTH = 16;
	MAX_VALUES = 2000000;
	MAX_BYTES = 100*1024*1024;
//----------------------------------------------------------------------------------------------------------------------
// Длина. Два младших бита — сколько байтов она заняла: 1, 2, 4 или 8
procedure WriteLength(var _W: TzWriter; _Value: UInt64);
var
	mark, size: Integer;
	bytes: UInt64;
begin
	if _Value<1 shl 6 then mark:=0
	else if _Value<1 shl 14 then mark:=1
	else if _Value<1 shl 30 then mark:=2
	else mark:=3;
	size:=1 shl mark;
	bytes:=(_Value shl 2) or UInt64(mark);
	_W.Raw(@bytes, size);
end;
//----------------------------------------------------------------------------------------------------------------------
function ReadLength(var _R: TzReader): UInt64;
var
	first: Byte;
begin
	first:=_R.Tag;
	Result:=first;
	_R.Raw(PByte(@Result)+1, 1 shl (first and 3)-1);
	Result:=Result shr 2;
end;
//----------------------------------------------------------------------------------------------------------------------
// TzParcelWriter
//----------------------------------------------------------------------------------------------------------------------
procedure TzParcelWriter.Clear;
begin
	FBody.Clear;
	FCount:=0;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzParcelWriter.Name(const _Name: AnsiString; _Kind: Byte);
begin
	FBody.Tag(Byte(Length(_Name)));
	FBody.Raw(Pointer(_Name), Length(_Name));
	FBody.Tag(_Kind);
	Inc(FCount);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzParcelWriter.Blob(_Data: Pointer; _Size: NativeInt);
begin
	WriteLength(FBody, UInt64(_Size));
	FBody.Raw(_Data, _Size);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzParcelWriter.Num8(const _Name: AnsiString; _Value: Byte);
begin
	Name(_Name, KIND_UINT8);
	FBody.Tag(_Value);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzParcelWriter.Num32(const _Name: AnsiString; _Value: UInt32);
begin
	Name(_Name, KIND_UINT32);
	FBody.Raw(@_Value, SizeOf(_Value));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzParcelWriter.Num64(const _Name: AnsiString; _Value: UInt64);
begin
	Name(_Name, KIND_UINT64);
	FBody.Raw(@_Value, SizeOf(_Value));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzParcelWriter.Bytes(const _Name: AnsiString; const _Data: TBytes);
begin
	Name(_Name, KIND_BYTES);
	Blob(Pointer(_Data), Length(_Data));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzParcelWriter.Raw(const _Name: AnsiString; _Data: Pointer; _Size: NativeInt);
begin
	if _Size=0 then Exit;
	Name(_Name, KIND_BYTES);
	Blob(_Data, _Size);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzParcelWriter.Hash(const _Name: AnsiString; const _Hash: TzHash);
begin
	Raw(_Name, @_Hash, SizeOf(_Hash));
end;
//----------------------------------------------------------------------------------------------------------------------
// Хеши — не список, а одни байты подряд: у списка у каждого была бы ещё и своя длина
procedure TzParcelWriter.Hashes(const _Name: AnsiString; const _Hashes: TArray<TzHash>);
begin
	Raw(_Name, Pointer(_Hashes), Length(_Hashes)*SizeOf(TzHash));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzParcelWriter.Bool(const _Name: AnsiString; _Value: Boolean);
begin
	Name(_Name, KIND_BOOL);
	FBody.Tag(Ord(_Value));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzParcelWriter.Nums32(const _Name: AnsiString; const _Values: TArray<UInt32>);
begin
	if _Values=nil then Exit;
	Name(_Name, KIND_UINT32 or LIST_FLAG);
	WriteLength(FBody, UInt64(Length(_Values)));
	FBody.Raw(Pointer(_Values), Length(_Values)*SizeOf(UInt32));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzParcelWriter.Nums64(const _Name: AnsiString; const _Values: TArray<UInt64>);
begin
	if _Values=nil then Exit;
	Name(_Name, KIND_UINT64 or LIST_FLAG);
	WriteLength(FBody, UInt64(Length(_Values)));
	FBody.Raw(Pointer(_Values), Length(_Values)*SizeOf(UInt64));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzParcelWriter.Section(const _Name: AnsiString; const _Section: TzParcelWriter);
var
	data: TBytes;
begin
	Name(_Name, KIND_SECTION);
	WriteLength(FBody, UInt64(_Section.FCount));
	data:=_Section.FBody.ToBytes;
	FBody.Raw(Pointer(data), Length(data));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzParcelWriter.List(const _Name: AnsiString; const _Items: TArray<TBytes>);
var
	item: TBytes;
begin
	if _Items=nil then Exit;
	Name(_Name, KIND_BYTES or LIST_FLAG);
	WriteLength(FBody, UInt64(Length(_Items)));
	for item in _Items do Blob(Pointer(item), Length(item));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzParcelWriter.Sections(const _Name: AnsiString; const _Items: TArray<TzParcelWriter>);
var
	i: Integer;
	data: TBytes;
begin
	if _Items=nil then Exit;
	Name(_Name, KIND_SECTION or LIST_FLAG);
	WriteLength(FBody, UInt64(Length(_Items)));
	for i:=0 to High(_Items) do
		begin
			WriteLength(FBody, UInt64(_Items[i].FCount));
			data:=_Items[i].FBody.ToBytes;
			FBody.Raw(Pointer(data), Length(data));
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzParcelWriter.ToBytes: TBytes;
var
	w: TzWriter;
	data: TBytes;
begin
	w.Clear;
	w.Raw(@SIGN, SizeOf(SIGN));
	WriteLength(w, UInt64(FCount));
	data:=FBody.ToBytes;
	w.Raw(Pointer(data), Length(data));
	Result:=w.ToBytes;
end;
//----------------------------------------------------------------------------------------------------------------------
// ЧТЕНИЕ
//----------------------------------------------------------------------------------------------------------------------
function ReadSection(var _R: TzReader; _Depth: Integer; var _Values: Integer): TzParcel; forward;
//----------------------------------------------------------------------------------------------------------------------
procedure CheckDepth(_Depth: Integer);
begin
	if _Depth>MAX_DEPTH then raise EzBroken.Create('A message is nested too deep');
end;
//----------------------------------------------------------------------------------------------------------------------
function ReadBlob(var _R: TzReader): TBytes;
var
	size: UInt64;
begin
	size:=ReadLength(_R);
	// место — только под то, что уже пришло
	if (size>MAX_BYTES) or (size>UInt64(_R.Left)) then raise EzBroken.Create('A message promises more than it has');
	SetLength(Result, size);
	_R.Raw(Pointer(Result), size);
end;
//----------------------------------------------------------------------------------------------------------------------
function ReadList(var _R: TzReader; _Kind: Byte; _Depth: Integer; var _Values: Integer): TzParcel; forward;
//----------------------------------------------------------------------------------------------------------------------
function ReadValue(var _R: TzReader; _Kind: Byte; _Depth: Integer; var _Values: Integer): TzParcel;
	//------------------------------------------------------------------------------------------------------------------
	// Число со знаком становится шире вместе со знаком, как у C++-узла: иначе −1 в один байт стала бы 255
	function Number(_Size: Integer; _IsSigned: Boolean): UInt64;
	begin
		Result:=0;
		_R.Raw(@Result, _Size);
		if not _IsSigned then Exit;
		case _Size of
			1: Result:=UInt64(Int64(Int8(Result)));
			2: Result:=UInt64(Int64(Int16(Result)));
			4: Result:=UInt64(Int64(Int32(Result)));
		end;
	end;
	//------------------------------------------------------------------------------------------------------------------
begin
	Inc(_Values);
	if _Values>MAX_VALUES then raise EzBroken.Create('Too many values in a message');
	if _Kind=KIND_SECTION then Exit(ReadSection(_R, _Depth+1, _Values));
	if _Kind=KIND_LIST then Exit(ReadList(_R, _Kind, _Depth+1, _Values));
	Result:=TzParcel.Create;
	try
		Result.FKind:=pkNumber;
		case _Kind of
			KIND_INT64, KIND_UINT64: Result.FNumber:=Number(8, False);
			KIND_INT32: Result.FNumber:=Number(4, True);
			KIND_UINT32: Result.FNumber:=Number(4, False);
			KIND_INT16: Result.FNumber:=Number(2, True);
			KIND_UINT16: Result.FNumber:=Number(2, False);
			KIND_INT8: Result.FNumber:=Number(1, True);
			KIND_UINT8: Result.FNumber:=Number(1, False);
			KIND_BYTES:
				begin
					Result.FKind:=pkBytes;
					Result.FBytes:=ReadBlob(_R);
				end;
			// дробь и «да-нет» никому из нас не нужны, но чужой узел вправе их прислать
			KIND_DOUBLE, KIND_BOOL:
				begin
					Result.FKind:=pkOther;
					if _Kind=KIND_DOUBLE then _R.Skip(8) else _R.Skip(1);
				end;
		else
			raise EzBroken.Create('Unknown kind of a value in a message');
		end;
	except
		Result.Free;
		raise;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// Дописать элемент, место добавляя понемногу
procedure Append(_Parcel, _Item: TzParcel; var _Count: Integer);
begin
	if _Count=Length(_Parcel.FItems) then SetLength(_Parcel.FItems, 2*_Count+4);
	_Parcel.FItems[_Count]:=_Item;
	Inc(_Count);
end;
//----------------------------------------------------------------------------------------------------------------------
function ReadList(var _R: TzReader; _Kind: Byte; _Depth: Integer; var _Values: Integer): TzParcel;
var
	left: UInt64;
	count: Integer;
begin
	CheckDepth(_Depth);
	Result:=TzParcel.Create;
	try
		Result.FKind:=pkList;
		count:=0;
		left:=ReadLength(_R);
		while left>0 do
			begin
				Append(Result, ReadValue(_R, _Kind, _Depth, _Values), count);
				Dec(left);
			end;
		SetLength(Result.FItems, count);
	except
		Result.Free;
		raise;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function ReadSection(var _R: TzReader; _Depth: Integer; var _Values: Integer): TzParcel;
var
	left: UInt64;
	count: Integer;
	name: AnsiString;
	kind: Byte;
begin
	CheckDepth(_Depth);
	Result:=TzParcel.Create;
	try
		Result.FKind:=pkSection;
		count:=0;
		left:=ReadLength(_R);
		while left>0 do
			begin
				SetLength(name, _R.Tag);
				_R.Raw(Pointer(name), Length(name));
				kind:=_R.Tag;
				if kind and LIST_FLAG<>0 then Append(Result, ReadList(_R, kind and not LIST_FLAG, _Depth+1, _Values), count)
				else Append(Result, ReadValue(_R, kind, _Depth, _Values), count);
				if Length(Result.FNames)<Length(Result.FItems) then SetLength(Result.FNames, Length(Result.FItems));
				Result.FNames[count-1]:=name;
				Dec(left);
			end;
		SetLength(Result.FItems, count);
		SetLength(Result.FNames, count);
	except
		Result.Free;
		raise;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
class function TzParcel.Read(const _Data: TBytes): TzParcel;
var
	r: TzReader;
	head: array[0..High(SIGN)] of Byte;
	values: Integer;
begin
	r:=TzReader.Create(_Data);
	r.Raw(@head, SizeOf(head));
	if not CompareMem(@head, @SIGN, SizeOf(head)) then raise EzBroken.Create('It is not a message of a node');
	values:=0;
	// Лишнее в конце C++-узел пропускает молча, и мы тоже
	Result:=ReadSection(r, 0, values);
end;
//----------------------------------------------------------------------------------------------------------------------
destructor TzParcel.Destroy;
var
	item: TzParcel;
begin
	for item in FItems do item.Free;
	inherited;
end;
//----------------------------------------------------------------------------------------------------------------------
// Два поля с одним именем — верно первое
function TzParcel.Find(const _Name: AnsiString; _Kind: TzParcelKind): TzParcel;
var
	i: Integer;
begin
	for i:=0 to High(FNames) do
		if FNames[i]=_Name
		then
			begin
				if FItems[i].FKind<>_Kind then raise EzBroken.CreateFmt('The field %s of a message is of a wrong kind', [string(_Name)]);
				Exit(FItems[i]);
			end;
	Result:=nil;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzParcel.Num(const _Name: AnsiString): UInt64;
var
	item: TzParcel;
begin
	item:=Find(_Name, pkNumber);
	if item=nil then Result:=0 else Result:=item.FNumber;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzParcel.Bytes(const _Name: AnsiString): TBytes;
var
	item: TzParcel;
begin
	item:=Find(_Name, pkBytes);
	if item=nil then Result:=nil else Result:=item.FBytes;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzParcel.Raw(const _Name: AnsiString; _Target: Pointer; _Size: NativeInt);
var
	item: TzParcel;
begin
	FillChar(_Target^, _Size, 0);
	item:=Find(_Name, pkBytes);
	if item=nil then Exit;
	if Length(item.FBytes)<>_Size then raise EzBroken.CreateFmt('The field %s of a message has a wrong size', [string(_Name)]);
	Move(Pointer(item.FBytes)^, _Target^, _Size);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzParcel.Hash(const _Name: AnsiString): TzHash;
begin
	Raw(_Name, @Result, SizeOf(Result));
end;
//----------------------------------------------------------------------------------------------------------------------
function TzParcel.Hashes(const _Name: AnsiString): TArray<TzHash>;
var
	data: TBytes;
begin
	data:=Bytes(_Name);
	if Length(data) mod SizeOf(TzHash)<>0 then raise EzBroken.CreateFmt('The field %s of a message has a wrong size', [string(_Name)]);
	SetLength(Result, Length(data) div SizeOf(TzHash));
	Move(Pointer(data)^, Pointer(Result)^, Length(data));
end;
//----------------------------------------------------------------------------------------------------------------------
function TzParcel.Section(const _Name: AnsiString): TzParcel;
begin
	Result:=Find(_Name, pkSection);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzParcel.Sections(const _Name: AnsiString): TArray<TzParcel>;
var
	list_, item: TzParcel;
begin
	list_:=Find(_Name, pkList);
	if list_=nil then Exit(nil);
	for item in list_.FItems do
		if item.FKind<>pkSection then raise EzBroken.CreateFmt('The list %s of a message is of a wrong kind', [string(_Name)]);
	Result:=list_.FItems;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzParcel.List(const _Name: AnsiString): TArray<TBytes>;
var
	list_: TzParcel;
	i: Integer;
begin
	list_:=Find(_Name, pkList);
	if list_=nil then Exit(nil);
	SetLength(Result, Length(list_.FItems));
	for i:=0 to High(Result) do
		begin
			if list_.FItems[i].FKind<>pkBytes then raise EzBroken.CreateFmt('The list %s of a message is of a wrong kind', [string(_Name)]);
			Result[i]:=list_.FItems[i].FBytes;
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzParcel.Nums(const _Name: AnsiString): TArray<UInt64>;
var
	list_: TzParcel;
	i: Integer;
begin
	list_:=Find(_Name, pkList);
	if list_=nil then Exit(nil);
	SetLength(Result, Length(list_.FItems));
	for i:=0 to High(Result) do
		begin
			if list_.FItems[i].FKind<>pkNumber then raise EzBroken.CreateFmt('The list %s of a message is of a wrong kind', [string(_Name)]);
			Result[i]:=list_.FItems[i].FNumber;
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
