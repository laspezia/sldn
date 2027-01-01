//----------------------------------------------------------------------------------------------------------------------
// soldo.store — хранилище узла: блоки в файле, всё остальное — в базе SQLite
//----------------------------------------------------------------------------------------------------------------------
// В папке узла два файла:
//
//	blocks.data		блоки подряд, в том же виде, что chain.data у C++-узла
//	node.db			база. Её можно открыть любой программой для SQLite и посмотреть
//
// Таблицы:
//
//	blocks		высота, хеш, где блок лежит и сколько платежей вышло от начала до него включительно
//	payments	начало хеша платежа -> блок и номер в нём; номер 0 — платёж майнера
//	coins		сумма и номер -> ключ, срок и блок, где монета появилась. Это книга монет (soldo.coins)
//	spent		образы ключей потраченных монет. Одна таблица из одного столбца, а на ней держится запрет двойной траты
//	shared		общие монеты
//	about		сколько байтов blocks.data занято, взяты ли блоки у sldd и с какой высоты действуют новые правила: у пробной сети она другая, и базы нельзя перепутать
//
// ОБРАТНЫЙ ХОД. Снять последний блок — значит прочесть его и убрать из таблиц то, что он принёс: его монеты, его образы, его платежи. Отдельной
// записи «как было» не нужно: всё нужное есть в самом блоке.
//
// НЕГОДНЫЙ БЛОК. Правила судят блок, уже внося его монеты в книгу. Если он не прошёл, книгу надо вернуть. Это умеет сама база: перед блоком ставится
// метка (savepoint), и всё после неё можно отменить разом. Так же отменяется и неудачный переход на другую ветку.
//
// ОБРЫВ ПИТАНИЯ. Изменения копятся и ложатся на диск вместе (Commit): сперва блоки, потом база. Оборвалось посередине — в blocks.data лежит лишний
// хвост, о котором база не знает, и при запуске его отрезают. Для этого файл только растёт: писать поверх снятых блоков нельзя, пока база о них помнит.
//
// ЦЕПОЧКА SLDD. Если узлу дали папку C++-узла, блок, который лежит там байт в байт такой же, второй раз не пишется: в таблице blocks стоит место в том файле
// (place = 1). Четырнадцать гигабайт дважды хранить незачем, а сам тот файл узел только читает. Берёт он их оттуда один раз, soldo.adopt. Файл не наш, и случиться с ним может всякое,
// поэтому у такого блока при каждом чтении сверяется хеш.
//----------------------------------------------------------------------------------------------------------------------
unit soldo.store;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils,
	System.Classes,
	System.Generics.Collections,
	z.u.winsqlite,
	soldo.hash,
	soldo.bytes,
	soldo.tx,
	soldo.coins,
	soldo.tail,
	soldo.chainfile;
//----------------------------------------------------------------------------------------------------------------------
type
	// Диск подвёл: кончилось место, пропал провод, файл заперт. Что теперь лежит в базе, а что только в памяти, узел не знает, и работать дальше нельзя: новые блоки легли бы на дыру.
	// Выход один — закрыться, ничего больше не записав. На диске останется последнее сохранённое, и новый запуск продолжит с него
	EzDisk = class(Exception);
	// Папку держит другой узел, который сейчас работает
	EzTaken = class(Exception);
//----------------------------------------------------------------------------------------------------------------------
	TzStore = class;
//----------------------------------------------------------------------------------------------------------------------
	// Книга монет на диске
	TzStoreBook = class(TzCoinBook)
	private
		FNext: TDictionary<UInt64, UInt32>;    // какой номер получит следующая монета этой суммы. Только чтобы не спрашивать базу каждый раз
		FAddCoin, FLastCoin, FFindCoin, FRemoveCoin, FCoinHeight: TzSqlQuery;
		FAddShared, FCountShared, FFindShared, FSpendShared, FRemoveShared: TzSqlQuery;
		FSpend, FFindSpent, FUnspend: TzSqlQuery;
		FBase: TzSqlite;
		procedure Forget;
		procedure RemoveTx(const _Stored: TzStoredTx);
	public
		constructor Create(_Base: TzSqlite);
		destructor Destroy; override;
		function AddCoin(_Amount, _Unlock: UInt64; const _Key: TzHash; _Height: UInt32): UInt32; override;
		function FindCoin(_Amount: UInt64; _Number: UInt32; out _Key: TzHash; out _Unlock: UInt64): Boolean; override;
		function AddShared(_Amount, _Unlock: UInt64; const _Keys: TArray<TzHash>; _Needed: Byte): UInt32; override;
		function FindShared(_Amount: UInt64; _Number: UInt32; out _Coin: TzSharedCoin): Boolean; override;
		procedure SpendShared(_Amount: UInt64; _Number: UInt32); override;
		function Spend(const _KeyImage: TzHash): Boolean; override;
		function IsSpent(const _KeyImage: TzHash): Boolean; override;
		// в каком блоке монета появилась; False — такой нет
		function FindHeight(_Amount: UInt64; _Number: UInt32; out _Height: UInt32): Boolean;
		// сколько всего монет с такой суммой
		function CountCoins(_Amount: UInt64): UInt32;
	end;
