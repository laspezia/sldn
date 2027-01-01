//----------------------------------------------------------------------------------------------------------------------
// soldo.adopt — взять блоки у sldd, который работает или работал на этом же компьютере
//----------------------------------------------------------------------------------------------------------------------
// Новому узлу нужны все блоки с первого. По сети это те же четырнадцать гигабайт, что уже лежат рядом, в chain.data у C++-узла. Поэтому, если узлу назвали ту папку, он берёт их
// прямо оттуда: читает подряд и отдаёт суду, как пришедшие от соседа. Верить файлу на слово незачем: мог испортиться, а мог быть и от другой монеты.
//
// Себе узел такой блок не переписывает, а запоминает место в том файле (soldo.store). Снятые блоки sldd не стирает, за ними просто идут другие, с той же высоты. Перейти на них, как на
// ветку, вышло бы не всегда: снимал, может быть, и человек, командой, а ветке, в которой нет наших платежей, узел не верит. Поэтому делаем то же, что сделал тогда sldd, — снимаем свои.
//
// Делается это один раз. Прервали — новый запуск продолжит после последнего взятого блока. Кончилось — остальное, как и всё дальнейшее, приходит от соседей.
//----------------------------------------------------------------------------------------------------------------------
unit soldo.adopt;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils,
	soldo.tone,
	soldo.chain;
//----------------------------------------------------------------------------------------------------------------------
type
	TzAdoption = class
	private const
		PROGRESS_PAUSE = 30;               // секунды
	private
		FChain: TzChain;
		FOnLog: TProc<string>;
		FStarted, FTold: UInt64;           // секунды
		FTaken, FToldAt: UInt32;
		procedure Log(_Tone: TzTone; const _Text: string);
		procedure Finish(const _Why: string);
	public
		constructor Create(_Chain: TzChain; const _OnLog: TProc<string>);
		destructor Destroy; override;
		// Один блок. False — всё взято
		function Step: Boolean;
		// Раз в полминуты — сколько уже взято
		procedure TellProgress;
	end;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
uses
	System.Classes,
	System.Math,
	soldo.hash,
	soldo.money,
	soldo.tx,
	soldo.chainfile;
//----------------------------------------------------------------------------------------------------------------------
constructor TzAdoption.Create(_Chain: TzChain; const _OnLog: TProc<string>);
var
	source: TzBlockStream;
begin
	inherited Create;
	FChain:=_Chain;
	FOnLog:=_OnLog;
	FStarted:=FChain.Clock();
	FTold:=FStarted;
	source:=FChain.Store.Old;
	source.Seek(FChain.Store.OldEnd);
	if source.Position<source.Limit then Log(tnStep, Format('The blocks are taken from %s first. It is done once and can be interrupted', [source.Folder]));
	FChain.Store.Hurry(True);
end;
//----------------------------------------------------------------------------------------------------------------------
destructor TzAdoption.Destroy;
begin
	FChain.Store.Hurry(False);
	inherited;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzAdoption.Log(_Tone: TzTone; const _Text: string);
begin
	if Assigned(FOnLog) then FOnLog(Told(_Tone, 'chain', _Text));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzAdoption.Finish(const _Why: string);
begin
	FChain.Store.EndOld;
	if _Why<>'' then Log(tnWarning, Format('The file in %s goes on with something else: %s', [FChain.Store.Old.Folder, _Why]));
	if (FTaken>0) or (_Why<>'') then Log(tnGood, Format('%s blocks have been taken in %d s, the rest comes from other nodes', [NumberToStr(FTaken), FChain.Clock()-FStarted]));
end;
//----------------------------------------------------------------------------------------------------------------------
function TzAdoption.Step: Boolean;
var
	stored: TzStoredBlock;
	txs: TArray<TzTx>;
	i: Integer;
begin
	try
		Result:=FChain.Store.Old.Next(stored);
	except
		// диск с той цепочкой отняли. Своё цело, и без неё можно жить дальше
		on e: EStreamError do
			begin
				Finish(e.Message);
				Exit(False);
			end;
	end;
	if not Result
	then
		begin
			Finish('');
			Exit;
		end;
	// нулевой — платёж майнера, он есть в самом блоке
	SetLength(txs, Max(High(stored.Txs), 0));
	for i:=0 to High(txs) do txs[i]:=stored.Txs[i+1].Tx;
	if (stored.Height>0) and (stored.Height<FChain.Tail.Height) and not FChain.Has(stored.Block.Hash) and (stored.Block.Previous=FChain.Store.BlockHash(stored.Height-1))
	then
		FChain.RollBack(stored.Height-1);
	case FChain.Take(stored.Block, txs) of
		vdOrphan:
			begin
				Finish('a block whose previous one is not known');
				Result:=False;
			end;
		vdRefused:
			begin
				Finish(FChain.Reason);
				Result:=False;
			end;
	else
		Inc(FTaken);
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzAdoption.TellProgress;
var
	time: UInt64;
begin
	time:=FChain.Clock();
	if time<FTold then FTold:=time;            // часы перевели назад
	if time<FTold+PROGRESS_PAUSE then Exit;
	Log(tnPlain, Format('%s blocks, %d%% of what is there, %d a second', [NumberToStr(FChain.Tail.Height), FChain.Store.Old.Position*100 div FChain.Store.Old.Limit, (FTaken-FToldAt) div (time-FTold)]));
	FTold:=time;
	FToldAt:=FTaken;
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
