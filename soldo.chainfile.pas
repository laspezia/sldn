//----------------------------------------------------------------------------------------------------------------------
// soldo.chainfile — цепочка на диске, как её хранит C++-узел. Только чтение
//----------------------------------------------------------------------------------------------------------------------
// chain.data — все блоки подряд, без разделителей. Рядом с каждым блоком его платежи целиком и то, что узел посчитал, когда его принял:
// размер, накопленная работа, сколько всего монет вышло и какие номера получили новые монеты. Всё это можно посчитать заново по самим
// блокам, но тогда узел считал бы это заново при каждом запуске; а сверить посчитанное с записанным — лучшая проверка наших правил (soldo.walk).
//
// Где начинается блок, из самого файла не узнать, пока не прочтёшь все предыдущие. Для этого рядом idx.data: число блоков и длина каждого.
// Новый узел (сборка 782 и дальше) вместо него держит базу LevelDB в папке index; её эта программа не читает. Сам chain.data у обоих одинаков, поэтому взять из него блоки можно и
// без указателя, если идти с начала и подряд: так их берёт наш узел (TzBlockStream). Показать блок с середины — только с idx.data (TzChainFile).
//
// Свою цепочку наш узел хранит в том же виде, но указатель у него — база (soldo.store). Показу и прогону всё равно, откуда блоки: оба — TzBlockSource.
//
// Файл открывается так, чтобы не мешать работающему узлу: он может дописывать, пока мы читаем.
//----------------------------------------------------------------------------------------------------------------------
unit soldo.chainfile;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils,
	System.Classes,
	soldo.bytes,
	soldo.tx,
	soldo.block;
//----------------------------------------------------------------------------------------------------------------------
type
	TzStoredTx = record
		Tx: TzTx;
		// номер каждой новой монеты среди монет той же суммы. По этим номерам на неё будут ссылаться кольца
		Numbers: TArray<UInt32>;
	end;
//----------------------------------------------------------------------------------------------------------------------
	// Блок вместе с тем, что о нём посчитал узел
	TzStoredBlock = record
		Block: TzBlock;
		Height: UInt32;
		Size: UInt64;                  // байтов во всех платежах блока, без заголовка
		Work: UInt64;                  // работа цепочки от начала до этого блока включительно
		Generated: UInt64;             // сколько всего монет вышло, вместе с этим блоком
		Txs: TArray<TzStoredTx>;       // нулевой — платёж майнера, он повторён и в самом блоке
		procedure Read(var _R: TzReader);
		procedure Write(var _W: TzWriter);
	end;
//----------------------------------------------------------------------------------------------------------------------
	// Откуда можно взять любой блок цепочки
	TzBlockSource = class abstract
	protected
		function GetCount: UInt32; virtual; abstract;
		function GetFolder: string; virtual; abstract;
		function GetSize: UInt64; virtual; abstract;
	public
		function ReadBlock(_Height: UInt32): TzStoredBlock; virtual; abstract;
		property Count: UInt32 read GetCount;
		property Folder: string read GetFolder;
		property Size: UInt64 read GetSize;    // байтов на диске
	end;
//----------------------------------------------------------------------------------------------------------------------
	TzChainFile = class(TzBlockSource)
	private
		FFolder: string;
		FFile: TFileStream;
		FOffsets: TArray<UInt64>;      // начало каждого блока и конец последнего
		FBuffer: TBytes;
		FFirst, FLoaded: UInt32;       // какие блоки сейчас в памяти
		procedure LoadOffsets(const _FileName: string);
	protected
		function GetCount: UInt32; override;
		function GetFolder: string; override;
		function GetSize: UInt64; override;
	public
		constructor Create(const _Folder: string);
		destructor Destroy; override;
		// подряд — одним куском: по одному блоку было бы намного дольше
		procedure Load(_First, _Count: UInt32);
		// Байты блока, уже загруженного Load. Живут до следующего Load
		procedure Raw(_Height: UInt32; out _Data: Pointer; out _Size: NativeInt);
		function IsLoaded(_Height: UInt32): Boolean;
		function ReadLoaded(_Height: UInt32): TzStoredBlock;
		// где блок лежит в chain.data
		procedure Place(_Height: UInt32; out _Offset, _Bytes: UInt64);
		function ReadBlock(_Height: UInt32): TzStoredBlock; override;
	end;
