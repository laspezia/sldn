//----------------------------------------------------------------------------------------------------------------------
// soldo.sync — разговор о цепочке: догнать остальных, разослать новое, помочь отставшим
//----------------------------------------------------------------------------------------------------------------------
// ДОГНАТЬ. Сосед назвал последний свой блок, а мы такого не знаем. Дальше:
//
//	мы		хеши нескольких своих блоков: последний, перед ним, потом всё реже — 4, 8, 16… и первый
//	он		находит среди них первый знакомый и присылает хеши всех своих блоков за ним, до десяти тысяч
//	мы		просим блоки, которых у нас нет, по 256 за раз
//	он		присылает
//
// Редеющий список — чтобы найти развилку, не пересылая миллионы хешей. Если мы на другой ветке, знакомым окажется блок до развилки, и сосед сам пришлёт
// всю свою ветку. Решать, переходить ли на неё, будет soldo.chain.
//
// Догоняем ОДНОГО соседа за раз, наугад из тех, у кого есть незнакомое. Качать у всех сразу быстрее не вышло бы: время уходит не на пересылку, а на
// суд. Зато порядок простой. Замолчал — простимся с ним и выберем другого.
//
// Блоки, пока ждут суда, лежат в очереди, и узел берёт их по одному (Work), между делом отвечая остальным: иначе на время погони он бы для всех пропал.
//
// НОВЫЙ БЛОК. Сосед прислал только что найденный блок. Продолжил нашу цепочку — передаём дальше всем, кроме приславшего. Так блок обходит сеть
// за секунды. Предыдущего не знаем — значит, отстали: догонять.
//
// ЦЕПОЧКА SLDD. Если узлу дали папку C++-узла, первым делом он берёт блоки оттуда (soldo.adopt), тоже по одному и между делом. Пока не взял, никого не догоняет: те же блоки пришли бы
// по сети второй раз.
//
// ЧЕСТНОСТЬ. Число блоков сосед называет сам. Поверить можно не всякому: больше, чем вышло бы вдвое быстрее положенного, их быть не может.
//----------------------------------------------------------------------------------------------------------------------
unit soldo.sync;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils,
	System.Generics.Collections,
	soldo.tone,
	soldo.hash,
	soldo.tx,
	soldo.block,
	soldo.chain,
	soldo.adopt,
	soldo.messages,
	soldo.neighbour;
//----------------------------------------------------------------------------------------------------------------------
type
	TzNeighbours = TObjectList<TzNeighbour>;
