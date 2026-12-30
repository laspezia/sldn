//----------------------------------------------------------------------------------------------------------------------
// soldo.walk — прогон: вся старая цепочка блок за блоком, чтобы проверить не её, а нас
//----------------------------------------------------------------------------------------------------------------------
// C++-узел, когда принимал блок, записал рядом всё, что насчитал: размер, работу, сумму монет, номера новых монет. Прогон отдаёт каждый блок судье (soldo.judge),
// будто тот пришёл впервые, и сравнивает насчитанное с записанным. Одна неверная формула — и не сойдутся миллионы блоков.
//
// При ошибке прогон не останавливается, а записывает её и идёт дальше по записанным числам: иначе одна ошибка потянула бы за собой все следующие.
//----------------------------------------------------------------------------------------------------------------------
unit soldo.walk;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils,
	soldo.hash,
	soldo.bytes,
	soldo.tx,
	soldo.chainfile,
	soldo.coins.memory,
	soldo.tail,
	soldo.judge,
	soldo.report;
//----------------------------------------------------------------------------------------------------------------------
type
	TzWalk = class
	private
		FReport: TzReport;
		FBook: TzMemoryBook;
		FJudge: TzJudge;
		FTail: TzTail;
		FTxCount, FFees: UInt64;
		FStored: TzStoredBlock;
		FWriter: TzWriter;
		procedure Broken(const _Text: string; const _Detail: string = '');
		function Read(_Data: Pointer; _Size: NativeInt): Boolean;
		procedure Compare(const _Facts: TzFacts);
	public
		constructor Create(_Report: TzReport);
		destructor Destroy; override;
		// следующий по высоте блок, байты как на диске
		procedure Take(_Data: Pointer; _Size: NativeInt);
		// у него — какие подписи и работу проверять
		property Judge: TzJudge read FJudge;
		property Tail: TzTail read FTail;
		property TxCount: UInt64 read FTxCount;
		property Fees: UInt64 read FFees;
		property Book: TzMemoryBook read FBook;
	end;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
{$O+}
{$Q-}
//----------------------------------------------------------------------------------------------------------------------
uses
	soldo.money;
//----------------------------------------------------------------------------------------------------------------------
constructor TzWalk.Create(_Report: TzReport);
begin
	inherited Create;
	FReport:=_Report;
	FBook:=TzMemoryBook.Create;
	FTail.Clear;
	FJudge:=TzJudge.Create(FBook,
		procedure(const _Text, _Detail: string)
		begin
			Broken(_Text, _Detail);
		end,
		procedure(const _Text, _Detail: string)
		begin
			FReport.Add(FTail.Height, fkNoted, _Text, _Detail);
		end);
	// медленное — только по просьбе
	FJudge.RingStep:=0;
	FJudge.WorkStep:=0;
end;
//----------------------------------------------------------------------------------------------------------------------
destructor TzWalk.Destroy;
begin
	FJudge.Free;
	FBook.Free;
	inherited;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzWalk.Broken(const _Text, _Detail: string);
begin
	FReport.Add(FTail.Height, fkBroken, _Text, _Detail);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzWalk.Take(_Data: Pointer; _Size: NativeInt);
var
	facts: TzFacts;
	txs: TArray<TzTx>;
	i: Integer;
begin
	if not Read(_Data, _Size)
	then
		begin
			Inc(FTail.Height);
			Exit;
		end;
	if FStored.Txs<>nil then SetLength(txs, High(FStored.Txs));
	for i:=0 to High(txs) do txs[i]:=FStored.Txs[i+1].Tx;
	facts:=FJudge.Judge(FTail, FStored.Block, txs);
	Compare(facts);
	Inc(FTxCount, Length(FStored.Txs));
	Inc(FFees, facts.Fees);
	FTail.Push(facts.Hash, FStored.Block.Time, FStored.Size, FStored.Work, FStored.Generated);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzWalk.Read(_Data: Pointer; _Size: NativeInt): Boolean;
var
	r: TzReader;
begin
	Result:=False;
	r:=TzReader.Create(_Data, _Size);
	try
		FStored.Read(r);
	except
		on e: EzBroken do
			begin
				Broken('the block cannot be read', e.Message);
				Exit;
			end;
	end;
	// Хеши берут от того, что мы написали бы сами. Поэтому записать блок надо ровно теми же байтами
	FWriter.Clear;
	FStored.Write(FWriter);
	if not r.IsEnd or not FWriter.IsSame(_Data, _Size) then Broken('the block is written back differently');
	Result:=True;
end;
//----------------------------------------------------------------------------------------------------------------------
// Насчитали мы — записал C++-узел
procedure TzWalk.Compare(const _Facts: TzFacts);
var
	i, k: Integer;
begin
	if FStored.Height<>FTail.Height then Broken('another height is stored', UIntToStr(FStored.Height));
	if FStored.Size<>_Facts.Size then Broken('another size is stored', Format('%u, not %u', [FStored.Size, _Facts.Size]));
	if FStored.Work<>_Facts.Work then Broken('another difficulty', Format('%u, not %u', [FStored.Work-FTail.Work, _Facts.Difficulty]));
	if FStored.Generated<>_Facts.Generated
	then
		Broken('another sum of all coins is stored', MoneyToStr(FStored.Generated)+', not '+MoneyToStr(_Facts.Generated));

	// платёж майнера C++-узел хранит дважды: в самом блоке и рядом, вместе с остальными
	if (FStored.Txs=nil) or (FStored.Txs[0].Tx.Hash<>FStored.Block.Miner.Hash)
	then
		Broken('the stored transaction of the miner is not the one in the block');
	for i:=0 to High(FStored.Txs) do
		begin
			if (i>High(_Facts.Numbers)) or (Length(FStored.Txs[i].Numbers)<>Length(_Facts.Numbers[i]))
			then
				begin
					Broken('a wrong number of stored coin numbers');
					Break;
				end;
			for k:=0 to High(FStored.Txs[i].Numbers) do
				if FStored.Txs[i].Numbers[k]<>_Facts.Numbers[i][k]
				then
					Broken('another number of a coin is stored', Format('%u, not %u', [FStored.Txs[i].Numbers[k], _Facts.Numbers[i][k]]));
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
