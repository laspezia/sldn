//----------------------------------------------------------------------------------------------------------------------
// soldo.pool — очередь: платежи, которые ещё ни в одном блоке
//----------------------------------------------------------------------------------------------------------------------
// Человек нажал «отправить» — платёж пошёл от узла к узлу, но деньги ещё не переведены. Переведёт их блок, а до него платёж ждёт здесь, в памяти каждого узла.
// Очередь у каждого узла своя, и согласия о ней нет: правила сети о ней молчат. Это просто черновик следующего блока.
//
// КТО ГОДЕН. Платёж судят так же, как судили бы в блоке (soldo.judge), и строже там, где блоку прощают: нужна комиссия, хвост не длиннее 16 КБ, в кольце нет повторов.
// Два платежа с одной и той же монетой в очередь не встанут: в блок попал бы только один. Верен тот, что пришёл первым.
//
// БЕЗ КОМИССИИ можно двум видам. Один собирает мелочь: не меньше двенадцати монет в несколько крупных, и сети от него польза. Другой сам назвал час, когда его пора забыть,
// — так ходят короткие сообщения; в блок он не попадает.
//
// МЕСТО. Прислать платежей можно сколько угодно, поэтому очередь не длиннее десяти тысяч и 64 МБ. Полна — новый вытеснит только тех, кто платит за байт меньше.
// Через четыре часа платёж забывают. Комиссия за это не берётся: монеты остались у хозяина.
//
// ЕСЛИ ВЕТКА СМЕНИЛАСЬ, платежи снятых блоков возвращаются сюда (Keep): их обещали людям, и пропасть они не должны. То же с платежами веток, которые пока проигрывают.
//
// ПРОВЕРЯТЬ ПОДПИСИ каждый раз заново дорого, а спрашивают об одном платеже часто. Поэтому запомнено, при каком последнем блоке он был признан годным. Пока этот блок
// в цепочке, монеты колец на месте и подписи верны; спросить надо только одно — не потратили ли их тем временем.
//----------------------------------------------------------------------------------------------------------------------
unit soldo.pool;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils,
	System.Generics.Collections,
	soldo.hash,
	soldo.tx,
	soldo.coins,
	soldo.chain;
//----------------------------------------------------------------------------------------------------------------------
type
	TzOffer = (
		ofTaken,                           // встал в очередь
		ofKnown,                           // уже здесь или уже в блоке
		ofForgotten,                       // недавно забыт: соседи о нём ещё помнят, а нам он больше не нужен
		ofNoRoom,                          // мест нет, а платит он не лучше других
		ofCheap,                           // комиссии нет или мала
		ofWrong                            // негоден, почему — Reason
	);
//----------------------------------------------------------------------------------------------------------------------
	TzWaiting = class
	public
		Hash: TzHash;
		Tx: TzTx;
		Size: NativeInt;
		Fee: UInt64;
		Lifetime: UInt64;                  // сам просил забыть его в этот час; ноль — не просил
		Received: UInt64;                  // когда пришёл, секунды с 1970 года
		IsFromBlock: Boolean;              // был в блоке, и спрос с него меньше
		GoodAt: TzHash;                    // последний блок, при котором платёж был годен
		BadAt: TzHash;                     // и при котором — нет
	end;
