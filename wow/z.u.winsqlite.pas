//----------------------------------------------------------------------------------------------------------------------
// z.u.winsqlite — SQLite напрямую: быстро и без FireDAC
//----------------------------------------------------------------------------------------------------------------------
// Зачем рядом с z.u.sqlite: там удобство FireDAC, датасеты и кириллица в параметрах, и на окно этого хватает. Здесь — десятки миллионов строк подряд
// (узел Soldo, Z:\DEV\SoldoD): подготовленный запрос, числа и байты без преобразований, 1–2 микросекунды на вставку.
//
// Библиотека — winsqlite3.dll из самой Windows (10 и новее): ни своей DLL, ни статической сборки. Версию решает Windows, она и обновляет.
//
// Числа UInt64 лежат как Int64 с теми же битами: больше 2^63 в базе выглядят отрицательными, обратно читаются верно; сравнивать такие в SQL нельзя.
// Байты, отданные BindBlob, должны жить до конца Step или Run: SQLite их не копирует. Ошибка — всегда исключение EzSqlite с текстом SQLite.
// Один объект — один поток.
//----------------------------------------------------------------------------------------------------------------------
unit z.u.winsqlite;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils,
	System.Generics.Collections;
//----------------------------------------------------------------------------------------------------------------------
type
	EzSqlite = class(Exception);
	TzSqlite = class;
//----------------------------------------------------------------------------------------------------------------------
	// Подготовленный запрос: разбирается один раз, выполняется сколько угодно. Хозяин — база
	TzSqlQuery = class
	private
		FBase: TzSqlite;
		FHandle: Pointer;
	public
		constructor Create(_Base: TzSqlite; const _Sql: string);
		destructor Destroy; override;
		// параметры — с единицы, как в SQLite
		function Bind(_Index: Integer; _Value: Int64): TzSqlQuery; overload;
		function Bind(_Index: Integer; const _Value: string): TzSqlQuery; overload;
		function BindBlob(_Index: Integer; _Data: Pointer; _Size: Integer): TzSqlQuery;
		// True — есть строка. После последней запрос сам готов к новому запуску
		function Step: Boolean;
		// для запросов без строк
		procedure Run;
		// бросить недочитанное. Без этого транзакция не закроется
		procedure Reset;
		// столбцы — с нуля, как в SQLite
		function Int(_Column: Integer): Int64;
		function Text(_Column: Integer): string;
		function Blob(_Column: Integer): TBytes;
		// ровно столько байтов — или исключение
		procedure BlobTo(_Column: Integer; _Target: Pointer; _Size: Integer);
		function IsNull(_Column: Integer): Boolean;
	end;
//----------------------------------------------------------------------------------------------------------------------
	TzSqlite = class
	private
		FHandle: Pointer;
		FQueries: TObjectList<TzSqlQuery>;
		procedure Check(_Code: Integer);
	public
		// нет файла — создаётся
		constructor Create(const _FileName: string);
		destructor Destroy; override;
		// одна или несколько команд через точку с запятой
		procedure Exec(const _Sql: string);
		// живёт до закрытия базы, освобождать не надо
		function Prepare(const _Sql: string): TzSqlQuery;
		// первое число первой строки; строк нет или там пусто — _Default
		function Scalar(const _Sql: string; _Default: Int64 = 0): Int64;
		// сколько строк изменила последняя команда
		function Changes: Integer;
		class function Version: string;
	end;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
const
	LIBRARY_NAME = 'winsqlite3.dll';
	RESULT_OK = 0;
	RESULT_ROW = 100;
	RESULT_DONE = 101;
	TYPE_NULL = 5;
	BUSY_MILLISECONDS = 10000;
	// копировать сразу: строка Delphi переводится в UTF-8 во временную, которая до Step не доживёт
	COPY_NOW = Pointer(-1);