//----------------------------------------------------------------------------------------------------------------------
	TzStore = class(TzBlockSource)
	public const
		BASE_NAME = 'node.db';
	private
		FFolder: string;
		FBase: TzSqlite;
		FFile: TFileStream;
		FEnd: Int64;                           // конец blocks.data
		FIsDirty: Boolean;                     // в blocks.data есть то, что ещё не на диске
		FOld: TzBlockStream;
		FBook: TzStoreBook;
		FCount: UInt32;
		FTxCount: UInt64;                      // платежей во всех блоках
		FMarks: TStack<UInt32>;                // метки: сколько блоков было, когда их ставили
		FCommitted: UInt64;                    // когда последний раз сохранили, мс
		FPause: UInt64;                        // сколько ждать до следующего раза
		FTrouble: string;                  // чем подвёл диск; пусто — ничем
		FIsOpen: Boolean;
		FAddBlock, FFindBlock, FGetBlock, FGetHashes, FGetTxs, FRemoveBlock: TzSqlQuery;
		FAddPayment, FFindPayment, FRemovePayment: TzSqlQuery;
		procedure TakeFile;
		procedure Write(const _What: TProc);
		function GetIsSpoiled: Boolean;
		procedure DoPush(const _Stored: TzStoredBlock; const _Hash: TzHash);
		function DoPop: TzStoredBlock;
		procedure CutTail;
		procedure CheckLast;
		procedure CheckNetwork;
		procedure CountTxs(const _OnLog: TProc<string>);
	protected
		function GetCount: UInt32; override;
		function GetFolder: string; override;
		function GetSize: UInt64; override;
	public
		// _OldFolder — папка C++-узла, пусто — нет её
		constructor Create(const _Folder, _OldFolder: string; const _OnLog: TProc<string> = nil);
		destructor Destroy; override;
		function ReadBlock(_Height: UInt32): TzStoredBlock; override;
		function BlockHash(_Height: UInt32): TzHash;
		// подряд, начиная с этой высоты; сколько найдётся
		function BlockHashes(_From: UInt32; _Limit: Integer): TArray<TzHash>;
		function FindBlock(const _Hash: TzHash; out _Height: UInt32): Boolean;
		function FindPayment(const _Hash: TzHash; out _Height: UInt32; out _Number: Integer): Boolean;
		// Следующий по высоте блок. Его монеты и образы уже в книге: их внёс судья
		procedure Push(const _Stored: TzStoredBlock; const _Hash: TzHash);
		// Снять последний блок вместе со всем, что он принёс
		function Pop: TzStoredBlock;
		// Конец цепочки, какой она была бы из _Count блоков
		function LoadTail(_Count: UInt32): TzTail;
		// Метки вложенные: поставить, оставить всё после неё или вернуть всё как было
		procedure Mark;
		procedure Keep;
		procedure Return;
		// Всё — на диск. Только между блоками, без меток
		procedure Commit;
		procedure CommitIfTime;
		// Впереди много блоков подряд: памяти больше, на диск реже
		procedure Hurry(_IsHurry: Boolean);
		// Сколько платежей, вместе с платежами майнеров, от начала до этого блока включительно
		function TxCountAt(_Height: UInt32): UInt64;
		property Book: TzStoreBook read FBook;
		// Ошибка случилась посреди суда над блоком. Если это беда с диском — дальше ни шагу: EzDisk
		procedure Suspect(_Error: TObject);
		// Писать больше нельзя: см. EzDisk
		property IsSpoiled: Boolean read GetIsSpoiled;
		// Для проверок: устроить базе беду
		property Base: TzSqlite read FBase;
		// Файл блоков sldd; nil — его не дали
		property Old: TzBlockStream read FOld;
		// Взято из него ещё не всё
		function IsOldWaiting: Boolean;
		// Где в нём кончается последний взятый блок
		function OldEnd: UInt64;
		// Больше туда не ходить
		procedure EndOld;
	end;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
{$O+}
//----------------------------------------------------------------------------------------------------------------------
uses
	Winapi.Windows,
	System.IOUtils,
	soldo.tone,
	soldo.params;
