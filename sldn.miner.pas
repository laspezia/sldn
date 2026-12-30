//----------------------------------------------------------------------------------------------------------------------
// sldn.miner — майнер: перебор чисел в несколько потоков
//----------------------------------------------------------------------------------------------------------------------
// Работа самая простая во всей программе: взять заготовку блока, вписать число, посчитать медленный хеш, сравнить со сложностью — и так, пока не повезёт. Способа угадать нет, на том всё и
// держится.
//
// Заготовку даёт узел (sldn.net) и меняет её, как только цепочка выросла или прошло пять секунд: в очереди могли появиться новые платежи, да и время в блоке должно идти. Чтобы
// потоки не считали одно и то же, у каждого свои числа: первый берёт n, n+4, n+8…, второй n+1, n+5…
//
// Потоки — самые нетребовательные из возможных: за компьютером сидит человек.
//----------------------------------------------------------------------------------------------------------------------
unit sldn.miner;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils,
	System.SyncObjs,
	soldo.block,
	soldo.address,
	z.net.tcp;
//----------------------------------------------------------------------------------------------------------------------
type
	TzMiner = class
	private const
		STACK_KB = 1024;
	private
		FAddress: TzAddress;
		FThreadCount: Integer;
		FOnFound: TProc<TzBlock>;
		FLock: TCriticalSection;           // на заготовку
		FBlock: TzBlock;
		FDifficulty: UInt64;
		FVersion: Integer;                 // растёт с каждой заготовкой; ноль — считать нечего
		FIsPaused: Boolean;
		FStop: Boolean;
		FThreads: TzThreadCounter;
		FHashes: Int64;
		FStarted: UInt64;
		procedure Launch(_Number: Integer);
		procedure Dig(_Number: Integer);
	public
		// _OnFound зовут из потока майнера
		constructor Create(const _Address: TzAddress; _Threads: Integer; const _OnFound: TProc<TzBlock>);
		// Ждёт свои потоки: не дольше одного хеша
		destructor Destroy; override;
		procedure Give(const _Block: TzBlock; _Difficulty: UInt64);
		// Считать пока нечего: нет соседей или узел сам догоняет
		procedure Pause;
		// Хешей в секунду за последнее время
		function Speed: Double;
		property Address: TzAddress read FAddress;
		property ThreadCount: Integer read FThreadCount;
		property IsPaused: Boolean read FIsPaused;
	end;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
uses
	Winapi.Windows,
	soldo.hash,
	soldo.work,
	soldo.template,
	z.crypto.random;
//----------------------------------------------------------------------------------------------------------------------
constructor TzMiner.Create(const _Address: TzAddress; _Threads: Integer; const _OnFound: TProc<TzBlock>);
var
	i: Integer;
begin
	inherited Create;
	FAddress:=_Address;
	FThreadCount:=_Threads;
	FOnFound:=_OnFound;
	FIsPaused:=True;
	FLock:=TCriticalSection.Create;
	FStarted:=GetTickCount64;
	for i:=0 to _Threads-1 do Launch(i);
end;
//----------------------------------------------------------------------------------------------------------------------
destructor TzMiner.Destroy;
begin
	FStop:=True;
	while FThreads.Live>0 do Sleep(5);
	FLock.Free;
	inherited;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzMiner.Launch(_Number: Integer);
begin
	zSpawn(
		procedure
		begin
			Dig(_Number);
		end, @FThreads, STACK_KB);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzMiner.Give(const _Block: TzBlock; _Difficulty: UInt64);
begin
	FLock.Enter;
	try
		FBlock:=_Block;
		MarkInRoot(FBlock);
		// каждый раз с нового места: одни и те же числа для похожего блока — не ошибка, но и не нужно
		zRandomFill(@FBlock.Nonce, SizeOf(FBlock.Nonce));
		FDifficulty:=_Difficulty;
		Inc(FVersion);
		if FIsPaused
		then
			begin
				FHashes:=0;
				FStarted:=GetTickCount64;
			end;
		FIsPaused:=False;
	finally
		FLock.Leave;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzMiner.Pause;
begin
	FIsPaused:=True;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzMiner.Speed: Double;
var
	time: UInt64;
begin
	time:=GetTickCount64-FStarted;
	if FIsPaused or (time=0) then Exit(0);
	Result:=FHashes*1000/time;
	// забывать далёкое прошлое: скорость спрашивают, чтобы узнать, как дела сейчас
	if time<60000 then Exit;
	FLock.Enter;
	FHashes:=FHashes div 2;
	Inc(FStarted, time div 2);
	FLock.Leave;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzMiner.Dig(_Number: Integer);
var
	work: TzWork;
	block: TzBlock;
	difficulty: UInt64;
	version: Integer;
	hash: TzHash;
begin
	SetThreadPriority(GetCurrentThread, THREAD_PRIORITY_IDLE);
	work:=TzWork.Create;
	try
		version:=0;
		difficulty:=0;
		while not FStop do
			begin
				if FIsPaused
				then
					begin
						Sleep(50);
						Continue;
					end;
				if version<>FVersion
				then
					begin
						FLock.Enter;
						block:=FBlock;
						difficulty:=FDifficulty;
						version:=FVersion;
						FLock.Leave;
						Inc(block.Nonce, UInt32(_Number));
					end;
				if work.IsDone(block, difficulty, hash)
				then
					begin
						// этот блок готов; следующий даст узел, а пока та же заготовка ни к чему
						FIsPaused:=True;
						FOnFound(block);
					end;
				Inc(block.Nonce, UInt32(FThreadCount));
				AtomicIncrement(FHashes);
			end;
	finally
		work.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