//----------------------------------------------------------------------------------------------------------------------
	// chain.data с начала до конца, блок за блоком. Назад — только на место, которое кто-то запомнил
	TzBlockStream = class
	private const
		PORTION = 16*1024*1024;
		MAX_BLOCK = 256*1024*1024;
		// sldd, который ещё работает, может снять последние блоки и записать поверх другие, а мы запомнили бы место. Десять мегабайт — это тысяч десять блоков, две недели:
		// так глубоко сеть не передумывает. Их пришлют соседи
		LIVE_TAIL = 10*1000*1000;
	private
		FFolder: string;
		FFile: TFileStream;
		FLimit: UInt64;                // дальше не читаем
		FBuffer: TBytes;
		FStart: UInt64;                // с какого места файла эти байты
		FFilled: NativeInt;            //	и сколько их
		FNext: UInt64;                 // где начинается следующий блок
		FOffset: UInt64;               // где лежит последний прочитанный
		FSize: NativeInt;              //	и сколько занимает
	public
		constructor Create(const _Folder: string);
		destructor Destroy; override;
		procedure Seek(_Offset: UInt64);
		// False — дальше брать нечего: кончился файл или там уже не блоки
		function Next(out _Stored: TzStoredBlock): Boolean;
		// Последний прочитанный записан точно так же
		function IsLast(const _Record: TzWriter): Boolean;
		function ReadAt(_Offset: UInt64; _Size: Integer): TBytes;
		property Folder: string read FFolder;
		property Offset: UInt64 read FOffset;
		property Position: UInt64 read FNext;
		property Limit: UInt64 read FLimit;
	end;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
{$O+}
//----------------------------------------------------------------------------------------------------------------------
uses
	System.IOUtils;
//----------------------------------------------------------------------------------------------------------------------
const
	CHAIN_NAME = 'chain.data';
	INDEX_NAME = 'idx.data';
//----------------------------------------------------------------------------------------------------------------------
resourcestring
	S_NoChain = 'There is no %s in the folder "%s"';
	S_NoIndex = 'There is no %s in the folder "%s": sldd of build 782 or newer keeps the places of the blocks in another way. This command needs a chain of its own or that of an older sldd; '
		+'a node that is started with this folder takes the blocks from it by itself';
	S_BadIndex = 'The file %s is damaged: it promises more than there is';
	S_NoBlock = 'There is no block %d, the last one is %d';
	S_LeftOver = 'Bytes are left after the block %d';
//----------------------------------------------------------------------------------------------------------------------
// TzStoredBlock
//----------------------------------------------------------------------------------------------------------------------
procedure TzStoredBlock.Read(var _R: TzReader);
var
	i, k, count: Integer;
begin
	Block.Read(_R);
	Height:=_R.Num32;
	Size:=_R.Num64;
	Work:=_R.Num64;
	Generated:=_R.Num64;
	Txs:=nil;
	count:=_R.Count;
	for i:=0 to count-1 do
		begin
			if i=Length(Txs) then SetLength(Txs, GrownCount(i, count));
			Txs[i].Tx.Read(_R);
			SetLength(Txs[i].Numbers, _R.Count);
			for k:=0 to High(Txs[i].Numbers) do Txs[i].Numbers[k]:=_R.Num32;
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzStoredBlock.Write(var _W: TzWriter);
var
	i: Integer;
	number: UInt32;