//----------------------------------------------------------------------------------------------------------------------
	TzSync = class
	private const
		HASHES_AT_ONCE = 10000;
		BLOCKS_AT_ONCE = 256;
		REQUESTS_AHEAD = 4;                // пока судим одну порцию, следующие уже едут
		BYTES_AHEAD = 64*1024*1024;        // но не больше, чем не жалко памяти
		FAR_BEHIND = 5000;                 // столько блоков — уже не хвост, а большая пачка: soldo.store, Hurry
		MAX_ASKED = 1000;                  // честный узел просит 256
		ADVICE_PAUSE = 600;
		ADVICE_OLD_PAUSE = 3600;
		FAR = 10;                          // отстать на столько — уже этап, а не обычное дело
		PROGRESS_PAUSE = 30;               // секунды между словами о том, сколько осталось
		MAX_ANSWER = 90*1000*1000;         // посылку больше сотни мегабайт сосед не примет
	private type
		TArrived = record
			Block: TzBlock;
			Txs: TArray<TzTx>;
			Size: Int64;
		end;
	private
		FChain: TzChain;
		FNeighbours: TzNeighbours;
		FPart: TzPartProc;
		FOnLog: TProc<string>;
		FAdoption: TzAdoption;             // берём блоки у sldd; nil — нечего или уже взяли
		// Погоня
		FLeader: TzNeighbour;              // кого догоняем; nil — никого
		FIsChainAsked: Boolean;            // ждём хешей
		FNeeded: TArray<TzHash>;           // чьих блоков у нас нет
		FNeededAt: Integer;                // отсюда ещё не просили
		FReached: UInt32;                  // до какой высоты известны его хеши
		FAsked: TQueue<TArray<TzHash>>;    // порции, которых ждём; приходят в том же порядке
		FArrived: TQueue<TArrived>;        // пришли, но ещё не судили
		FArrivedSize: Int64;
		FStartedFrom: UInt32;              // сколько блоков было у нас в начале погони
		FAdvised: UInt64;                  // когда последний раз объясняли про другую ветку, секунды
		FAdvisedOld: UInt64;               //	и про старую программу
		FTold: UInt64;                     // когда последний раз говорили, сколько осталось, секунды
		FToldAt: UInt32;                   //	и сколько блоков тогда было
		procedure Log(_Tone: TzTone; const _Topic, _Text: string);
		function SparseChain: TArray<TzHash>;
		class function ReadBlock(const _Bytes: TzBlockBytes; out _Block: TzBlock; out _Txs: TArray<TzTx>): Boolean; static;
		procedure AskChain;
		procedure AskMore;
		procedure TellProgress;
		procedure StopChase;
		procedure OnRefused(_From: TzNeighbour);
		procedure Relay(const _New: TzNewBlock; _Except: TzNeighbour);
	public
		// Погоня прибавила блоков, а остальным соседям об этом ещё не сказано
		HasNews: Boolean;
		// Догнали этого соседа
		OnCaughtUp: TProc<TzNeighbour>;
		constructor Create(_Chain: TzChain; _Neighbours: TzNeighbours; const _Part: TzPartProc; const _OnLog: TProc<string>);
		destructor Destroy; override;
		// Конец нашей цепочки — для визитки
		function Tip: TzTip;
		// Сколько блоков в сети, по словам соседей и по нашим
		function CountInNetwork: UInt32;
		// Мог ли сосед столько насчитать
		function IsCountPossible(_Count: UInt32): Boolean;
		// Посылки соседа
		procedure TakeNewBlock(_From: TzNeighbour; const _Data: TBytes);
		procedure TakeChain(_From: TzNeighbour; const _Data: TBytes);
		procedure TakeBlocks(_From: TzNeighbour; const _Data: TBytes);
		procedure AnswerChain(_From: TzNeighbour; const _Data: TBytes);
		procedure AnswerBlocks(_From: TzNeighbour; const _Data: TBytes);
		// Наш собственный блок — всем
		procedure Publish(const _Block: TzBlock; const _Txs: TArray<TzTx>);
		// Если никого не догоняем, посмотреть, не пора ли
		procedure Look;
		// Осудить один из пришедших блоков. False — судить нечего
		function Work: Boolean;
		// Соседа больше нет
		procedure Forget(_Neighbour: TzNeighbour);
		// Одно и то же — всем соседям, кроме одного
		procedure Tell(_Command: UInt32; const _Data: TBytes; _Except: TzNeighbour);
		property Leader: TzNeighbour read FLeader;
		function IsAdopting: Boolean;
		// Цепочка ещё растёт рывком: своей или чужой новости к ней не приложить
		function IsBusy: Boolean;
		function IsFarBehind: Boolean;
		// Ждём ли мы ответа от того, кого догоняем
		function IsWaiting: Boolean;
	end;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
uses
	soldo.params,
	soldo.money,
	soldo.bytes,
	soldo.chainfile;
//----------------------------------------------------------------------------------------------------------------------
constructor TzSync.Create(_Chain: TzChain; _Neighbours: TzNeighbours; const _Part: TzPartProc; const _OnLog: TProc<string>);
begin
	inherited Create;
	FChain:=_Chain;
	FNeighbours:=_Neighbours;
	FPart:=_Part;
	FOnLog:=_OnLog;
	FAsked:=TQueue<TArray<TzHash>>.Create;
	FArrived:=TQueue<TArrived>.Create;
	if FChain.Store.IsOldWaiting then FAdoption:=TzAdoption.Create(FChain, _OnLog);