//----------------------------------------------------------------------------------------------------------------------
function sqlite3_open(_Name: PAnsiChar; out _Base: Pointer): Integer; cdecl; external LIBRARY_NAME;
function sqlite3_close(_Base: Pointer): Integer; cdecl; external LIBRARY_NAME;
function sqlite3_errmsg(_Base: Pointer): PAnsiChar; cdecl; external LIBRARY_NAME;
function sqlite3_extended_errcode(_Base: Pointer): Integer; cdecl; external LIBRARY_NAME;
function sqlite3_libversion: PAnsiChar; cdecl; external LIBRARY_NAME;
function sqlite3_busy_timeout(_Base: Pointer; _Milliseconds: Integer): Integer; cdecl; external LIBRARY_NAME;
function sqlite3_exec(_Base: Pointer; _Sql: PAnsiChar; _Call, _Data, _Error: Pointer): Integer; cdecl; external LIBRARY_NAME;
function sqlite3_changes(_Base: Pointer): Integer; cdecl; external LIBRARY_NAME;
function sqlite3_prepare_v2(_Base: Pointer; _Sql: PAnsiChar; _Size: Integer; out _Query: Pointer; _Tail: Pointer): Integer; cdecl; external LIBRARY_NAME;
function sqlite3_finalize(_Query: Pointer): Integer; cdecl; external LIBRARY_NAME;
function sqlite3_step(_Query: Pointer): Integer; cdecl; external LIBRARY_NAME;
function sqlite3_reset(_Query: Pointer): Integer; cdecl; external LIBRARY_NAME;
function sqlite3_bind_int64(_Query: Pointer; _Index: Integer; _Value: Int64): Integer; cdecl; external LIBRARY_NAME;
function sqlite3_bind_blob(_Query: Pointer; _Index: Integer; _Data: Pointer; _Size: Integer; _Free: Pointer): Integer; cdecl; external LIBRARY_NAME;
function sqlite3_bind_text(_Query: Pointer; _Index: Integer; _Text: PAnsiChar; _Size: Integer; _Free: Pointer): Integer; cdecl; external LIBRARY_NAME;
function sqlite3_column_type(_Query: Pointer; _Column: Integer): Integer; cdecl; external LIBRARY_NAME;
function sqlite3_column_int64(_Query: Pointer; _Column: Integer): Int64; cdecl; external LIBRARY_NAME;
function sqlite3_column_blob(_Query: Pointer; _Column: Integer): Pointer; cdecl; external LIBRARY_NAME;
function sqlite3_column_text(_Query: Pointer; _Column: Integer): PAnsiChar; cdecl; external LIBRARY_NAME;
function sqlite3_column_bytes(_Query: Pointer; _Column: Integer): Integer; cdecl; external LIBRARY_NAME;
//----------------------------------------------------------------------------------------------------------------------
// TzSqlQuery
//----------------------------------------------------------------------------------------------------------------------
constructor TzSqlQuery.Create(_Base: TzSqlite; const _Sql: string);
begin
	inherited Create;
	FBase:=_Base;
	FBase.Check(sqlite3_prepare_v2(FBase.FHandle, PAnsiChar(UTF8String(_Sql)), -1, FHandle, nil));
end;
//----------------------------------------------------------------------------------------------------------------------
destructor TzSqlQuery.Destroy;
begin
	sqlite3_finalize(FHandle);
	inherited;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzSqlQuery.Bind(_Index: Integer; _Value: Int64): TzSqlQuery;
begin
	FBase.Check(sqlite3_bind_int64(FHandle, _Index, _Value));
	Result:=Self;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzSqlQuery.Bind(_Index: Integer; const _Value: string): TzSqlQuery;
var
	text: UTF8String;
begin
	text:=UTF8String(_Value);
	FBase.Check(sqlite3_bind_text(FHandle, _Index, PAnsiChar(text), Length(text), COPY_NOW));
	Result:=Self;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzSqlQuery.BindBlob(_Index: Integer; _Data: Pointer; _Size: Integer): TzSqlQuery;
begin
	// nil SQLite понял бы как NULL, а пустые байты — это не NULL
	if _Data=nil then _Data:=Self;
	FBase.Check(sqlite3_bind_blob(FHandle, _Index, _Data, _Size, nil));
	Result:=Self;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzSqlQuery.Step: Boolean;