begin
	Block.Write(_W);
	_W.Num(Height);
	_W.Num(Size);
	_W.Num(Work);
	_W.Num(Generated);
	_W.Num(Length(Txs));
	for i:=0 to High(Txs) do
		begin
			Txs[i].Tx.Write(_W);
			_W.Num(Length(Txs[i].Numbers));
			for number in Txs[i].Numbers do _W.Num(number);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
// TzChainFile
//----------------------------------------------------------------------------------------------------------------------
constructor TzChainFile.Create(const _Folder: string);
var
	name: string;
begin
	inherited Create;
	FFolder:=_Folder;
	name:=TPath.Combine(_Folder, CHAIN_NAME);
	if not TFile.Exists(name) then raise Exception.CreateFmt(S_NoChain, [CHAIN_NAME, _Folder]);
	FFile:=TFileStream.Create(name, fmOpenRead or fmShareDenyNone);
	name:=TPath.Combine(_Folder, INDEX_NAME);
	if not TFile.Exists(name) then raise Exception.CreateFmt(S_NoIndex, [INDEX_NAME, _Folder]);
	LoadOffsets(name);
end;
//----------------------------------------------------------------------------------------------------------------------
destructor TzChainFile.Destroy;
begin
	FFile.Free;
	inherited;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzChainFile.LoadOffsets(const _FileName: string);
var
	index: TFileStream;
	sizes: TArray<UInt32>;
	count, offset: UInt64;
	i: Integer;
begin
	index:=TFileStream.Create(_FileName, fmOpenRead or fmShareDenyNone);
	try
		index.ReadBuffer(count, SizeOf(count));
		if count>UInt64(index.Size-SizeOf(count)) div SizeOf(UInt32) then raise EzBroken.CreateFmt(S_BadIndex, [_FileName]);
		SetLength(sizes, count);
		if count>0 then index.ReadBuffer(sizes[0], count*SizeOf(UInt32));
	finally
		index.Free;
	end;
	SetLength(FOffsets, count+1);
	offset:=0;
	for i:=0 to High(sizes) do
		begin
			FOffsets[i]:=offset;
			Inc(offset, sizes[i]);
		end;
	FOffsets[count]:=offset;
	if offset>UInt64(FFile.Size) then raise EzBroken.CreateFmt(S_BadIndex, [_FileName]);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzChainFile.GetCount: UInt32;
begin
	Result:=UInt32(Length(FOffsets)-1);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzChainFile.GetFolder: string;
begin
	Result:=FFolder;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzChainFile.GetSize: UInt64;
begin
	Result:=FOffsets[High(FOffsets)];
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzChainFile.Load(_First, _Count: UInt32);
var
	bytes: UInt64;
begin
	if UInt64(_First)+_Count>Count then raise Exception.CreateFmt(S_NoBlock, [UInt64(_First)+_Count-1, Int64(Count)-1]);
	FLoaded:=0;
	FFirst:=_First;
	bytes:=FOffsets[_First+_Count]-FOffsets[_First];
	if UInt64(Length(FBuffer))<bytes then SetLength(FBuffer, bytes);
	FFile.Position:=Int64(FOffsets[_First]);
	if bytes>0 then FFile.ReadBuffer(FBuffer[0], bytes);
	FLoaded:=_Count;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzChainFile.Raw(_Height: UInt32; out _Data: Pointer; out _Size: NativeInt);
begin
	Assert(IsLoaded(_Height));
	_Data:=@FBuffer[FOffsets[_Height]-FOffsets[FFirst]];
	_Size:=FOffsets[_Height+1]-FOffsets[_Height];
end;
//----------------------------------------------------------------------------------------------------------------------
function TzChainFile.IsLoaded(_Height: UInt32): Boolean;
begin
	Result:=(_Height>=FFirst) and (_Height-FFirst<FLoaded);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzChainFile.Place(_Height: UInt32; out _Offset, _Bytes: UInt64);
begin
	_Offset:=FOffsets[_Height];
	_Bytes:=FOffsets[_Height+1]-_Offset;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzChainFile.ReadBlock(_Height: UInt32): TzStoredBlock;
