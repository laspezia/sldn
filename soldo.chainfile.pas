//----------------------------------------------------------------------------------------------------------------------
// soldo.chainfile — цепочка на диске, как её хранит C++-узел. Только чтение
//----------------------------------------------------------------------------------------------------------------------
// chain.data — все блоки подряд, без разделителей. Рядом с каждым блоком его платежи целиком и то, что узел посчитал, когда его принял:
// размер, накопленная работа, сколько всего монет вышло и какие номера получили новые монеты. Всё это можно посчитать заново по самим
// блокам, но тогда узел считал бы это заново при каждом запуске; а сверить посчитанное с записанным — лучшая проверка наших правил (soldo.walk).
//
// Где начинается блок, из самого файла не узнать, пока не прочтёшь все предыдущие. Для этого рядом idx.data: число блоков и длина каждого.
// Новый узел (сборка 782 и дальше) вместо него держит базу LevelDB в папке index; её эта программа не читает.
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
	S_NoIndex = 'There is no %s in the folder "%s". A node of build 782 or newer keeps the places of the blocks in the folder "index", '
		+'this program cannot read it yet: give it a chain of an older node';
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
end.
//----------------------------------------------------------------------------------------------------------------------