//----------------------------------------------------------------------------------------------------------------------
	TzPool = class
	public const
		LIVES = 4*60*60;
		LIVES_FROM_BLOCK = 8*60*60;
		REMEMBERS = 7*LIVES;               // сколько помнить забытое
		COUNT_LIMIT = 10000;
		BYTES_LIMIT = 64*1024*1024;
		LEAST_FEE = 1;
		GATHER_SIZE = 1048576*30 div 100;  // собирающий мелочь: не больше
		GATHER_INPUTS = 12;                //	не меньше стольких монет
		GATHER_RATIO = 4;                  //	и вчетверо меньше, чем было
	private
		FChain: TzChain;
		FItems: TObjectDictionary<TzHash, TzWaiting>;
		FSpent: TDictionary<TzHash, Integer>;          // образ ключа — сколько платежей очереди его тратят
		FForgotten: TDictionary<TzHash, UInt64>;       // и когда забыт
		FBytes: Int64;
		FCountLimit: Integer;
		FBytesLimit: Int64;
		FReason: string;
		class function SpentOf(const _Tx: TzTx): TArray<TzHash>; static;
		class function LifetimeOf(const _Tx: TzTx): UInt64; static;
		class function IsBetter(_A, _B: TzWaiting): Boolean; static;
		function Refuse(const _Reason: string; _Offer: TzOffer = ofWrong): TzOffer;
		function MakeRoom(_New: TzWaiting): Boolean;
		procedure Insert(_Item: TzWaiting);
		function HasSpent(const _Tx: TzTx): Boolean;
		function IsSpentInChain(const _Tx: TzTx): Boolean;
		function IsReady(_Item: TzWaiting): Boolean;
		function SortedByProfit: TArray<TzWaiting>;
	public
		constructor Create(_Chain: TzChain);
		destructor Destroy; override;
		// Платёж от кошелька или соседа
		function Offer(const _Tx: TzTx): TzOffer;
		// Платёж из блока, который не в цепочке: был и снят или лежит в ветке
		procedure Keep(const _Tx: TzTx);
		// Попал в блок
		procedure Remove(const _Hash: TzHash);
		// Забыть старое и потраченное. Раз в минуту
		procedure Clean;
		function Find(const _Hash: TzHash; out _Item: TzWaiting): Boolean;
		// Годные прямо сейчас: их показывают кошелькам и предлагают соседям
		function Ready: TArray<TzWaiting>;
		function All: TArray<TzWaiting>;
		// Что положить в следующий блок: лучшие за байт. _Median — середина размеров последних блоков, _Limit — сколько всего может быть в блоке
		function Choose(_Median, _Limit: UInt64): TArray<TzWaiting>;
		procedure Save(const _FileName: string);
		procedure Load(const _FileName: string);
		function Count: Integer;
		property Bytes: Int64 read FBytes;
		// сколько вмещает; меньше делают только проверки
		property CountLimit: Integer read FCountLimit write FCountLimit;
		property BytesLimit: Int64 read FBytesLimit write FBytesLimit;
		property Reason: string read FReason;
	end;
//----------------------------------------------------------------------------------------------------------------------
// Собирает ли платёж мелочь: много монет в несколько, и выходы — ровно цифры суммы
function IsGathering(const _Tx: TzTx; _Size: NativeInt): Boolean;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
uses
	System.IOUtils,
	System.Generics.Defaults,
	soldo.params,
	soldo.bytes,
	soldo.extra,
	soldo.wide,
	soldo.money,
	soldo.rules;
//----------------------------------------------------------------------------------------------------------------------
const
	FILE_VERSION = 1;
//----------------------------------------------------------------------------------------------------------------------
function IsGathering(const _Tx: TzTx; _Size: NativeInt): Boolean;
var
	i: Integer;
	sum: UInt64;
	outputs, digits: TArray<UInt64>;
begin
	Result:=False;
	if (_Size>TzPool.GATHER_SIZE) or (Length(_Tx.Inputs)<TzPool.GATHER_INPUTS) or (Length(_Tx.Inputs)<Length(_Tx.Outputs)*TzPool.GATHER_RATIO) then Exit;
	sum:=0;
	for i:=0 to High(_Tx.Inputs) do
		begin
			if _Tx.Inputs[i].Amount<DUST then Exit;
			Inc(sum, _Tx.Inputs[i].Amount);
		end;
	digits:=DigitsOfAmount(sum);
	TArray.Sort<UInt64>(digits);
	SetLength(outputs, Length(_Tx.Outputs));
	for i:=0 to High(outputs) do outputs[i]:=_Tx.Outputs[i].Amount;
	// Порядок выходов тоже важен: от меньших к большим, как их кладёт кошелёк
	if Length(outputs)<>Length(digits) then Exit;
	for i:=0 to High(digits) do
		if digits[i]<>outputs[i] then Exit;
	Result:=True;