end;
//----------------------------------------------------------------------------------------------------------------------
destructor TzSync.Destroy;
begin
	FAdoption.Free;
	FArrived.Free;
	FAsked.Free;
	inherited;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzSync.Log(_Tone: TzTone; const _Topic, _Text: string);
begin
	if Assigned(FOnLog) then FOnLog(Told(_Tone, _Topic, _Text));
end;
//----------------------------------------------------------------------------------------------------------------------
function TzSync.IsAdopting: Boolean;
begin
	Result:=FAdoption<>nil;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzSync.IsBusy: Boolean;
begin
	Result:=IsAdopting or (FLeader<>nil);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzSync.IsFarBehind: Boolean;
begin
	Result:=(FLeader<>nil) and (FLeader.Tip.Count>UInt64(FChain.Tail.Height)+FAR);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzSync.Tip: TzTip;
begin
	Result.Count:=FChain.Tail.Height;
	Result.Top:=FChain.Tail.Hash;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzSync.CountInNetwork: UInt32;
var
	n: TzNeighbour;
begin
	Result:=FChain.Tail.Height;
	for n in FNeighbours do
		if n.IsIntroduced and not n.IsGone and (n.Tip.Count>Result) then Result:=n.Tip.Count;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzSync.IsCountPossible(_Count: UInt32): Boolean;
var
	age: UInt64;
begin
	age:=0;
	if FChain.Clock()>FIRST_BLOCK_TIME then age:=FChain.Clock()-FIRST_BLOCK_TIME;
	Result:=(_Count>0) and ((_Count<=2*age div BLOCK_SECONDS) or (_Count<=UInt64(FChain.Tail.Height)+1000000));
end;
//----------------------------------------------------------------------------------------------------------------------
class function TzSync.ReadBlock(const _Bytes: TzBlockBytes; out _Block: TzBlock; out _Txs: TArray<TzTx>): Boolean;
var
	r: TzReader;
	i: Integer;
begin
	try
		r:=TzReader.Create(_Bytes.Block);
		_Block.Read(r);
		if not r.IsEnd then Exit(False);
		SetLength(_Txs, Length(_Bytes.Txs));
		for i:=0 to High(_Txs) do
			begin
				r:=TzReader.Create(_Bytes.Txs[i]);
				_Txs[i].Read(r);
				if not r.IsEnd then Exit(False);
			end;
		Result:=True;
	except
		on EzBroken do Result:=False;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// ДОГНАТЬ
//----------------------------------------------------------------------------------------------------------------------
// Свои блоки от конца к началу, всё реже, и первый — всегда
function TzSync.SparseChain: TArray<TzHash>;
var
	step, count: UInt64;
begin
	Result:=nil;
	count:=FChain.Tail.Height;
	step:=1;
	while step<=count do
		begin
			Result:=Result+[FChain.Store.BlockHash(UInt32(count-step))];
			step:=step*2;
		end;
	if Result[High(Result)]<>GenesisHash then Result:=Result+[GenesisHash];
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzSync.Look;
var
	n: TzNeighbour;
	ahead: TArray<TzNeighbour>;
	tone: TzTone;