begin
	Load(_Height, 1);
	Result:=ReadLoaded(_Height);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzChainFile.ReadLoaded(_Height: UInt32): TzStoredBlock;
var
	data: Pointer;
	size: NativeInt;
	r: TzReader;
begin
	Raw(_Height, data, size);
	r:=TzReader.Create(data, size);
	Result.Read(r);
	if not r.IsEnd then raise EzBroken.CreateFmt(S_LeftOver, [_Height]);
end;
//----------------------------------------------------------------------------------------------------------------------
// TzBlockStream
//----------------------------------------------------------------------------------------------------------------------
constructor TzBlockStream.Create(const _Folder: string);
var
	name: string;
begin
	inherited Create;
	FFolder:=_Folder;
	name:=TPath.Combine(_Folder, CHAIN_NAME);
	if not TFile.Exists(name) then raise Exception.CreateFmt(S_NoChain, [CHAIN_NAME, _Folder]);
	FFile:=TFileStream.Create(name, fmOpenRead or fmShareDenyNone);
	FLimit:=UInt64(FFile.Size);
	if TFile.Exists(TPath.Combine(_Folder, INDEX_NAME)) then Exit;     // прежний sldd: за этой папкой давно никого нет
	if FLimit>LIVE_TAIL then Dec(FLimit, LIVE_TAIL) else FLimit:=0;
end;
//----------------------------------------------------------------------------------------------------------------------
destructor TzBlockStream.Destroy;
begin
	FFile.Free;
	inherited;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzBlockStream.Seek(_Offset: UInt64);
begin
	FNext:=_Offset;
	FSize:=0;
end;
//----------------------------------------------------------------------------------------------------------------------
// Где кончается блок, видно только когда он прочтён. Не читается — может быть, в памяти лежит лишь его начало: взять кусок, который начинается с него, потом вдвое больше. И если
// целый он так и не нашёлся, то дальше в файле что-то другое
function TzBlockStream.Next(out _Stored: TzStoredBlock): Boolean;
var
	r: TzReader;
	portion_: NativeInt;
	isFromHere: Boolean;
begin
	// прежний блок сейчас, может быть, уйдёт из памяти, и сравнивать с ним больше нельзя
	FSize:=0;
	portion_:=PORTION;
	isFromHere:=False;
	while FNext<FLimit do
		begin
			if (FNext>=FStart) and (FNext<FStart+UInt64(FFilled))
			then
				try
					r:=TzReader.Create(@FBuffer[FNext-FStart], FFilled-NativeInt(FNext-FStart));
					_Stored.Read(r);
					FOffset:=FNext;
					FSize:=r.Position;
					Inc(FNext, FSize);
					Exit(True);
				except
					on EzBroken do ;
				end;
			if isFromHere
			then
				begin
					if (FStart+UInt64(FFilled)>=FLimit) or (portion_>=MAX_BLOCK) then Exit(False);
					portion_:=portion_*2;
				end;
			isFromHere:=True;
			FStart:=FNext;
			FFilled:=portion_;
			if UInt64(FFilled)>FLimit-FNext then FFilled:=NativeInt(FLimit-FNext);
			if Length(FBuffer)<FFilled then SetLength(FBuffer, FFilled);
			FFile.Position:=Int64(FStart);
			FFile.ReadBuffer(FBuffer[0], FFilled);
		end;
	Result:=False;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzBlockStream.IsLast(const _Record: TzWriter): Boolean;
begin
	if FSize=0 then Exit(False);
	Assert(FOffset>=FStart);
	Result:=_Record.IsSame(@FBuffer[FOffset-FStart], FSize);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzBlockStream.ReadAt(_Offset: UInt64; _Size: Integer): TBytes;
begin
	SetLength(Result, _Size);
	FFile.Position:=Int64(_Offset);
	FFile.ReadBuffer(Result[0], _Size);
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