end;
//----------------------------------------------------------------------------------------------------------------------
constructor TzPool.Create(_Chain: TzChain);
begin
	inherited Create;
	FChain:=_Chain;
	FCountLimit:=COUNT_LIMIT;
	FBytesLimit:=BYTES_LIMIT;
	FItems:=TObjectDictionary<TzHash, TzWaiting>.Create([doOwnsValues]);
	FSpent:=TDictionary<TzHash, Integer>.Create;
	FForgotten:=TDictionary<TzHash, UInt64>.Create;
	FChain.OnTaken:=
		procedure(_Txs: TArray<TzTx>)
		var
			tx: TzTx;
		begin
			for tx in _Txs do Remove(tx.Hash);
		end;
	FChain.OnReturned:=
		procedure(_Txs: TArray<TzTx>)
		var
			tx: TzTx;
		begin
			for tx in _Txs do Keep(tx);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
destructor TzPool.Destroy;
begin
	FChain.OnTaken:=nil;
	FChain.OnReturned:=nil;
	FForgotten.Free;
	FSpent.Free;
	FItems.Free;
	inherited;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzPool.Count: Integer;
begin
	Result:=FItems.Count;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzPool.Refuse(const _Reason: string; _Offer: TzOffer): TzOffer;
begin
	FReason:=_Reason;
	Result:=_Offer;
end;
//----------------------------------------------------------------------------------------------------------------------
// Что платёж тратит. У обычной монеты это образ ключа; у общей образа нет, она названа прямо — суммой и номером
class function TzPool.SpentOf(const _Tx: TzTx): TArray<TzHash>;
var
	i: Integer;
begin
	SetLength(Result, Length(_Tx.Inputs));
	for i:=0 to High(Result) do
		if _Tx.Inputs[i].Kind=ikCoin then Result[i]:=_Tx.Inputs[i].KeyImage
		else
			begin
				Result[i]:=TzHash.Zero;
				Result[i].Words[0]:=_Tx.Inputs[i].Amount;
				Result[i].Words[1]:=_Tx.Inputs[i].Index;
				Result[i].Words[3]:=High(UInt64);
			end;
end;
//----------------------------------------------------------------------------------------------------------------------
class function TzPool.LifetimeOf(const _Tx: TzTx): UInt64;
var
	field: TzExtraField;
begin
	if TzExtra.Parse(_Tx.Extra).Find(ekLifetime, field) then Result:=field.Number else Result:=0;
end;
//----------------------------------------------------------------------------------------------------------------------
// Кто платит за байт больше; поровну — кто меньше; и тут поровну — кто раньше пришёл
class function TzPool.IsBetter(_A, _B: TzWaiting): Boolean;
var
	a, b: TzWide;
begin
	// a.Fee/a.Size > b.Fee/b.Size, но без деления: оно потеряло бы разницу
	a:=WideMul(_A.Fee, UInt64(_B.Size));
	b:=WideMul(_B.Fee, UInt64(_A.Size));
	if a.High<>b.High then Exit(a.High>b.High);
	if a.Low<>b.Low then Exit(a.Low>b.Low);
	if _A.Size<>_B.Size then Exit(_A.Size<_B.Size);
	Result:=_A.Received<_B.Received;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzPool.SortedByProfit: TArray<TzWaiting>;
begin
	Result:=FItems.Values.ToArray;
	TArray.Sort<TzWaiting>(Result, TComparer<TzWaiting>.Construct(
		function(const _A, _B: TzWaiting): Integer
		begin
			if IsBetter(_A, _B) then Result:=-1
			else if IsBetter(_B, _A) then Result:=1
			// совсем одинаковые: порядок любой, лишь бы всегда тот же
			else Result:=CompareStr(_A.Hash.ToHex, _B.Hash.ToHex);
		end));