begin
	if IsAdopting
	then
		begin
			FAdoption.TellProgress;
			Exit;
		end;
	if FLeader<>nil
	then
		begin
			TellProgress;
			Exit;
		end;
	ahead:=nil;
	for n in FNeighbours do
		if n.IsIntroduced and not n.IsGone and not FChain.Has(n.Tip.Top) then ahead:=ahead+[n];
	if ahead=nil then Exit;
	// Наугад, а не у кого длиннее: самый длинный мог и соврать, и мы выбирали бы его снова и снова
	FLeader:=ahead[Random(Length(ahead))];
	FStartedFrom:=FChain.Tail.Height;
	FTold:=FChain.Clock();
	FToldAt:=FStartedFrom;
	if FLeader.Tip.Count>UInt64(FChain.Tail.Height)+FAR_BEHIND then FChain.Store.Hurry(True);
	// блок-другой — обычное дело: кто-то нашёл его раньше, чем рассказали нам
	tone:=tnQuiet;
	if IsFarBehind then tone:=tnStep;
	Log(tone, 'sync', Format('%s has blocks we do not know: %s there, %s here', [FLeader.ToString, NumberToStr(FLeader.Tip.Count), NumberToStr(FChain.Tail.Height)]));
	AskChain;
end;
//----------------------------------------------------------------------------------------------------------------------
// Новому узлу догонять часы, и всё это время человеку должно быть видно, что он не завис
procedure TzSync.TellProgress;
var
	time, all: UInt64;
	height: UInt32;
begin
	time:=FChain.Clock();
	if time<FTold then FTold:=time;            // часы перевели назад
	if time<FTold+PROGRESS_PAUSE then Exit;
	height:=FChain.Tail.Height;
	all:=FLeader.Tip.Count;
	if all<height then all:=height;
	// На чужой ветке блоков не прибавляется, пока она не придёт вся: высоту сравнивать не с чем
	Log(tnPlain, 'sync', Format('%s of %s blocks, %d%%, %d a second', [NumberToStr(height), NumberToStr(all), UInt64(height)*100 div all, (Int64(height)-FToldAt) div Int64(time-FTold)]));
	FTold:=time;
	FToldAt:=height;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzSync.AskChain;

var
	ask: TzAskChain;
begin
	ask.Hashes:=SparseChain;
	FIsChainAsked:=True;
	FLeader.Tell(MSG_ASK_CHAIN, ask.Write);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzSync.TakeChain(_From: TzNeighbour; const _Data: TBytes);
var
	part: TzChainPart;
	hash: TzHash;
	count: Integer;
begin
	if (_From<>FLeader) or not FIsChainAsked then Exit;    // об этом никто не просил
	part:=TzChainPart.Read(_Data);
	FIsChainAsked:=False;
	// Первый из хешей — общий блок: мы же сами его и назвали
	if part.Hashes=nil
	then
		begin
			FPart(_From, 'it has nothing to tell about its chain', paQuiet);
			Exit;
		end;
	if not FChain.Has(part.Hashes[0])
	then
		begin
			FPart(_From, 'its chain begins with an unknown block', paQuiet);
			Exit;
		end;
	if (Length(part.Hashes)>HASHES_AT_ONCE) or not IsCountPossible(part.Count) or (UInt64(part.Start)+UInt64(Length(part.Hashes))-1>part.Count)
	then
		begin
			FPart(_From, 'its chain does not fit its own numbers', paWrong);
			Exit;
		end;

	_From.Tip.Count:=part.Count;
	FReached:=part.Start+UInt32(Length(part.Hashes));
	// Это конец, и теперь мы знаем его точно, что бы сосед ни называл раньше
	if FReached>=part.Count then _From.Tip.Top:=part.Hashes[High(part.Hashes)];
	SetLength(FNeeded, Length(part.Hashes));
	FNeededAt:=0;
	count:=0;
	for hash in part.Hashes do
		if not FChain.Has(hash)
		then
			begin
				FNeeded[count]:=hash;
				Inc(count);
			end;
	SetLength(FNeeded, count);
	if (FNeeded=nil) and (FReached<part.Count)
	then
		begin
			// Обещает больше, а называет то, что мы знаем. Спросить ещё раз — получить то же самое, и так без конца
			FPart(_From, 'it promises blocks and does not name them', paQuiet);
			Exit;
		end;
	AskMore;