//----------------------------------------------------------------------------------------------------------------------
const
	BLOCKS_NAME = 'blocks.data';
	PLACE_OWN = 0;
	PLACE_OLD = 1;
	COMMIT_MILLISECONDS = 10000;
	COMMIT_MILLISECONDS_HURRY = 120000;
	MARK_SIZE = 8;                     // сколько байтов хеша хватает, чтобы искать. Совпали случайно — сверим хеш целиком
	SCHEMA =
		'create table if not exists blocks(height integer primary key, hash blob not null, place integer not null, offset integer not null, bytes integer not null, txs integer not null default 0);'+
		'create index if not exists blocks_by_hash on blocks(substr(hash, 1, 8));'+
		'create table if not exists payments(mark blob not null, height integer not null, number integer not null, primary key(mark, height, number)) without rowid;'+
		'create table if not exists coins(amount integer not null, number integer not null, key blob not null, unlock integer not null, height integer not null, '+
			'primary key(amount, number)) without rowid;'+
		'create table if not exists spent(image blob primary key) without rowid;'+
		'create table if not exists shared(amount integer not null, number integer not null, keys blob not null, needed integer not null, unlock integer not null, '+
			'is_spent integer not null, primary key(amount, number)) without rowid;'+
		'create table if not exists about(name text primary key, value integer not null) without rowid;';
	// WAL: читать базу может и кто-то ещё, а обрыв её не портит. normal — диск ждут не на каждом сохранении: потерять можно последние секунды, но не целость
	SETTINGS = 'pragma page_size=4096; pragma journal_mode=wal; pragma synchronous=normal; pragma temp_store=memory;';
	// Сколько памяти брать базе, килобайты
	//
	// Образы ключей и хеши случайны, поэтому каждая запись попадает в случайное место таблицы. За десять секунд переноса их набирается столько, что меняется почти каждая страница, и на
	// диск уходит вся база целиком. У живого узла блок раз в две минуты, и заметить это нельзя; при переносе — это главное, чего он ждёт
	MEMORY_USUAL = 'pragma cache_size=-100000;';
	MEMORY_HURRY = 'pragma cache_size=-1000000;';
//----------------------------------------------------------------------------------------------------------------------
resourcestring
	S_SHORT_FILE = 'The file %s is damaged: it is shorter than the base says';
	S_TAKEN = 'Another node is running with the folder %s. Every node needs a folder of its own';
	S_DISK = 'The folder %s cannot be written, the node has to stop. What has been saved is whole, the next start goes on from it. The reason: %s';
	S_NOT_THERE = 'The block %d is not where the base says. If its chain has been moved, put the new folder into the settings';
	S_NO_BLOCK = 'There is no block %d, the last one is %d';
	S_NO_OLD = 'A part of the blocks is in the chain of another node, and its folder is not in the settings';
	S_OTHER_NETWORK = 'The base in %s is of another network: its fork is at %d, not at %d';
	S_WRONG_COINS = 'The base does not agree with the block %d: %s';
//----------------------------------------------------------------------------------------------------------------------
// КНИГА МОНЕТ
//----------------------------------------------------------------------------------------------------------------------
constructor TzStoreBook.Create(_Base: TzSqlite);
begin
	inherited Create;
	FBase:=_Base;
	FNext:=TDictionary<UInt64, UInt32>.Create;
	FAddCoin:=_Base.Prepare('insert into coins(amount, number, key, unlock, height) values(?, ?, ?, ?, ?)');
	FLastCoin:=_Base.Prepare('select number from coins where amount=? order by number desc limit 1');
	FFindCoin:=_Base.Prepare('select key, unlock from coins where amount=? and number=?');
	FCoinHeight:=_Base.Prepare('select height from coins where amount=? and number=?');
	FRemoveCoin:=_Base.Prepare('delete from coins where amount=? and number=?');
	FAddShared:=_Base.Prepare('insert into shared(amount, number, keys, needed, unlock, is_spent) values(?, ?, ?, ?, ?, 0)');
	FCountShared:=_Base.Prepare('select count(*) from shared where amount=?');
	FFindShared:=_Base.Prepare('select keys, needed, unlock, is_spent from shared where amount=? and number=?');
	FSpendShared:=_Base.Prepare('update shared set is_spent=? where amount=? and number=?');
	FRemoveShared:=_Base.Prepare('delete from shared where amount=? and number=?');
	FSpend:=_Base.Prepare('insert or ignore into spent(image) values(?)');
	FFindSpent:=_Base.Prepare('select 1 from spent where image=?');
	FUnspend:=_Base.Prepare('delete from spent where image=?');