var
	code: Integer;
begin
	code:=sqlite3_step(FHandle);
	Result:=code=RESULT_ROW;
	if Result then Exit;
	if code=RESULT_DONE then sqlite3_reset(FHandle)
	else
		try
			FBase.Check(code);
		finally
			sqlite3_reset(FHandle);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzSqlQuery.Run;
begin
	while Step do ;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzSqlQuery.Reset;
begin
	sqlite3_reset(FHandle);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzSqlQuery.Int(_Column: Integer): Int64;
begin
	Result:=sqlite3_column_int64(FHandle, _Column);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzSqlQuery.Text(_Column: Integer): string;
begin
	Result:=UTF8ToString(sqlite3_column_text(FHandle, _Column));
end;
//----------------------------------------------------------------------------------------------------------------------
function TzSqlQuery.Blob(_Column: Integer): TBytes;
var
	data: Pointer;
begin
	data:=sqlite3_column_blob(FHandle, _Column);
	SetLength(Result, sqlite3_column_bytes(FHandle, _Column));
	if Result<>nil then Move(data^, Result[0], Length(Result));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzSqlQuery.BlobTo(_Column: Integer; _Target: Pointer; _Size: Integer);
var
	data: Pointer;
begin
	data:=sqlite3_column_blob(FHandle, _Column);
	if sqlite3_column_bytes(FHandle, _Column)<>_Size
	then
		raise EzSqlite.CreateFmt('The base has %d bytes in the place of %d', [sqlite3_column_bytes(FHandle, _Column), _Size]);
	Move(data^, _Target^, _Size);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzSqlQuery.IsNull(_Column: Integer): Boolean;
begin
	Result:=sqlite3_column_type(FHandle, _Column)=TYPE_NULL;
end;
//----------------------------------------------------------------------------------------------------------------------
// TzSqlite
//----------------------------------------------------------------------------------------------------------------------
constructor TzSqlite.Create(const _FileName: string);
begin
	inherited Create;
	FQueries:=TObjectList<TzSqlQuery>.Create;
	Check(sqlite3_open(PAnsiChar(UTF8String(_FileName)), FHandle));
	Check(sqlite3_busy_timeout(FHandle, BUSY_MILLISECONDS));
end;
//----------------------------------------------------------------------------------------------------------------------
destructor TzSqlite.Destroy;
begin
	// незакрытые запросы не дали бы закрыть базу
	FQueries.Free;
	if FHandle<>nil then sqlite3_close(FHandle);
	inherited;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzSqlite.Check(_Code: Integer);
begin
	// второй код точнее: «disk I/O error» — это и мёртвый диск, и файл, который ещё держит снятая программа
	if _Code<>RESULT_OK then raise EzSqlite.CreateFmt('SQLite %d (%d): %s', [_Code, sqlite3_extended_errcode(FHandle), UTF8ToString(sqlite3_errmsg(FHandle))]);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzSqlite.Exec(const _Sql: string);
begin
	Check(sqlite3_exec(FHandle, PAnsiChar(UTF8String(_Sql)), nil, nil, nil));
end;
//----------------------------------------------------------------------------------------------------------------------
function TzSqlite.Prepare(const _Sql: string): TzSqlQuery;
begin
	Result:=TzSqlQuery.Create(Self, _Sql);
	FQueries.Add(Result);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzSqlite.Scalar(const _Sql: string; _Default: Int64): Int64;
var
	query: TzSqlQuery;
begin
	Result:=_Default;
	query:=TzSqlQuery.Create(Self, _Sql);
	try
		if query.Step and not query.IsNull(0) then Result:=query.Int(0);
	finally
		query.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzSqlite.Changes: Integer;
begin
	Result:=sqlite3_changes(FHandle);
end;
//----------------------------------------------------------------------------------------------------------------------
class function TzSqlite.Version: string;
begin
	Result:=UTF8ToString(sqlite3_libversion);
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
