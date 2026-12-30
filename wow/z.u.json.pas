//----------------------------------------------------------------------------------------------------------------------
// z.u.json — JSON деревом: строгий разбор, запись байт в байт как у Python, правки JSON Patch, стирание секретов
//----------------------------------------------------------------------------------------------------------------------
// Чем не годится System.JSON: нельзя прочесть одно значение из середины текста (файл кошелька Electrum — это объект, а за ним через
// запятую правки к нему), нельзя стереть секрет, а запись отличается от той, что ждут рядом.
//
//   - Разбор строгий, как у json.loads: управляющий знак внутри строки, ведущий ноль, лишняя запятая — ошибка. Одно имя дважды —
//     остаётся последнее. NaN и Infinity читаются: Python их пишет.
//   - Число хранится так, как написано: ни длинное целое, ни дробь ничего не теряют.
//   - Запись — только ASCII, остальное — \uXXXX строчными, как у json.dumps; непарный суррогат переживает запись и чтение.
//   - В тексте ошибок нет содержимого — только место: в файле могут лежать ключи. Кончился текст — EzJsonEnd: так отличают файл,
//     обрезанный на полуслове, от испорченного.
//   - Secret: строки дерева стираются, когда их заменяют или освобождают. Наружу такое дерево отдаёт и внутрь берёт копии строк:
//     иначе вместе со своей стёрлась бы и чужая.
//   - Порядок имён — порядок появления. Сортировка при записи — по кодам UTF-16, а Python сортирует по кодам знаков: разница видна
//     лишь у имён со знаками вне основной плоскости.
// Правки — RFC 6902: add, replace, remove; других Electrum не пишет, и здесь они — ошибка.
// Потоков класс не знает: запирает тот, кто делит дерево между ними.
// Сверка — пробник Astra tests\ltwallet (test_jsondb.py, test_wallet.py).
//----------------------------------------------------------------------------------------------------------------------
unit z.u.json;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils,
	System.Generics.Collections;
//----------------------------------------------------------------------------------------------------------------------
type
	EzJson = class(Exception);
	// текст кончился раньше значения
	EzJsonEnd = class(EzJson);

	TzJsonKind = (jkNull, jkFalse, jkTrue, jkNumber, jkText, jkList, jkDict);