end;
//----------------------------------------------------------------------------------------------------------------------
// Попросить ещё блоков, если есть что и куда. Просить больше нечего и ждать нечего — погоня кончена
procedure TzSync.AskMore;
var
	leader: TzNeighbour;
	tone: TzTone;
	ask: TzAskBlocks;
	hash: TzHash;
begin
	if (FLeader=nil) or FIsChainAsked then Exit;
	while (FAsked.Count<REQUESTS_AHEAD) and (FNeededAt<Length(FNeeded)) and (FArrivedSize<BYTES_AHEAD) do
		begin
			ask:=Default(TzAskBlocks);
			while (FNeededAt<Length(FNeeded)) and (Length(ask.Blocks)<BLOCKS_AT_ONCE) do
				begin
					hash:=FNeeded[FNeededAt];
					Inc(FNeededAt);
					// пока ждали, блок мог прийти от другого
					if not FChain.Has(hash) then ask.Blocks:=ask.Blocks+[hash];
				end;
			if ask.Blocks=nil then Break;
			FAsked.Enqueue(ask.Blocks);
			FLeader.Tell(MSG_ASK_BLOCKS, ask.Write);
		end;
	if (FAsked.Count>0) or (FArrived.Count>0) or (FNeededAt<Length(FNeeded)) then Exit;

	if FReached<FLeader.Tip.Count then AskChain
	else
		begin
			leader:=FLeader;
			if FChain.Tail.Height>FStartedFrom+FAR then tone:=tnPlain else tone:=tnQuiet;
			Log(tone, 'sync', Format('Caught up with %s, %s blocks here', [leader.ToString, NumberToStr(FChain.Tail.Height)]));
			StopChase;
			if Assigned(OnCaughtUp) then OnCaughtUp(leader);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzSync.StopChase;
begin
	FLeader:=nil;
	FChain.Store.Hurry(False);
	if FChain.Tail.Height<>FStartedFrom then HasNews:=True;
	FIsChainAsked:=False;
	FNeeded:=nil;
	FNeededAt:=0;
	FReached:=0;
	FAsked.Clear;
	FArrived.Clear;
	FArrivedSize:=0;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzSync.TakeBlocks(_From: TzNeighbour; const _Data: TBytes);
var
	blocks: TzBlocks;
	asked: TArray<TzHash>;
	item: TArrived;
	i: Integer;
begin
	if (_From<>FLeader) or (FAsked.Count=0)
	then
		begin
			FPart(_From, 'it sent blocks nobody had asked for', paWrong);
			Exit;
		end;
	asked:=FAsked.Dequeue;
	blocks:=TzBlocks.Read(_Data);
	if not IsCountPossible(blocks.Count)
	then
		begin
			FPart(_From, Format('it cannot have %u blocks', [blocks.Count]), paWrong);
			Exit;
		end;
	if FReached>blocks.Count
	then
		begin
			FPart(_From, 'its chain has become shorter', paQuiet);     // перешёл на другую ветку; спросим заново
			Exit;
		end;
	_From.Tip.Count:=blocks.Count;
	if Length(blocks.Blocks)<>Length(asked)
	then
		begin
			FPart(_From, Format('it sent %d blocks of %d', [Length(blocks.Blocks), Length(asked)]), paQuiet);
			Exit;
		end;
	for i:=0 to High(asked) do
		begin
			// Блок — тот, что просили, и платежи при нём. Остальное решит суд
			if not ReadBlock(blocks.Blocks[i], item.Block, item.Txs) or (item.Block.Hash<>asked[i]) or (Length(item.Txs)<>Length(item.Block.TxHashes))
			then
				begin
					FPart(_From, 'it sent not the block we had asked for', paWrong);
					Exit;
				end;
			item.Size:=blocks.Blocks[i].Size;
			FArrived.Enqueue(item);
			Inc(FArrivedSize, item.Size);
		end;
	AskMore;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzSync.Work: Boolean;