end;
//----------------------------------------------------------------------------------------------------------------------
destructor TzStoreBook.Destroy;
begin
	FNext.Free;
	inherited;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzStoreBook.Forget;
begin
	FNext.Clear;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzStoreBook.CountCoins(_Amount: UInt64): UInt32;
begin
	if FNext.TryGetValue(_Amount, Result) then Exit;
	Result:=0;
	if FLastCoin.Bind(1, Int64(_Amount)).Step then Result:=UInt32(FLastCoin.Int(0))+1;
	FLastCoin.Reset;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzStoreBook.AddCoin(_Amount, _Unlock: UInt64; const _Key: TzHash; _Height: UInt32): UInt32;
begin
	Result:=CountCoins(_Amount);
	FAddCoin.Bind(1, Int64(_Amount)).Bind(2, Result).BindBlob(3, @_Key, SizeOf(_Key)).Bind(4, Int64(_Unlock)).Bind(5, _Height).Run;
	FNext.AddOrSetValue(_Amount, Result+1);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzStoreBook.FindCoin(_Amount: UInt64; _Number: UInt32; out _Key: TzHash; out _Unlock: UInt64): Boolean;
begin
	_Unlock:=0;
	Result:=FFindCoin.Bind(1, Int64(_Amount)).Bind(2, _Number).Step;
	if Result
	then
		begin
			FFindCoin.BlobTo(0, @_Key, SizeOf(_Key));
			_Unlock:=UInt64(FFindCoin.Int(1));
		end;
	FFindCoin.Reset;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzStoreBook.FindHeight(_Amount: UInt64; _Number: UInt32; out _Height: UInt32): Boolean;
begin
	_Height:=0;
	Result:=FCoinHeight.Bind(1, Int64(_Amount)).Bind(2, _Number).Step;
	if Result then _Height:=UInt32(FCoinHeight.Int(0));
	FCoinHeight.Reset;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzStoreBook.AddShared(_Amount, _Unlock: UInt64; const _Keys: TArray<TzHash>; _Needed: Byte): UInt32;
begin
	FCountShared.Bind(1, Int64(_Amount)).Step;
	Result:=UInt32(FCountShared.Int(0));
	FCountShared.Reset;
	FAddShared.Bind(1, Int64(_Amount)).Bind(2, Result).BindBlob(3, Pointer(_Keys), Length(_Keys)*SizeOf(TzHash)).Bind(4, _Needed).Bind(5, Int64(_Unlock)).Run;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzStoreBook.FindShared(_Amount: UInt64; _Number: UInt32; out _Coin: TzSharedCoin): Boolean;
var
	keys: TBytes;
begin
	Result:=FFindShared.Bind(1, Int64(_Amount)).Bind(2, _Number).Step;
	if Result
	then
		begin
			keys:=FFindShared.Blob(0);
			SetLength(_Coin.Keys, Length(keys) div SizeOf(TzHash));
			if keys<>nil then Move(keys[0], _Coin.Keys[0], Length(keys));
			_Coin.Needed:=Byte(FFindShared.Int(1));
			_Coin.Unlock:=UInt64(FFindShared.Int(2));
			_Coin.IsSpent:=FFindShared.Int(3)<>0;
		end;
	FFindShared.Reset;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzStoreBook.SpendShared(_Amount: UInt64; _Number: UInt32);
begin
	FSpendShared.Bind(1, 1).Bind(2, Int64(_Amount)).Bind(3, _Number).Run;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzStoreBook.IsSpent(const _KeyImage: TzHash): Boolean;
begin
	Result:=FFindSpent.BindBlob(1, @_KeyImage, SizeOf(_KeyImage)).Step;
	FFindSpent.Reset;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzStoreBook.Spend(const _KeyImage: TzHash): Boolean;
begin
	FSpend.BindBlob(1, @_KeyImage, SizeOf(_KeyImage)).Run;
	Result:=FBase.Changes=1;
end;
//----------------------------------------------------------------------------------------------------------------------
// Забыть всё, что платёж принёс и потратил
procedure TzStoreBook.RemoveTx(const _Stored: TzStoredTx);
var
	i: Integer;
	query: TzSqlQuery;