end;
//----------------------------------------------------------------------------------------------------------------------
// ПРИЙТИ И УЙТИ
//----------------------------------------------------------------------------------------------------------------------
// Дешёвые проверки — раньше дорогих: кто хочет нас загрузить, пусть сперва сам потрудится
function TzPool.Offer(const _Tx: TzTx): TzOffer;
var
	item: TzWaiting;
	hash: TzHash;
	fault: string;
	fee, lifetime, time: UInt64;
	size: NativeInt;
	height: UInt32;
	number: Integer;
begin
	FReason:='';
	fault:=TxFault(_Tx);
	if fault<>'' then Exit(Refuse(fault));
	hash:=_Tx.Hash;
	if FItems.ContainsKey(hash) or FChain.Store.FindPayment(hash, height, number) then Exit(ofKnown);

	size:=_Tx.Size;
	fee:=_Tx.InputSum-_Tx.OutputSum;
	lifetime:=LifetimeOf(_Tx);
	time:=FChain.Clock();
	if lifetime<>0
	then
		begin
			if lifetime<=time then Exit(Refuse('its time to live has passed'));
			if lifetime-time>LIVES+FUTURE_SECONDS then Exit(Refuse('its time to live is too long'));
			if fee<>0 then Exit(Refuse('there is a fee and a time to live, it may have only one of them'));
		end
	else if (fee<LEAST_FEE) and not IsGathering(_Tx, size) then Exit(Refuse('there is no fee', ofCheap));
	if Length(_Tx.Extra)>BIG_EXTRA then Exit(Refuse('its extra is too big'));
	if UInt64(size)>=2*FChain.MedianSize-MINER_TX_RESERVE then Exit(Refuse('it is too big'));
	if HasRepeatInRing(_Tx) then Exit(Refuse('a ring names the same coin twice'));
	if HasSpent(_Tx) then Exit(Refuse('another payment that waits spends the same'));
	fault:=FChain.PaymentFault(_Tx, hash);
	if fault<>'' then Exit(Refuse(fault));

	if FForgotten.ContainsKey(hash) then Exit(ofForgotten);
	item:=TzWaiting.Create;
	item.Hash:=hash;
	item.Tx:=_Tx;
	item.Size:=size;
	item.Fee:=fee;
	item.Lifetime:=lifetime;
	item.Received:=time;
	item.GoodAt:=FChain.Tail.Hash;
	if not MakeRoom(item)
	then
		begin
			item.Free;
			Exit(ofNoRoom);
		end;
	Insert(item);
	Result:=ofTaken;
end;
//----------------------------------------------------------------------------------------------------------------------
// Судить его здесь не надо: судили или будут судить вместе с блоком. В новый блок он пойдёт, только если окажется годен
procedure TzPool.Keep(const _Tx: TzTx);
var
	item: TzWaiting;
	hash: TzHash;
	height: UInt32;
	number: Integer;
begin
	hash:=_Tx.Hash;
	// платёж из ветки может быть и в нашей цепочке: тогда ему ждать нечего
	if FItems.ContainsKey(hash) or FChain.Store.FindPayment(hash, height, number) then Exit;
	item:=TzWaiting.Create;
	item.Hash:=hash;
	item.Tx:=_Tx;
	item.Size:=_Tx.Size;
	item.Fee:=_Tx.InputSum-_Tx.OutputSum;
	item.Lifetime:=LifetimeOf(_Tx);
	item.Received:=FChain.Clock();
	item.IsFromBlock:=True;
	Insert(item);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzPool.Insert(_Item: TzWaiting);
var
	image: TzHash;
	users: Integer;
begin
	FItems.Add(_Item.Hash, _Item);
	Inc(FBytes, _Item.Size);
	for image in SpentOf(_Item.Tx) do
		begin
			// у платежей из разных веток монета может быть одна и та же
			if not FSpent.TryGetValue(image, users) then users:=0;
			FSpent.AddOrSetValue(image, users+1);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzPool.Remove(const _Hash: TzHash);
var
	item: TzWaiting;
	image: TzHash;
begin
	if not FItems.TryGetValue(_Hash, item) then Exit;
	Dec(FBytes, item.Size);
	for image in SpentOf(item.Tx) do
		if FSpent[image]=1 then FSpent.Remove(image) else FSpent[image]:=FSpent[image]-1;
	FItems.Remove(_Hash);