var
	item: TArrived;
	from: TzNeighbour;
begin
	if IsAdopting
	then
		begin
			if not FAdoption.Step
			then
				begin
					FreeAndNil(FAdoption);
					HasNews:=True;
				end;
			Exit(True);
		end;
	Result:=FArrived.Count>0;
	if not Result then Exit;
	item:=FArrived.Dequeue;
	Dec(FArrivedSize, item.Size);
	from:=FLeader;
	case FChain.Take(item.Block, item.Txs) of
		vdRefused: OnRefused(from);
		vdOrphan: FPart(from, 'its blocks do not hold together', paQuiet);
	else
		AskMore;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// Блок негоден. Чаще всего виноват приславший, но не всегда: ветка, на которую поздно переходить, могла вырасти честно
procedure TzSync.OnRefused(_From: TzNeighbour);
begin
	if FChain.IsOfOldRules
	then
		begin
			// Их может быть много, и стучатся они без конца, а сказать хозяину довольно раз в час
			if FChain.Clock()>=FAdvisedOld+ADVICE_OLD_PAUSE
			then
				begin
					FAdvisedOld:=FChain.Clock();
					Log(tnWarning, 'peer', Format('%s is an old program: it goes on by the rules before the block %u. Its blocks and those of others like it are not taken. This node is all right, '
						+'that one has to be renewed', [_From.ToString, ForkHeight]));
				end;
			FPart(_From, 'it goes by the rules before the fork', paOldRules);
		end
	else if FChain.IsOtherBranch
	then
		begin
			// Длинное объяснение — раз в десять минут: соседей на той ветке может быть много
			if FChain.Clock()>=FAdvised+ADVICE_PAUSE
			then
				begin
					FAdvised:=FChain.Clock();
					Log(tnWarning, 'peer', Format('%s is on another branch of the chain (%u blocks there, %u here), and the rules do not let us go over to it. If the others are there too, it is '
						+'this node that has gone astray: take off its last blocks with "rollback", and it will get the common chain', [_From.ToString, _From.Tip.Count, FChain.Tail.Height]));
				end;
			FPart(_From, FChain.Reason, paOtherBranch);
		end
	else
		FPart(_From, 'a wrong block: '+FChain.Reason, paWrong);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzSync.Forget(_Neighbour: TzNeighbour);
begin
	if _Neighbour=FLeader then StopChase;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzSync.IsWaiting: Boolean;
begin
	Result:=(FLeader<>nil) and (FArrived.Count=0) and (FIsChainAsked or (FAsked.Count>0));
end;
//----------------------------------------------------------------------------------------------------------------------
// НОВЫЙ БЛОК
//----------------------------------------------------------------------------------------------------------------------
procedure TzSync.TakeNewBlock(_From: TzNeighbour; const _Data: TBytes);
var
	new: TzNewBlock;
	block: TzBlock;
	txs: TArray<TzTx>;
begin
	new:=TzNewBlock.Read(_Data);
	if not IsCountPossible(new.Count)
	then
		begin
			FPart(_From, Format('it cannot have %u blocks', [new.Count]), paWrong);
			Exit;
		end;
	if not ReadBlock(new.Block, block, txs)
	then
		begin
			FPart(_From, 'a block that cannot be read', paWrong);
			Exit;
		end;
	_From.Tip.Count:=new.Count;
	_From.Tip.Top:=block.Hash;
	// Кого-то догоняем — пусть подождёт: предыдущего мы, скорее всего, ещё не знаем. Конец его цепочки записан, и Look до него дойдёт
	if IsBusy then Exit;
	case FChain.Take(block, txs) of
		vdAdded, vdSwitched:
			begin
				if txs=nil then Log(tnPlain, 'block', Format('%s from %s', [NumberToStr(FChain.Tail.Height-1), _From.ToString]))
				else Log(tnPlain, 'block', Format('%s from %s, payments: %d', [NumberToStr(FChain.Tail.Height-1), _From.ToString, Length(txs)]));
				Inc(new.Hop);
				Relay(new, _From);
			end;
		vdOrphan: Look;
		vdRefused: OnRefused(_From);
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzSync.Relay(const _New: TzNewBlock; _Except: TzNeighbour);
begin
	Tell(MSG_NEW_BLOCK, _New.Write, _Except);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzSync.Tell(_Command: UInt32; const _Data: TBytes; _Except: TzNeighbour);