begin
	for i:=0 to High(_Stored.Tx.Outputs) do
		begin
			if _Stored.Tx.Outputs[i].Kind=okCoin then query:=FRemoveCoin else query:=FRemoveShared;
			query.Bind(1, Int64(_Stored.Tx.Outputs[i].Amount)).Bind(2, _Stored.Numbers[i]).Run;
			if FBase.Changes<>1 then raise EzBroken.Create('a coin of it is not there');
		end;
	for i:=0 to High(_Stored.Tx.Inputs) do
		case _Stored.Tx.Inputs[i].Kind of
			ikCoin:
				begin
					FUnspend.BindBlob(1, @_Stored.Tx.Inputs[i].KeyImage, SizeOf(TzHash)).Run;
					if FBase.Changes<>1 then raise EzBroken.Create('a key image of it is not there');
				end;
			ikShared: FSpendShared.Bind(1, 0).Bind(2, Int64(_Stored.Tx.Inputs[i].Amount)).Bind(3, _Stored.Tx.Inputs[i].Index).Run;
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
// ОТКРЫТЬ И ЗАКРЫТЬ
//----------------------------------------------------------------------------------------------------------------------
constructor TzStore.Create(const _Folder, _OldFolder: string; const _OnLog: TProc<string>);
begin
	inherited Create;
	FFolder:=_Folder;
	FMarks:=TStack<UInt32>.Create;
	TDirectory.CreateDirectory(_Folder);
	if _OldFolder<>'' then FOld:=TzBlockStream.Create(_OldFolder);
	TakeFile;
	FBase:=TzSqlite.Create(TPath.Combine(_Folder, BASE_NAME));
	FBase.Exec(SETTINGS);
	FBase.Exec(SCHEMA);
	CheckNetwork;
	CountTxs(_OnLog);
	FAddBlock:=FBase.Prepare('insert into blocks(height, hash, place, offset, bytes, txs) values(?, ?, ?, ?, ?, ?)');
	FGetTxs:=FBase.Prepare('select txs from blocks where height=?');
	FFindBlock:=FBase.Prepare('select height, hash from blocks where substr(hash, 1, 8)=?');
	FGetBlock:=FBase.Prepare('select hash, place, offset, bytes from blocks where height=?');
	FGetHashes:=FBase.Prepare('select hash from blocks where height>=? order by height limit ?');
	FRemoveBlock:=FBase.Prepare('delete from blocks where height=?');
	FAddPayment:=FBase.Prepare('insert into payments(mark, height, number) values(?, ?, ?)');
	FFindPayment:=FBase.Prepare('select height, number from payments where mark=?');
	FRemovePayment:=FBase.Prepare('delete from payments where mark=? and height=? and number=?');
	FBook:=TzStoreBook.Create(FBase);
	FCount:=UInt32(FBase.Scalar('select max(height) from blocks', -1)+1);
	if FCount>0 then FTxCount:=TxCountAt(FCount-1);
	CutTail;
	CheckLast;
	Hurry(False);
	FCommitted:=GetTickCount64;
	FBase.Exec('begin');
	FIsOpen:=True;
end;
//----------------------------------------------------------------------------------------------------------------------
destructor TzStore.Destroy;
begin
	// С незакрытой меткой сюда попадают только из-за ошибки посреди блока: половину блока сохранять нельзя, база забудет её сама
	if FIsOpen and not IsSpoiled and (FMarks.Count=0) then Commit;
	FBook.Free;
	FBase.Free;
	FFile.Free;
	FOld.Free;
	FMarks.Free;
	inherited;
end;
//----------------------------------------------------------------------------------------------------------------------
// Раньше базы: пока файл держим мы, вторая программа с той же папкой дальше этого места не пройдёт и ничего не испортит
procedure TzStore.TakeFile;
var
	name: string;
	probe: THandle;
begin
	name:=TPath.Combine(FFolder, BLOCKS_NAME);
	if TFile.Exists(name)
	then
		begin
			probe:=FileOpen(name, fmOpenReadWrite or fmShareDenyWrite);
			if (probe=INVALID_HANDLE_VALUE) and (GetLastError=ERROR_SHARING_VIOLATION) then raise EzTaken.CreateFmt(S_TAKEN, [FFolder]);
			if probe<>INVALID_HANDLE_VALUE then FileClose(probe);
		end;
	if TFile.Exists(name) then FFile:=TFileStream.Create(name, fmOpenReadWrite or fmShareDenyWrite)
	else FFile:=TFileStream.Create(name, fmCreate or fmShareDenyWrite);
end;
//----------------------------------------------------------------------------------------------------------------------
// Хвост, о котором база не знает, остался от обрыва: отрезать
procedure TzStore.CutTail;
begin
	FEnd:=FBase.Scalar('select value from about where name=''end''');
	if FFile.Size<FEnd then raise EzBroken.CreateFmt(S_SHORT_FILE, [TPath.Combine(FFolder, BLOCKS_NAME)]);
	if FFile.Size>FEnd then FFile.Size:=FEnd;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzStore.CheckNetwork;