//----------------------------------------------------------------------------------------------------------------------
	TzJson = class
	private
		FKind: TzJsonKind;
		FText: string;                         // строка или запись числа
		FNames: TArray<string>;
		FItems: TArray<TzJson>;                // у словаря на месте удалённого — nil: сдвигать хвост при каждом удалении дорого
		FUsed: Integer;
		FCount: Integer;
		FIndex: TDictionary<string, Integer>;  // имя → место; заводится, когда имён становится много
		FSecret: Boolean;
		procedure SetSecret(_Secret: Boolean);
		procedure Need(_Kind: TzJsonKind);
		procedure Push(const _Name: string; _Value: TzJson);
		procedure Pack;
		function IndexOf(const _Name: string): Integer;
		function GetItem(_Index: Integer): TzJson;
	public
		constructor Create(_Kind: TzJsonKind = jkNull);
		constructor CreateText(const _Value: string);
		constructor CreateNumber(_Value: Int64);
		constructor CreateBool(_Value: Boolean);
		destructor Destroy; override;
		// весь текст — одно значение
		class function Parse(const _Text: string; _Secret: Boolean = False): TzJson; static;
		// значение, начатое с места _At (с 1); после — _At за его концом
		class function Take(const _Text: string; var _At: Integer; _Secret: Boolean = False): TzJson; static;
		// _Pretty — с отступом в 4 пробела, _Sorted — имена по порядку
		function Write(_Pretty: Boolean = False; _Sorted: Boolean = False): TBytes;
		function Clone: TzJson;
		// то же содержимое; порядок имён не важен
		function Same(_Other: TzJson): Boolean;
		//--- ЗНАЧЕНИЕ — не того вида: _Default
		function AsText(const _Default: string = ''): string;
		// число — как оно записано: дробь и длинное целое ничего не теряют
		function AsNumber(const _Default: string = ''): string;
		function AsInt(_Default: Int64 = 0): Int64;
		function AsBool(_Default: Boolean = False): Boolean;
		// как bool() в Python: False — это null, ложь, ноль, пустая строка, пустой список или словарь. Строки при этом не отдаёт
		function Truth: Boolean;
		//--- СЛОВАРЬ
		// nil — такого имени нет
		function Find(const _Name: string): TzJson;
		function Has(const _Name: string): Boolean;
		// есть ли под этим именем непустая строка; самой строки не отдаёт — и копии секрета не заводит
		function HasText(const _Name: string): Boolean;
		function Names: TArray<string>;
		// значение переходит к словарю; прежнее освобождается
		procedure Put(const _Name: string; _Value: TzJson);
		procedure PutText(const _Name, _Value: string);
		procedure PutInt(const _Name: string; _Value: Int64);
		procedure PutBool(const _Name: string; _Value: Boolean);
		procedure PutNull(const _Name: string);
		function Remove(const _Name: string): Boolean;
		// вынуть значение из словаря: освобождать его теперь вызвавшему; нет такого — nil
		function Extract(const _Name: string): TzJson;
		// словарь или список под этим именем; нет или другого вида — заводится пустой
		function Dict(const _Name: string): TzJson;
		function List(const _Name: string): TzJson;
		function GetText(const _Name: string; const _Default: string = ''): string;
		function GetInt(const _Name: string; _Default: Int64 = 0): Int64;
		function GetBool(const _Name: string; _Default: Boolean = False): Boolean;
		//--- СПИСОК
		procedure Add(_Value: TzJson);
		procedure Insert(_Index: Integer; _Value: TzJson);
		procedure Delete(_Index: Integer);
		property Items[_Index: Integer]: TzJson read GetItem; default;
		//---
		procedure Clear;
		property Kind: TzJsonKind read FKind;
		// сколько элементов в списке или имён в словаре
		property Count: Integer read FCount;
		property Secret: Boolean read FSecret write SetSecret;
	end;
//----------------------------------------------------------------------------------------------------------------------
// правка JSON Patch: {"op": …, "path": …, "value": …}. Не подошла — EzJson, и дерево прежнее
procedure zJsonPatch(var _Root: TzJson; _Patch: TzJson);
// имя для пути правки (RFC 6901)
function zJsonEscapePath(const _Name: string): string;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
uses
	System.Generics.Defaults;
//----------------------------------------------------------------------------------------------------------------------
resourcestring
	rsJsBad = 'Invalid JSON at character %d';
	rsJsEnd = 'Unexpected end of JSON at character %d';
	rsJsDeep = 'JSON is nested too deeply at character %d';
	rsJsTail = 'Extra data after JSON at character %d';
	rsJsKind = 'JSON value has another type';
	rsJsIndex = 'JSON list index %d is out of range';
	rsJsPatch = 'Invalid JSON patch';
	rsJsPatchOp = 'Unknown JSON patch operation';
	rsJsPatchPath = 'JSON patch does not match the data';