var
	n: TzNeighbour;
begin
	for n in FNeighbours do
		if n.IsIntroduced and (n<>_Except) then n.Tell(_Command, _Data);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzSync.Publish(const _Block: TzBlock; const _Txs: TArray<TzTx>);
var
	new: TzNewBlock;
begin
	new.Block:=TzBlockBytes.Create(_Block, _Txs);
	new.Count:=FChain.Tail.Height;
	new.Hop:=0;
	Relay(new, nil);
end;
//----------------------------------------------------------------------------------------------------------------------
// ПОМОЧЬ ОТСТАВШИМ
//----------------------------------------------------------------------------------------------------------------------
procedure TzSync.AnswerChain(_From: TzNeighbour; const _Data: TBytes);
var
	ask: TzAskChain;
	part: TzChainPart;
	hash: TzHash;
	height: UInt32;
begin
	ask:=TzAskChain.Read(_Data);
	if ask.Hashes=nil
	then
		begin
			FPart(_From, 'it asks about a chain and names no blocks', paWrong);
			Exit;
		end;
	if ask.Hashes[High(ask.Hashes)]<>GenesisHash
	then
		begin
			FPart(_From, 'its first block is not ours', paQuiet);
			Exit;
		end;
	height:=0;
	for hash in ask.Hashes do
		if FChain.Store.FindBlock(hash, height) then Break;
	part.Start:=height;
	part.Count:=FChain.Tail.Height;
	part.Hashes:=FChain.Store.BlockHashes(height, HASHES_AT_ONCE);
	_From.Tell(MSG_CHAIN, part.Write);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzSync.AnswerBlocks(_From: TzNeighbour; const _Data: TBytes);
var
	ask: TzAskBlocks;
	answer: TzBlocks;
	hash: TzHash;
	height: UInt32;
	number, i: Integer;
	stored: TzStoredBlock;
	item: TzBlockBytes;
	txs: TArray<TzTx>;
	size: Int64;
begin
	ask:=TzAskBlocks.Read(_Data);
	if Length(ask.Blocks)+Length(ask.Txs)>MAX_ASKED
	then
		begin
			FPart(_From, 'it asks for too much at once', paWrong);
			Exit;
		end;
	answer:=Default(TzBlocks);
	answer.Count:=FChain.Tail.Height;
	size:=0;
	for hash in ask.Blocks do
		if FChain.Store.FindBlock(hash, height)
		then
			begin
				stored:=FChain.Store.ReadBlock(height);
				SetLength(txs, High(stored.Txs));
				for i:=0 to High(txs) do txs[i]:=stored.Txs[i+1].Tx;
				item:=TzBlockBytes.Create(stored.Block, txs);
				Inc(size, item.Size);
				if size>MAX_ANSWER
				then
					begin
						FPart(_From, 'its answer would be too big', paQuiet);
						Exit;
					end;
				answer.Blocks:=answer.Blocks+[item];
			end
		else answer.Missed:=answer.Missed+[hash];
	for hash in ask.Txs do
		if FChain.Store.FindPayment(hash, height, number)
		then
			begin
				stored:=FChain.Store.ReadBlock(height);
				answer.Txs:=answer.Txs+[TzBlockBytes.BytesOf(stored.Txs[number].Tx)];
			end
		else answer.Missed:=answer.Missed+[hash];
	_From.Tell(MSG_BLOCKS, answer.Write);
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