var
	fork: Int64;
begin
	fork:=FBase.Scalar('select value from about where name=''fork''', -1);
	if fork<0
	then
		begin
			// Старая база без отметки может быть только от настоящей сети
			fork:=ForkHeight;
			if FBase.Scalar('select count(*) from (select 1 from blocks limit 1)', 0)>0 then fork:=FORK_HEIGHT_MAIN;
			FBase.Exec('insert into about(name, value) values(''fork'', '+IntToStr(fork)+')');
		end;
	if fork<>ForkHeight then raise Exception.CreateFmt(S_OTHER_NETWORK, [FFolder, fork, ForkHeight]);
end;
//----------------------------------------------------------------------------------------------------------------------
// Счёт платежей появился позже остального. В старой базе его ещё нет: посчитать один раз и записать
procedure TzStore.CountTxs(const _OnLog: TProc<string>);
var
	counts, update: TzSqlQuery;
	sum: Int64;
begin
	if FBase.Scalar('select count(*) from pragma_table_info(''blocks'') where name=''txs''', 0)>0 then Exit;
	if Assigned(_OnLog) then _OnLog(Told(tnStep, 'chain', 'The base is of the previous version. The payments of each block are counted once, it may take several minutes'));
	// сортировать миллионы строк — на диске, а не в памяти
	FBase.Exec('pragma temp_store=file; begin; alter table blocks add column txs integer not null default 0');
	counts:=FBase.Prepare('select height, count(*) from payments group by height order by height');
	update:=FBase.Prepare('update blocks set txs=? where height=?');
	sum:=0;
	while counts.Step do
		begin
			Inc(sum, counts.Int(1));
			update.Bind(1, sum).Bind(2, counts.Int(0)).Run;
		end;
	FBase.Exec('commit; pragma temp_store=memory');
end;
//----------------------------------------------------------------------------------------------------------------------
function TzStore.TxCountAt(_Height: UInt32): UInt64;
begin
	Result:=0;
	if FGetTxs.Bind(1, _Height).Step then Result:=UInt64(FGetTxs.Int(0));
	FGetTxs.Reset;
end;
//----------------------------------------------------------------------------------------------------------------------
// Последний блок на месте и тот самый? Не на месте он бывает, когда старую цепочку переложили или подменили
procedure TzStore.CheckLast;
begin
	if FCount=0 then Exit;
	try
		if ReadBlock(FCount-1).Block.Hash=BlockHash(FCount-1) then Exit;
	except
		on EzBroken do ;
	end;
	raise EzBroken.CreateFmt(S_NOT_THERE, [FCount-1]);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzStore.GetCount: UInt32;
begin
	Result:=FCount;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzStore.GetFolder: string;
begin
	Result:=FFolder;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzStore.GetSize: UInt64;
begin
	Result:=UInt64(FEnd)+UInt64(FBase.Scalar('select page_count*page_size from pragma_page_count(), pragma_page_size()'));
end;
//----------------------------------------------------------------------------------------------------------------------
// ПРОЧЕСТЬ
//----------------------------------------------------------------------------------------------------------------------
function TzStore.ReadBlock(_Height: UInt32): TzStoredBlock;
var
	place, size: Integer;
	offset: Int64;
	hash: TzHash;
	data: TBytes;
	r: TzReader;
begin
	if not FGetBlock.Bind(1, _Height).Step then raise Exception.CreateFmt(S_NO_BLOCK, [_Height, Int64(FCount)-1]);
	FGetBlock.BlobTo(0, @hash, SizeOf(hash));
	place:=FGetBlock.Int(1);
	offset:=FGetBlock.Int(2);
	size:=FGetBlock.Int(3);
	FGetBlock.Reset;
	if place=PLACE_OWN
	then
		begin
			SetLength(data, size);
			FFile.Position:=offset;
			FFile.ReadBuffer(data[0], size);
			r:=TzReader.Create(data);
			Result.Read(r);
			Exit;
		end;
	if FOld=nil then raise Exception.Create(S_NO_OLD);
	try
		data:=FOld.ReadAt(UInt64(offset), size);
		r:=TzReader.Create(data);
		Result.Read(r);
		if Result.Block.Hash=hash then Exit;
	except
		on EzBroken do ;
		on EStreamError do ;
	end;
	raise EzBroken.CreateFmt(S_NOT_THERE, [_Height]);
end;
//----------------------------------------------------------------------------------------------------------------------
// ЦЕПОЧКА SLDD
//----------------------------------------------------------------------------------------------------------------------
function TzStore.IsOldWaiting: Boolean;
begin
	Result:=(FOld<>nil) and (FBase.Scalar('select value from about where name=''adopted''', 0)=0);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzStore.OldEnd: UInt64;