//----------------------------------------------------------------------------------------------------------------------
const
	// глубже честный файл не бывает, а подсунутый не должен съесть стек
	DEPTH_MAX = 500;
	// с этого числа имён поиск перебором уже дороже словаря
	INDEX_FROM = 9;
	SPACES = [' ', #9, #10, #13];
//----------------------------------------------------------------------------------------------------------------------
type
	TReader = record
		Text: string;
		At: Integer;
		Secret: Boolean;
		procedure Fail;
		procedure SkipSpaces;
		function Peek: Char;
		function Value(_Depth: Integer): TzJson;
		procedure Word(const _Word: string);
		function Number: string;
		function Quoted: string;
	end;

	// пишет дважды: сперва считает длину. Растущий буфер оставлял бы в куче куски с секретами
	TWriter = record
		Data: TBytes;
		Size: Integer;
		Pretty, Sorted: Boolean;
		procedure Ascii(const _Text: string);
		procedure Quote(const _Text: string);
		procedure Line(_Depth: Integer);
		procedure Value(_Json: TzJson; _Depth: Integer);
	end;
//----------------------------------------------------------------------------------------------------------------------
procedure Wipe(var _Text: string);
begin
	if StringRefCount(_Text)>0 then FillChar(Pointer(_Text)^, Length(_Text)*SizeOf(Char), 0);
	_Text:='';
end;
//----------------------------------------------------------------------------------------------------------------------
// ДЕРЕВО
//----------------------------------------------------------------------------------------------------------------------
constructor TzJson.Create(_Kind: TzJsonKind);
begin
	inherited Create;
	FKind:=_Kind;
	if _Kind=jkNumber then FText:='0';
end;
//----------------------------------------------------------------------------------------------------------------------
constructor TzJson.CreateText(const _Value: string);
begin
	inherited Create;
	FKind:=jkText;
	FText:=_Value;
end;
//----------------------------------------------------------------------------------------------------------------------
constructor TzJson.CreateNumber(_Value: Int64);
begin
	inherited Create;
	FKind:=jkNumber;
	FText:=IntToStr(_Value);
end;
//----------------------------------------------------------------------------------------------------------------------
constructor TzJson.CreateBool(_Value: Boolean);
begin
	inherited Create;
	if _Value
	then FKind:=jkTrue
	else FKind:=jkFalse;
end;
//----------------------------------------------------------------------------------------------------------------------
destructor TzJson.Destroy;
begin
	Clear;
	if FSecret then Wipe(FText);
	inherited;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzJson.Clear;
var
	i: Integer;
begin
	for i:=0 to FUsed-1 do FItems[i].Free;
	FNames:=nil;
	FItems:=nil;
	FUsed:=0;
	FCount:=0;
	FreeAndNil(FIndex);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzJson.SetSecret(_Secret: Boolean);
var
	i: Integer;
begin
	FSecret:=_Secret;
	// строка может быть общей с чужой переменной, а стираться будет наша
	if _Secret then UniqueString(FText);
	for i:=0 to FUsed-1 do
		if FItems[i]<>nil then FItems[i].Secret:=_Secret;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzJson.Need(_Kind: TzJsonKind);
begin
	if FKind<>_Kind then raise EzJson.CreateRes(@rsJsKind);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzJson.IndexOf(const _Name: string): Integer;
var
	i: Integer;
begin
	if FCount<INDEX_FROM then
		begin
			for i:=0 to FUsed-1 do
				if (FItems[i]<>nil) and (FNames[i]=_Name) then Exit(i);
			Exit(-1);
		end;
	if FIndex=nil then
		begin
			FIndex:=TDictionary<string, Integer>.Create(FUsed*2);
			for i:=0 to FUsed-1 do
				if FItems[i]<>nil then FIndex.Add(FNames[i], i);
		end;
	if not FIndex.TryGetValue(_Name, Result) then Result:=-1;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzJson.Push(const _Name: string; _Value: TzJson);
begin
	if FUsed=Length(FItems) then
		begin
			SetLength(FItems, FUsed*2+4);
			if FKind=jkDict then SetLength(FNames, Length(FItems));
		end;
	FItems[FUsed]:=_Value;
	if FKind=jkDict then
		begin
			FNames[FUsed]:=_Name;
			if FIndex<>nil then FIndex.Add(_Name, FUsed);
		end;
	Inc(FUsed);
	Inc(FCount);
	if FSecret then _Value.Secret:=True;
end;
//----------------------------------------------------------------------------------------------------------------------
// убирает из словаря пустые места
procedure TzJson.Pack;
var
	i, n: Integer;
begin
	n:=0;
	for i:=0 to FUsed-1 do
		if FItems[i]<>nil then
			begin
				FItems[n]:=FItems[i];
				FNames[n]:=FNames[i];
				Inc(n);
			end;
	for i:=n to FUsed-1 do
		begin
			FItems[i]:=nil;
			FNames[i]:='';
		end;
	FUsed:=n;
	FreeAndNil(FIndex);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzJson.Truth: Boolean;
var
	c: Char;
begin
	Result:=False;
	case FKind of
		jkTrue: Result:=True;
		jkText: Result:=FText<>'';
		jkList, jkDict: Result:=FCount>0;
		jkNumber:
			for c in FText do
				begin
					if CharInSet(c, ['e', 'E']) then Break;
					if CharInSet(c, ['1'..'9', 'a'..'z', 'A'..'Z']) then Exit(True);
				end;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzJson.Find(const _Name: string): TzJson;
var
	i: Integer;
begin
	Result:=nil;
	if FKind<>jkDict then Exit;
	i:=IndexOf(_Name);
	if i>=0 then Result:=FItems[i];
end;
//----------------------------------------------------------------------------------------------------------------------
function TzJson.Has(const _Name: string): Boolean;
begin
	Result:=Find(_Name)<>nil;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzJson.HasText(const _Name: string): Boolean;
var
	j: TzJson;
begin
	j:=Find(_Name);
	Result:=(j<>nil) and (j.FKind=jkText) and (j.FText<>'');
end;
//----------------------------------------------------------------------------------------------------------------------
function TzJson.Names: TArray<string>;
var
	i, n: Integer;
begin
	Need(jkDict);
	SetLength(Result, FCount);
	n:=0;
	for i:=0 to FUsed-1 do
		if FItems[i]<>nil then
			begin
				Result[n]:=FNames[i];
				Inc(n);
			end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzJson.Put(const _Name: string; _Value: TzJson);
var
	i: Integer;
begin
	Need(jkDict);
	i:=IndexOf(_Name);
	if i<0 then
		begin
			Push(_Name, _Value);
			Exit;
		end;
	if FItems[i]=_Value then Exit;
	FItems[i].Free;
	FItems[i]:=_Value;
	if FSecret then _Value.Secret:=True;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzJson.PutText(const _Name, _Value: string);
begin
	Put(_Name, TzJson.CreateText(_Value));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzJson.PutInt(const _Name: string; _Value: Int64);
begin
	Put(_Name, TzJson.CreateNumber(_Value));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzJson.PutBool(const _Name: string; _Value: Boolean);
begin
	Put(_Name, TzJson.CreateBool(_Value));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzJson.PutNull(const _Name: string);
begin
	Put(_Name, TzJson.Create(jkNull));
end;
//----------------------------------------------------------------------------------------------------------------------
function TzJson.Extract(const _Name: string): TzJson;
var
	i: Integer;
begin
	Need(jkDict);
	i:=IndexOf(_Name);
	if i<0 then Exit(nil);
	if FIndex<>nil then FIndex.Remove(_Name);
	Result:=FItems[i];
	FItems[i]:=nil;
	FNames[i]:='';
	Dec(FCount);
	if FUsed>2*FCount+8 then Pack;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzJson.Remove(const _Name: string): Boolean;
var
	item: TzJson;
begin
	item:=Extract(_Name);
	Result:=item<>nil;
	item.Free;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzJson.Dict(const _Name: string): TzJson;
begin
	Result:=Find(_Name);
	if (Result<>nil) and (Result.Kind=jkDict) then Exit;
	Result:=TzJson.Create(jkDict);
	Put(_Name, Result);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzJson.List(const _Name: string): TzJson;
begin
	Result:=Find(_Name);
	if (Result<>nil) and (Result.Kind=jkList) then Exit;
	Result:=TzJson.Create(jkList);
	Put(_Name, Result);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzJson.GetText(const _Name, _Default: string): string;
var
	j: TzJson;
begin
	j:=Find(_Name);
	if j=nil
	then Result:=_Default
	else Result:=j.AsText(_Default);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzJson.GetInt(const _Name: string; _Default: Int64): Int64;
var
	j: TzJson;
begin
	j:=Find(_Name);
	if j=nil
	then Result:=_Default
	else Result:=j.AsInt(_Default);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzJson.GetBool(const _Name: string; _Default: Boolean): Boolean;
var
	j: TzJson;
begin
	j:=Find(_Name);
	if j=nil
	then Result:=_Default
	else Result:=j.AsBool(_Default);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzJson.AsText(const _Default: string): string;
begin
	if FKind<>jkText then Exit(_Default);
	Result:=FText;
	if FSecret then UniqueString(Result);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzJson.AsNumber(const _Default: string): string;
begin
	if FKind<>jkNumber then Exit(_Default);
	Result:=FText;
	// своя копия: строку дерева сотрут вместе с ним
	if FSecret then UniqueString(Result);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzJson.AsInt(_Default: Int64): Int64;
begin
	if (FKind<>jkNumber) or not TryStrToInt64(FText, Result) then Result:=_Default;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzJson.AsBool(_Default: Boolean): Boolean;
begin
	case FKind of
		jkTrue: Result:=True;
		jkFalse: Result:=False;
	else
		Result:=_Default;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzJson.GetItem(_Index: Integer): TzJson;
begin
	Need(jkList);
	if (_Index<0) or (_Index>=FCount) then raise EzJson.CreateResFmt(@rsJsIndex, [_Index]);
	Result:=FItems[_Index];
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzJson.Add(_Value: TzJson);
begin
	Need(jkList);
	Push('', _Value);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzJson.Insert(_Index: Integer; _Value: TzJson);
var
	i: Integer;
begin
	Need(jkList);
	if (_Index<0) or (_Index>FCount) then raise EzJson.CreateResFmt(@rsJsIndex, [_Index]);
	Push('', _Value);
	for i:=FUsed-1 downto _Index+1 do FItems[i]:=FItems[i-1];
	FItems[_Index]:=_Value;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzJson.Delete(_Index: Integer);
var
	i: Integer;
begin
	GetItem(_Index).Free;
	for i:=_Index to FUsed-2 do FItems[i]:=FItems[i+1];
	Dec(FUsed);
	Dec(FCount);
	FItems[FUsed]:=nil;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzJson.Clone: TzJson;
var
	i: Integer;
begin
	Result:=TzJson.Create(FKind);
	try
		Result.FText:=FText;
		for i:=0 to FUsed-1 do
			if FItems[i]<>nil then
				if FKind=jkDict
				then Result.Push(FNames[i], FItems[i].Clone)
				else Result.Push('', FItems[i].Clone);
		if FSecret then Result.Secret:=True;
	except
		Result.Free;
		raise;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzJson.Same(_Other: TzJson): Boolean;
var
	i: Integer;
	his: TzJson;
begin
	Result:=(FKind=_Other.FKind) and (FText=_Other.FText) and (FCount=_Other.FCount);
	if not Result then Exit;
	for i:=0 to FUsed-1 do
		begin
			if FItems[i]=nil then Continue;
			if FKind=jkDict
			then his:=_Other.Find(FNames[i])
			else his:=_Other.FItems[i];
			if (his=nil) or not FItems[i].Same(his) then Exit(False);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
// РАЗБОР
//----------------------------------------------------------------------------------------------------------------------
procedure TReader.Fail;
begin
	if At>Length(Text)
	then raise EzJsonEnd.CreateResFmt(@rsJsEnd, [At])
	else raise EzJson.CreateResFmt(@rsJsBad, [At]);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TReader.SkipSpaces;
begin
	while (At<=Length(Text)) and CharInSet(Text[At], SPACES) do Inc(At);
end;
//----------------------------------------------------------------------------------------------------------------------
// следующий значащий знак; #0 — текст кончился (сам #0 вне строки в JSON не бывает)
function TReader.Peek: Char;
begin
	SkipSpaces;
	if At>Length(Text)
	then Result:=#0
	else Result:=Text[At];
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TReader.Word(const _Word: string);
var
	i: Integer;
begin
	for i:=1 to Length(_Word) do
		begin
			if (At>Length(Text)) or (Text[At]<>_Word[i]) then Fail;
			Inc(At);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TReader.Number: string;
var
	from: Integer;

	function Digits: Integer;
	begin
		Result:=0;
		while (At<=Length(Text)) and CharInSet(Text[At], ['0'..'9']) do
			begin
				Inc(At);
				Inc(Result);
			end;
	end;

begin
	from:=At;
	if Text[At]='-' then Inc(At);
	if (At<=Length(Text)) and (Text[At]='I') then
		begin
			Word('Infinity');
			Exit(Copy(Text, from, At-from));
		end;
	if (At<=Length(Text)) and (Text[At]='0') then Inc(At)
	else
		if Digits=0 then Fail;
	if (At<=Length(Text)) and (Text[At]='.') then
		begin
			Inc(At);
			if Digits=0 then Fail;
		end;
	if (At<=Length(Text)) and CharInSet(Text[At], ['e', 'E']) then
		begin
			Inc(At);
			if (At<=Length(Text)) and CharInSet(Text[At], ['+', '-']) then Inc(At);
			if Digits=0 then Fail;
		end;
	Result:=Copy(Text, from, At-from);
end;
//----------------------------------------------------------------------------------------------------------------------
// строка в кавычках. Сперва считается длина, потом строка заводится одна и сразу нужная: промежуточных копий секрета нет
function TReader.Quoted: string;

	function Four(_From: Integer): Integer;
	var
		i, d: Integer;
	begin
		Result:=0;
		for i:=_From to _From+3 do
			begin
				if i>Length(Text) then
					begin
						At:=i;
						Fail;
					end;
				case Text[i] of
					'0'..'9': d:=Ord(Text[i])-Ord('0');
					'a'..'f': d:=Ord(Text[i])-Ord('a')+10;
					'A'..'F': d:=Ord(Text[i])-Ord('A')+10;
				else
					d:=0;
					At:=i;
					Fail;
				end;
				Result:=Result*16+d;
			end;
	end;

var
	from, n: Integer;
	c: Char;
	plain: Boolean;
begin
	Inc(At);
	from:=At;
	n:=0;
	plain:=True;
	while True do
		begin
			if At>Length(Text) then Fail;
			c:=Text[At];
			if c='"' then Break;
			if c<' ' then Fail;
			if c='\' then
				begin
					plain:=False;
					Inc(At);
					if At>Length(Text) then Fail;
					case Text[At] of
						'"', '\', '/', 'b', 'f', 'n', 'r', 't':;
						'u':
							begin
								Four(At+1);
								Inc(At, 4);
							end;
					else
						Fail;
					end;
				end;
			Inc(At);
			Inc(n);
		end;
	if plain then
		begin
			Inc(At);
			Exit(Copy(Text, from, n));
		end;
	SetLength(Result, n);
	At:=from;
	n:=0;
	while Text[At]<>'"' do
		begin
			Inc(n);
			c:=Text[At];
			if c='\' then
				begin
					Inc(At);
					c:=Text[At];
					case c of
						'b': c:=#8;
						'f': c:=#12;
						'n': c:=#10;
						'r': c:=#13;
						't': c:=#9;
						'u':
							begin
								c:=Char(Four(At+1));
								Inc(At, 4);
							end;
					end;
				end;
			Result[n]:=c;
			Inc(At);
		end;
	Inc(At);
end;
//----------------------------------------------------------------------------------------------------------------------
function TReader.Value(_Depth: Integer): TzJson;
var
	name: string;
	from: Integer;
	item: TzJson;
begin
	if _Depth>DEPTH_MAX then raise EzJson.CreateResFmt(@rsJsDeep, [At]);
	Result:=nil;
	try
		case Peek of
			'{':
				begin
					Result:=TzJson.Create(jkDict);
					Inc(At);
					if Peek='}' then Inc(At)
					else
						while True do
							begin
								if Peek<>'"' then Fail;
								name:=Quoted;
								if Peek<>':' then Fail;
								Inc(At);
								item:=Value(_Depth+1);
								Result.Put(name, item);
								if Peek='}' then
									begin
										Inc(At);
										Break;
									end;
								if Peek<>',' then Fail;
								Inc(At);
							end;
				end;
			'[':
				begin
					Result:=TzJson.Create(jkList);
					Inc(At);
					if Peek=']' then Inc(At)
					else
						while True do
							begin
								item:=Value(_Depth+1);
								Result.Push('', item);
								if Peek=']' then
									begin
										Inc(At);
										Break;
									end;
								if Peek<>',' then Fail;
								Inc(At);
							end;
				end;
			'"':
				begin
					Result:=TzJson.Create(jkText);
					Result.FText:=Quoted;
				end;
			'-', '0'..'9':
				begin
					Result:=TzJson.Create(jkNumber);
					Result.FText:=Number;
				end;
			't':
				begin
					Word('true');
					Result:=TzJson.Create(jkTrue);
				end;
			'f':
				begin
					Word('false');
					Result:=TzJson.Create(jkFalse);
				end;
			'n':
				begin
					Word('null');
					Result:=TzJson.Create(jkNull);
				end;
			'N', 'I':
				begin
					from:=At;
					if Text[At]='N'
					then Word('NaN')
					else Word('Infinity');
					Result:=TzJson.Create(jkNumber);
					Result.FText:=Copy(Text, from, At-from);
				end;
		else
			Fail;
		end;
		if Secret then Result.FSecret:=True;
	except
		// недочитанное тоже могло быть секретом
		if (Result<>nil) and Secret then Result.Secret:=True;
		Result.Free;
		raise;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
class function TzJson.Take(const _Text: string; var _At: Integer; _Secret: Boolean): TzJson;
var
	r: TReader;
begin
	r.Text:=_Text;
	r.At:=_At;
	r.Secret:=_Secret;
	Result:=r.Value(0);
	_At:=r.At;
end;
//----------------------------------------------------------------------------------------------------------------------
class function TzJson.Parse(const _Text: string; _Secret: Boolean): TzJson;
var
	at: Integer;
begin
	at:=1;
	Result:=TzJson.Take(_Text, at, _Secret);
	while (at<=Length(_Text)) and CharInSet(_Text[at], SPACES) do Inc(at);
	if at<=Length(_Text) then
		begin
			Result.Free;
			raise EzJson.CreateResFmt(@rsJsTail, [at]);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
// ЗАПИСЬ
//----------------------------------------------------------------------------------------------------------------------
procedure TWriter.Ascii(const _Text: string);
var
	i: Integer;
begin
	if Data<>nil then
		for i:=1 to Length(_Text) do Data[Size+i-1]:=Byte(Ord(_Text[i]));
	Inc(Size, Length(_Text));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TWriter.Quote(const _Text: string);
const
	HEX: array[0..15] of Char = ('0', '1', '2', '3', '4', '5', '6', '7', '8', '9', 'a', 'b', 'c', 'd', 'e', 'f');

	procedure Put(_Char: Char);
	begin
		if Data<>nil then Data[Size]:=Byte(Ord(_Char));
		Inc(Size);
	end;

var
	c: Char;
	i: Integer;
begin
	Put('"');
	for c in _Text do
		case c of
			'"', '\':
				begin
					Put('\');
					Put(c);
				end;
			#8: Ascii('\b');
			#9: Ascii('\t');
			#10: Ascii('\n');
			#12: Ascii('\f');
			#13: Ascii('\r');
		else
			if (c>=' ') and (c<=#$7E) then Put(c)
			else
				begin
					Ascii('\u');
					for i:=3 downto 0 do Put(HEX[(Ord(c) shr (4*i)) and 15]);
				end;
		end;
	Put('"');
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TWriter.Line(_Depth: Integer);
begin
	Ascii(#10);
	Ascii(StringOfChar(' ', 4*_Depth));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TWriter.Value(_Json: TzJson; _Depth: Integer);
const
	OPENING: array[Boolean] of string = ('[', '{');
	CLOSING: array[Boolean] of string = (']', '}');
var
	names: TArray<string>;
	isDict: Boolean;
	i: Integer;
begin
	case _Json.Kind of
		jkNull: Ascii('null');
		jkFalse: Ascii('false');
		jkTrue: Ascii('true');
		jkNumber: Ascii(_Json.FText);
		jkText: Quote(_Json.FText);
	else
		isDict:=_Json.Kind=jkDict;
		Ascii(OPENING[isDict]);
		names:=nil;
		if isDict then
			begin
				names:=_Json.Names;
				if Sorted then TArray.Sort<string>(names, TComparer<string>.Construct(
					function(const _A, _B: string): Integer
					begin
						Result:=CompareStr(_A, _B);
					end));
			end;
		for i:=0 to _Json.Count-1 do
			begin
				if i>0 then
					if Pretty
					then Ascii(',')
					else Ascii(', ');
				if Pretty then Line(_Depth+1);
				if isDict then
					begin
						Quote(names[i]);
						Ascii(': ');
						Value(_Json.Find(names[i]), _Depth+1);
					end
				else Value(_Json[i], _Depth+1);
			end;
		if Pretty and (_Json.Count>0) then Line(_Depth);
		Ascii(CLOSING[isDict]);
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzJson.Write(_Pretty, _Sorted: Boolean): TBytes;
var
	w: TWriter;
begin
	w.Data:=nil;
	w.Size:=0;
	w.Pretty:=_Pretty;
	w.Sorted:=_Sorted;
	w.Value(Self, 0);
	SetLength(w.Data, w.Size);
	w.Size:=0;
	w.Value(Self, 0);
	Result:=w.Data;
end;
//----------------------------------------------------------------------------------------------------------------------
// ПРАВКИ
//----------------------------------------------------------------------------------------------------------------------
function zJsonEscapePath(const _Name: string): string;
begin
	Result:=_Name.Replace('~', '~0').Replace('/', '~1');
end;
//----------------------------------------------------------------------------------------------------------------------
function UnescapePath(const _Name: string): string;
var
	i: Integer;
begin
	for i:=1 to Length(_Name) do
		if (_Name[i]='~') and ((i=Length(_Name)) or not CharInSet(_Name[i+1], ['0', '1'])) then raise EzJson.CreateRes(@rsJsPatch);
	// порядок важен: «~01» — это «~1», а не «/»
	Result:=_Name.Replace('~1', '/').Replace('~0', '~');
end;
//----------------------------------------------------------------------------------------------------------------------
// номер в списке; _Count — сколько номеров допустимо. Ведущий ноль и чужие знаки — ошибка
function PathIndex(const _Name: string; _Count: Integer): Integer;
var
	c: Char;
begin
	if (_Name='') or (Length(_Name)>9) or ((_Name[1]='0') and (_Name<>'0')) then raise EzJson.CreateRes(@rsJsPatchPath);
	for c in _Name do
		if not CharInSet(c, ['0'..'9']) then raise EzJson.CreateRes(@rsJsPatchPath);
	Result:=StrToInt(_Name);
	if Result>=_Count then raise EzJson.CreateRes(@rsJsPatchPath);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure zJsonPatch(var _Root: TzJson; _Patch: TzJson);
var
	op, path, name: string;
	parts: TArray<string>;
	node, value: TzJson;
	i: Integer;
begin
	op:=_Patch.GetText('op');
	if (op<>'add') and (op<>'replace') and (op<>'remove') then raise EzJson.CreateRes(@rsJsPatchOp);
	value:=_Patch.Find('value');
	if (op<>'remove') and (value=nil) then raise EzJson.CreateRes(@rsJsPatch);
	if (_Patch.Find('path')=nil) or (_Patch.Find('path').Kind<>jkText) then raise EzJson.CreateRes(@rsJsPatch);
	path:=_Patch.GetText('path');
	if path='' then
		begin
			// пустой путь — всё дерево
			if op='remove' then raise EzJson.CreateRes(@rsJsPatchPath);
			value:=value.Clone;
			if _Root.Secret then value.Secret:=True;
			_Root.Free;
			_Root:=value;
			Exit;
		end;
	if path[1]<>'/' then raise EzJson.CreateRes(@rsJsPatch);
	parts:=path.Split(['/']);
	node:=_Root;
	for i:=1 to High(parts)-1 do
		begin
			name:=UnescapePath(parts[i]);
			case node.Kind of
				jkDict: node:=node.Find(name);
				jkList: node:=node[PathIndex(name, node.Count)];
			else
				node:=nil;
			end;
			if node=nil then raise EzJson.CreateRes(@rsJsPatchPath);
		end;
	name:=UnescapePath(parts[High(parts)]);
	case node.Kind of
		jkDict:
			begin
				if (op<>'add') and not node.Has(name) then raise EzJson.CreateRes(@rsJsPatchPath);
				if op='remove'
				then node.Remove(name)
				else node.Put(name, value.Clone);
			end;
		jkList:
			if op='add' then
				begin
					// «-» — за последним
					i:=node.Count;
					if name<>'-' then i:=PathIndex(name, node.Count+1);
					node.Insert(i, value.Clone);
				end
			else
				begin
					i:=PathIndex(name, node.Count);
					if op='replace' then node.Insert(i+1, value.Clone);
					node.Delete(i);
				end;
	else
		raise EzJson.CreateRes(@rsJsPatchPath);
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