end;
//----------------------------------------------------------------------------------------------------------------------
// Освободить место, но только ради лучшего: иначе поток самых дешёвых вытеснил бы всех остальных
function TzPool.MakeRoom(_New: TzWaiting): Boolean;
var
	items: TArray<TzWaiting>;
	victims: TArray<TzHash>;
	hash: TzHash;
	i, count: Integer;
	bytes: Int64;
	//------------------------------------------------------------------------------------------------------------------
	function Fits: Boolean;
	begin
		Result:=(count<FCountLimit) and (bytes+_New.Size<=FBytesLimit);
	end;
	//------------------------------------------------------------------------------------------------------------------
begin
	count:=FItems.Count;
	bytes:=FBytes;
	if Fits then Exit(True);
	victims:=nil;
	items:=SortedByProfit;
	for i:=High(items) downto 0 do
		begin
			if Fits then Break;
			if items[i].IsFromBlock then Continue;
			if not IsBetter(_New, items[i]) then Exit(False);
			victims:=victims+[items[i].Hash];
			Dec(count);
			Dec(bytes, items[i].Size);
		end;
	Result:=Fits;
	if Result then
		for hash in victims do Remove(hash);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzPool.Clean;
var
	item: TzWaiting;
	time, limit: UInt64;
	pair: TPair<TzHash, UInt64>;
	isOld: Boolean;
begin
	time:=FChain.Clock();
	for pair in FForgotten.ToArray do
		if time>pair.Value+REMEMBERS then FForgotten.Remove(pair.Key);
	for item in FItems.Values.ToArray do
		begin
			limit:=LIVES;
			if item.IsFromBlock then limit:=LIVES_FROM_BLOCK;
			isOld:=(time>item.Received+limit) or (item.Lifetime<>0) and (item.Lifetime<=time);
			// Монеты могли уйти с другим платежом, который попал в блок
			if not isOld and (item.IsFromBlock or not IsSpentInChain(item.Tx)) then Continue;
			if isOld then FForgotten.AddOrSetValue(item.Hash, time);
			Remove(item.Hash);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
// ВОПРОСЫ
//----------------------------------------------------------------------------------------------------------------------
function TzPool.HasSpent(const _Tx: TzTx): Boolean;
var
	image: TzHash;
begin
	for image in SpentOf(_Tx) do
		if FSpent.ContainsKey(image) then Exit(True);
	Result:=False;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzPool.IsSpentInChain(const _Tx: TzTx): Boolean;
var
	i: Integer;
	coin: TzSharedCoin;
begin
	for i:=0 to High(_Tx.Inputs) do
		if _Tx.Inputs[i].Kind=ikCoin
		then
			begin
				if FChain.Store.Book.IsSpent(_Tx.Inputs[i].KeyImage) then Exit(True);
			end
		else if FChain.Store.Book.FindShared(_Tx.Inputs[i].Amount, _Tx.Inputs[i].Index, coin) and coin.IsSpent then Exit(True);
	Result:=False;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzPool.IsReady(_Item: TzWaiting): Boolean;
var
	height: UInt32;
begin
	if not _Item.GoodAt.IsZero and FChain.Store.FindBlock(_Item.GoodAt, height) then Exit(not IsSpentInChain(_Item.Tx));
	if _Item.BadAt=FChain.Tail.Hash then Exit(False);
	Result:=FChain.PaymentFault(_Item.Tx, _Item.Hash)='';
	if Result then _Item.GoodAt:=FChain.Tail.Hash
	else
		begin
			_Item.GoodAt:=TzHash.Zero;
			_Item.BadAt:=FChain.Tail.Hash;
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzPool.Find(const _Hash: TzHash; out _Item: TzWaiting): Boolean;
begin
	Result:=FItems.TryGetValue(_Hash, _Item);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzPool.All: TArray<TzWaiting>;
begin
	Result:=SortedByProfit;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzPool.Ready: TArray<TzWaiting>;