begin
	Result:=UInt64(FBase.Scalar('select offset+bytes from blocks where place=1 order by height desc limit 1', 0));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzStore.EndOld;
begin
	Write(
		procedure
		begin
			FBase.Exec('insert or replace into about(name, value) values(''adopted'', 1)');
		end);
	Commit;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzStore.BlockHash(_Height: UInt32): TzHash;
begin
	if not FGetBlock.Bind(1, _Height).Step then raise Exception.CreateFmt(S_NO_BLOCK, [_Height, Int64(FCount)-1]);
	FGetBlock.BlobTo(0, @Result, SizeOf(Result));
	FGetBlock.Reset;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzStore.BlockHashes(_From: UInt32; _Limit: Integer): TArray<TzHash>;
var
	count: Integer;
begin
	SetLength(Result, _Limit);
	count:=0;
	FGetHashes.Bind(1, _From).Bind(2, _Limit);
	while FGetHashes.Step do
		begin
			FGetHashes.BlobTo(0, @Result[count], SizeOf(TzHash));
			Inc(count);
		end;
	SetLength(Result, count);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzStore.FindBlock(const _Hash: TzHash; out _Height: UInt32): Boolean;
var
	hash: TzHash;
begin
	Result:=False;
	_Height:=0;
	FFindBlock.BindBlob(1, @_Hash, MARK_SIZE);
	while not Result and FFindBlock.Step do
		begin
			FFindBlock.BlobTo(1, @hash, SizeOf(hash));
			Result:=hash=_Hash;
			if Result then _Height:=UInt32(FFindBlock.Int(0));
		end;
	FFindBlock.Reset;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzStore.FindPayment(const _Hash: TzHash; out _Height: UInt32; out _Number: Integer): Boolean;
var
	places: TArray<TPair<UInt32, Integer>>;
	place: TPair<UInt32, Integer>;
	stored: TzStoredBlock;
begin
	places:=nil;
	FFindPayment.BindBlob(1, @_Hash, MARK_SIZE);
	while FFindPayment.Step do places:=places+[TPair<UInt32, Integer>.Create(UInt32(FFindPayment.Int(0)), Integer(FFindPayment.Int(1)))];
	for place in places do
		begin
			stored:=ReadBlock(place.Key);
			if (place.Value<=High(stored.Txs)) and (stored.Txs[place.Value].Tx.Hash=_Hash)
			then
				begin
					_Height:=place.Key;
					_Number:=place.Value;
					Exit(True);
				end;
		end;
	Result:=False;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzStore.LoadTail(_Count: UInt32): TzTail;
var
	height: UInt32;
	stored: TzStoredBlock;
begin
	Result.Clear;
	if _Count=0 then Exit;
	// больше стольких блоков ни одному правилу не нужно
	if _Count>DIFFICULTY_MEMORY then Result.Height:=_Count-DIFFICULTY_MEMORY;
	for height:=Result.Height to _Count-1 do
		begin
			stored:=ReadBlock(height);
			Result.Push(BlockHash(height), stored.Block.Time, stored.Size, stored.Work, stored.Generated);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
// ДОБАВИТЬ И СНЯТЬ
//----------------------------------------------------------------------------------------------------------------------
procedure TzStore.Push(const _Stored: TzStoredBlock; const _Hash: TzHash);
begin
	Write(
		procedure
		begin
			DoPush(_Stored, _Hash);
		end);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzStore.Pop: TzStoredBlock;
var
	stored: TzStoredBlock;
begin
	Write(
		procedure
		begin
			stored:=DoPop;
		end);
	Result:=stored;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzStore.DoPush(const _Stored: TzStoredBlock; const _Hash: TzHash);
var
	w: TzWriter;
	data: TBytes;
	offset: UInt64;
	place, i: Integer;
	id: TzHash;
begin
	w.Clear;
	_Stored.Write(w);
	if (FOld<>nil) and FOld.IsLast(w)
	then
		begin
			place:=PLACE_OLD;
			offset:=FOld.Offset;
		end
	else
		begin
			place:=PLACE_OWN;
			offset:=UInt64(FEnd);
			data:=w.ToBytes;
			FFile.Position:=FEnd;
			FFile.WriteBuffer(data[0], Length(data));
			Inc(FEnd, Length(data));
			FIsDirty:=True;
		end;
	FAddBlock.Bind(1, FCount).BindBlob(2, @_Hash, SizeOf(_Hash)).Bind(3, place).Bind(4, Int64(offset)).Bind(5, w.Size).Bind(6, Int64(FTxCount)+Length(_Stored.Txs)).Run;
	Inc(FTxCount, Length(_Stored.Txs));
	for i:=0 to High(_Stored.Txs) do
		begin
			if i=0 then id:=_Stored.Block.Miner.Hash else id:=_Stored.Block.TxHashes[i-1];
			FAddPayment.BindBlob(1, @id, MARK_SIZE).Bind(2, FCount).Bind(3, i).Run;
		end;
	Inc(FCount);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzStore.DoPop: TzStoredBlock;
var
	i: Integer;
	id: TzHash;
begin
	Result:=ReadBlock(FCount-1);
	try
		for i:=High(Result.Txs) downto 0 do
			begin
				FBook.RemoveTx(Result.Txs[i]);
				if i=0 then id:=Result.Block.Miner.Hash else id:=Result.Block.TxHashes[i-1];
				FRemovePayment.BindBlob(1, @id, MARK_SIZE).Bind(2, FCount-1).Bind(3, i).Run;
			end;
	except
		on e: EzBroken do raise EzBroken.CreateFmt(S_WRONG_COINS, [FCount-1, e.Message]);
	end;
	FRemoveBlock.Bind(1, FCount-1).Run;
	FBook.Forget;
	Dec(FCount);
	Dec(FTxCount, Length(Result.Txs));
end;
//----------------------------------------------------------------------------------------------------------------------
// МЕТКИ И ДИСК
//----------------------------------------------------------------------------------------------------------------------
// Всё, что меняет базу или файл. Ошибка здесь — не чужой негодный блок, а беда с диском, и после неё — больше ни одной записи
procedure TzStore.Write(const _What: TProc);
begin
	if IsSpoiled then raise EzDisk.CreateFmt(S_DISK, [FFolder, FTrouble]);
	try
		_What();
	except
		on e: Exception do
			begin
				if e is EzBroken then raise;       // блок не сходится с базой: это не диск, скажет сам
				FTrouble:=e.ClassName+', '+e.Message;
				raise EzDisk.CreateFmt(S_DISK, [FFolder, FTrouble]);
			end;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzStore.GetIsSpoiled: Boolean;
begin
	Result:=FTrouble<>'';
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzStore.Suspect(_Error: TObject);
begin
	if IsSpoiled or not ((_Error is EzSqlite) or (_Error is EStreamError) or (_Error is EOSError) or (_Error is EInOutError)) then Exit;
	FTrouble:=_Error.ClassName+', '+Exception(_Error).Message;
	raise EzDisk.CreateFmt(S_DISK, [FFolder, FTrouble]);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzStore.Mark;
begin
	Write(
		procedure
		begin
			FBase.Exec('savepoint m'+IntToStr(FMarks.Count));
		end);
	FMarks.Push(FCount);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzStore.Keep;
begin
	FMarks.Pop;
	Write(
		procedure
		begin
			FBase.Exec('release m'+IntToStr(FMarks.Count));
		end);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzStore.Return;
begin
	FCount:=FMarks.Pop;
	// при нехватке места SQLite иногда отменяет всё сразу, и тогда метки уже нет: сохранённое цело, а память узла — нет
	Write(
		procedure
		var
			name: string;
		begin
			name:='m'+IntToStr(FMarks.Count);
			FBase.Exec('rollback to '+name+'; release '+name);
		end);
	FBook.Forget;
	// Только теперь: при смене ветки строка этого блока могла быть снята, и вернула её лишь отмена
	FTxCount:=0;
	if FCount>0 then FTxCount:=TxCountAt(FCount-1);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzStore.Commit;
begin
	Assert(IsSpoiled or (FMarks.Count=0));
	Write(
		procedure
		begin
			// Порядок важен: база не должна узнать о блоке раньше, чем он окажется на диске
			if FIsDirty and not FlushFileBuffers(FFile.Handle) then RaiseLastOSError;
			FIsDirty:=False;
			FBase.Exec('insert or replace into about(name, value) values(''end'', '+IntToStr(FEnd)+')');
			FBase.Exec('commit; begin');
		end);
	FCommitted:=GetTickCount64;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzStore.CommitIfTime;
begin
	if GetTickCount64-FCommitted>=FPause then Commit;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzStore.Hurry(_IsHurry: Boolean);
begin
	if _IsHurry
	then
		begin
			FBase.Exec(MEMORY_HURRY);
			FPause:=COMMIT_MILLISECONDS_HURRY;
		end
	else
		begin
			FBase.Exec(MEMORY_USUAL);
			FPause:=COMMIT_MILLISECONDS;
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