var
	item: TzWaiting;
begin
	Result:=nil;
	for item in SortedByProfit do
		if IsReady(item) then Result:=Result+[item];
end;
//----------------------------------------------------------------------------------------------------------------------
// ДЛЯ НОВОГО БЛОКА
//----------------------------------------------------------------------------------------------------------------------
function TzPool.Choose(_Median, _Limit: UInt64): TArray<TzWaiting>;
var
	items: TArray<TzWaiting>;
	spent: TzHashSet;
	size, most: UInt64;
	i: Integer;
	//------------------------------------------------------------------------------------------------------------------
	procedure Try_(_Item: TzWaiting; _Most: UInt64);
	var
		image: TzHash;
	begin
		// у того, кто назвал свой час, он может наступить раньше блока
		if (_Item.Lifetime<>0) or (size+UInt64(_Item.Size)>_Most) or HasRepeatInRing(_Item.Tx) then Exit;
		for image in SpentOf(_Item.Tx) do
			if spent.Has(image) then Exit;
		if not IsReady(_Item) then Exit;
		for image in SpentOf(_Item.Tx) do spent.Add(image);
		Result:=Result+[_Item];
		Inc(size, _Item.Size);
	end;
	//------------------------------------------------------------------------------------------------------------------
begin
	Result:=nil;
	items:=SortedByProfit;
	// Блок может быть на четверть больше обычного: штраф за это меньше, чем комиссии
	most:=125*_Median div 100-MINER_TX_RESERVE;
	if most>_Limit then most:=_Limit;
	size:=0;
	spent:=TzHashSet.Create;
	try
		// Собирающим мелочь — своя доля блока: заплатить им нечем, а польза от них всем
		for i:=High(items) downto 0 do
			begin
				if items[i].Fee<>0 then Break;
				Try_(items[i], GATHER_SIZE);
			end;
		for i:=0 to High(items) do
			if items[i].Fee=0 then Try_(items[i], _Median) else Try_(items[i], most);
	finally
		spent.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// ФАЙЛ. Очередь переживает перезапуск: платёж, о котором хозяин уже забыл, не должен пропасть оттого, что узел выключили
//----------------------------------------------------------------------------------------------------------------------
procedure TzPool.Save(const _FileName: string);
var
	w: TzWriter;
	item: TzWaiting;
begin
	w.Clear;
	w.Num(FILE_VERSION);
	w.Num(UInt64(FItems.Count));
	for item in SortedByProfit do
		begin
			w.Num(item.Received);
			w.Tag(Ord(item.IsFromBlock));
			item.Tx.Write(w);
		end;
	TFile.WriteAllBytes(_FileName+'.new', w.ToBytes);
	if TFile.Exists(_FileName) then TFile.Delete(_FileName);
	TFile.Move(_FileName+'.new', _FileName);
end;
//----------------------------------------------------------------------------------------------------------------------
// Испорченный файл — не беда: о платежах расскажут соседи. Годны ли прочитанные, выяснится, когда о них спросят: цепочка с тех пор ушла вперёд
procedure TzPool.Load(const _FileName: string);
var
	r: TzReader;
	data: TBytes;
	i, count: Integer;
	received: UInt64;
	isFromBlock: Boolean;
	tx: TzTx;
	item: TzWaiting;
	hash: TzHash;
begin
	if not TFile.Exists(_FileName) then Exit;
	data:=TFile.ReadAllBytes(_FileName);
	try
		r:=TzReader.Create(data);
		if r.Num64<>FILE_VERSION then Exit;
		count:=r.Count;
		for i:=1 to count do
			begin
				received:=r.Num64;
				isFromBlock:=r.Tag<>0;
				tx:=Default(TzTx);
				tx.Read(r);
				hash:=tx.Hash;
				if TxFault(tx)<>'' then Continue;
				Keep(tx);
				if not FItems.TryGetValue(hash, item) then Continue;
				item.Received:=received;
				item.IsFromBlock:=isFromBlock;
			end;
	except
		on EzBroken do ;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
