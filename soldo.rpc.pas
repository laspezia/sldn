//----------------------------------------------------------------------------------------------------------------------
// soldo.rpc — ответы: чем узел полезен кошельку, майнеру и обозревателю
//----------------------------------------------------------------------------------------------------------------------
// Кошелёк цепочки не хранит. Он спрашивает у узла всё новое, сам ищет в нём свои монеты, а чтобы заплатить, просит у узла чужих монет для кольца и отдаёт готовый
// платёж. Ключей узел не видит ни разу: он не знает, чьи монеты кошелёк ищет, и не может потратить их.
//
// Вопрос приходит по HTTP: путь и тело. Здесь только ответы, без сети: сокеты и сам HTTP — в sldn.http. Вопросы двух видов, по тому, чем записаны.
//
//	/getblocks.bin и другие .bin	посылки (soldo.parcel), для кошелька: блоков много, и текст был бы вдвое длиннее
//	/getinfo, /json_rpc и другие	JSON, для людей и сайтов
//
// Имена полей — те же, что у C++-узла, вместе с разнобоем в больших буквах: программы, написанные для него, должны работать и с нашим. Проверяется это прямо: tools\net-test.ps1
// задаёт одни и те же вопросы обоим и сличает ответы.
//
// Всё выполняется в потоке узла. Поэтому каждый ответ ограничен: не больше тысячи блоков и восьми мегабайт за раз.
//----------------------------------------------------------------------------------------------------------------------
unit soldo.rpc;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils,
	System.Generics.Collections,
	soldo.hash,
	soldo.tx,
	soldo.block,
	soldo.address,
	soldo.chainfile,
	soldo.chain,
	soldo.pool,
	soldo.node,
	soldo.parcel,
	z.u.json;
//----------------------------------------------------------------------------------------------------------------------
type
	// Чего ответы сами не умеют: это дело программы
	TzRpcHost = class abstract
	public
		// False — уже идёт
		function StartMining(const _Address: TzAddress; _Threads: Integer): Boolean; virtual; abstract;
		procedure StopMining; virtual; abstract;
		// попросить программу закончиться; ответ при этом ещё уйдёт
		procedure StopAll; virtual; abstract;
		// Команда, какой её пишут с приглашения; ответ — то, что узел напечатал бы. Код выхода — как у программы
		function Command(const _Line: string; out _Text: string): Integer; virtual; abstract;
	end;
//----------------------------------------------------------------------------------------------------------------------
	TzRpcReply = record
		Code: Integer;                     // HTTP: 200, 404, 500
		IsJson: Boolean;
		Data: TBytes;
	end;
//----------------------------------------------------------------------------------------------------------------------
	TzRpc = class
	private const
		WALLET_BLOCKS = 1000;
		WALLET_BYTES = 8*1024*1024;
		WALLET_HASHES = 10000;
		MOST_AMOUNTS = 5000;
		MOST_COINS = 1000;
		MOST_COINS_AT_ONCE = 100000;       // каждую надо найти в базе. Кошельку и сотой доли много, а узлу это — уже секунд пять
	private type
		TBinary = function(_Ask: TzParcel; var _W: TzParcelWriter): string of object;      // возвращает status
		TJson = procedure(_Ask, _Answer: TzJson) of object;
		TMethod<T> = record
			Handler: T;
			IsAlways: Boolean;             // отвечаем, даже пока сами отстаём от сети
			class function Create(_Handler: T; _IsAlways: Boolean = False): TMethod<T>; static;
		end;
	private
		FNode: TzNode;
		FChain: TzChain;
		FHost: TzRpcHost;
		FIsPublic: Boolean;
		FBinary: TDictionary<string, TMethod<TBinary>>;
		FJson: TDictionary<string, TMethod<TJson>>;        // по пути
		FMethods: TDictionary<string, TMethod<TJson>>;     // по имени внутри /json_rpc
		function IsReady: Boolean;
		function AnswerRpc(const _Body: TBytes): TBytes;
		// где начинать отдавать кошельку
		function FindStart(const _Known: TArray<TzHash>; _Since: UInt64; out _Start, _Full: UInt32): Boolean;
		function SelectBlocks(_Ask: TzParcel; out _Since: UInt64; out _Start, _Full: UInt32; out _Hashes: TArray<TzHash>; out _Blocks: TArray<TzStoredBlock>): Boolean;
		function PoolChanges(_Ask: TzParcel; out _Added: TArray<TzWaiting>; out _Gone: TArray<TzHash>): Boolean;
		function FindTime(_Time: UInt64; _From: UInt32; out _Height: UInt32): Boolean;
		function FindTx(const _Hash: TzHash; out _Tx: TzTx; out _Stored: TzStoredBlock): Boolean;
		function GetBlock(const _Hash: string; out _IsBranch: Boolean; out _Id: TzHash): TzStoredBlock;
		function BlockAt(_Height: Int64): TzStoredBlock;
		function DifficultyAt(_Height: UInt32): UInt64;
		procedure PutHeader(_To: TzJson; const _Stored: TzStoredBlock; const _Id: TzHash; _IsBranch: Boolean);
		procedure PutShortBlock(_To: TzJson; const _Stored: TzStoredBlock);
		procedure PutShortTx(_To: TzJson; const _Tx: TzTx; _IsMiner: Boolean);
		//--- посылки
		function GetBlocks(_Ask: TzParcel; var _W: TzParcelWriter): string;
		function QueryBlocks(_Ask: TzParcel; var _W: TzParcelWriter): string;
		function QueryBlocksLite(_Ask: TzParcel; var _W: TzParcelWriter): string;
		function GetCoinNumbers(_Ask: TzParcel; var _W: TzParcelWriter): string;
		function GetRandomCoins(_Ask: TzParcel; var _W: TzParcelWriter): string;
		function GetPool(_Ask: TzParcel; var _W: TzParcelWriter): string;
		function GetPoolLite(_Ask: TzParcel; var _W: TzParcelWriter): string;
		//--- JSON по пути
		procedure GetInfo(_Ask, _Answer: TzJson);
		procedure GetHeight(_Ask, _Answer: TzJson);
		procedure GetTxs(_Ask, _Answer: TzJson);
		procedure SendTx(_Ask, _Answer: TzJson);
		procedure StartMining(_Ask, _Answer: TzJson);
		procedure StopMining(_Ask, _Answer: TzJson);
		procedure Command(_Ask, _Answer: TzJson);
		procedure StopNode(_Ask, _Answer: TzJson);
		//--- JSON по имени
		procedure GetBlockCount(_Ask, _Answer: TzJson);
		procedure GetBlockHash(_Ask, _Answer: TzJson);
		procedure GetTemplate(_Ask, _Answer: TzJson);
		procedure SubmitBlock(_Ask, _Answer: TzJson);
		procedure GetCurrencyId(_Ask, _Answer: TzJson);
		procedure GetLastHeader(_Ask, _Answer: TzJson);
		procedure GetHeaderByHash(_Ask, _Answer: TzJson);
		procedure GetHeaderByHeight(_Ask, _Answer: TzJson);
		procedure GetSettings(_Ask, _Answer: TzJson);
		procedure ListBlocks(_Ask, _Answer: TzJson);
		procedure ShowBlock(_Ask, _Answer: TzJson);
		procedure ShowTx(_Ask, _Answer: TzJson);
		procedure ShowPool(_Ask, _Answer: TzJson);
	public
		// _IsPublic — узел открыт для всех: добывать, а тем более выключить его чужой не может
		constructor Create(_Node: TzNode; _Host: TzRpcHost; _IsPublic: Boolean);
		destructor Destroy; override;
		function Answer(const _Path: string; const _Body: TBytes): TzRpcReply;
	end;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
uses
	System.Math,
	soldo.params,
	soldo.bytes,
	soldo.extra,
	soldo.tail,
	soldo.money,
	soldo.difficulty,
	soldo.rules,
	soldo.messages,
	soldo.neighbour,
	soldo.template,
	z.crypto.random;
//----------------------------------------------------------------------------------------------------------------------
const
	STATUS_OK = 'OK';
	STATUS_FAILED = 'Failed';
	STATUS_PUBLIC = 'Public mode activated, command forbidden';
	// Номера ошибок JSON-RPC: первые — из самого стандарта, остальные — C++-узла
	ERROR_PARSE = -32700;
	ERROR_REQUEST = -32600;
	ERROR_METHOD = -32601;
	ERROR_INSIDE = -32603;
	ERROR_PARAM = -1;
	ERROR_HEIGHT = -2;
	ERROR_RESERVE = -3;
	ERROR_ADDRESS = -4;
	ERROR_INTERNAL = -5;
	ERROR_BLOB = -6;
	ERROR_NOT_ACCEPTED = -7;
	ERROR_BUSY = -9;
//----------------------------------------------------------------------------------------------------------------------
type
	EzRpc = class(Exception)
	public
		Code: Integer;
		constructor Create(_Code: Integer; const _Text: string);
	end;
//----------------------------------------------------------------------------------------------------------------------
constructor EzRpc.Create(_Code: Integer; const _Text: string);
begin
	inherited Create(_Text);
	Code:=_Code;
end;
//----------------------------------------------------------------------------------------------------------------------
class function TzRpc.TMethod<T>.Create(_Handler: T; _IsAlways: Boolean): TMethod<T>;
begin
	Result.Handler:=_Handler;
	Result.IsAlways:=_IsAlways;
end;
//----------------------------------------------------------------------------------------------------------------------
constructor TzRpc.Create(_Node: TzNode; _Host: TzRpcHost; _IsPublic: Boolean);
	//------------------------------------------------------------------------------------------------------------------
	procedure Bin(const _Path: string; _Handler: TBinary);
	begin
		FBinary.Add(_Path, TMethod<TBinary>.Create(_Handler));
	end;
	//------------------------------------------------------------------------------------------------------------------
	procedure Path(const _Path: string; _Handler: TJson; _IsAlways: Boolean = False);
	begin
		FJson.Add(_Path, TMethod<TJson>.Create(_Handler, _IsAlways));
	end;
	//------------------------------------------------------------------------------------------------------------------
	procedure Method(const _Name: string; _Handler: TJson; _IsAlways: Boolean = False);
	begin
		FMethods.Add(_Name, TMethod<TJson>.Create(_Handler, _IsAlways));
	end;
	//------------------------------------------------------------------------------------------------------------------
begin
	inherited Create;
	FNode:=_Node;
	FChain:=_Node.Chain;
	FHost:=_Host;
	FIsPublic:=_IsPublic;
	FBinary:=TDictionary<string, TMethod<TBinary>>.Create;
	FJson:=TDictionary<string, TMethod<TJson>>.Create;
	FMethods:=TDictionary<string, TMethod<TJson>>.Create;

	Bin('/getblocks.bin', GetBlocks);
	Bin('/queryblocks.bin', QueryBlocks);
	Bin('/queryblockslite.bin', QueryBlocksLite);
	Bin('/get_o_indexes.bin', GetCoinNumbers);
	Bin('/getrandom_outs.bin', GetRandomCoins);
	Bin('/get_pool_changes.bin', GetPool);
	Bin('/get_pool_changes_lite.bin', GetPoolLite);

	Path('/getinfo', GetInfo, True);
	Path('/getheight', GetHeight, True);
	Path('/gettransactions', GetTxs);
	Path('/sendrawtransaction', SendTx);
	Path('/start_mining', StartMining);
	Path('/stop_mining', StopMining);
	Path('/stop_daemon', StopNode, True);

	Method('getblockcount', GetBlockCount, True);
	Method('getblockhash', GetBlockHash);
	Method('getblocktemplate', GetTemplate);
	Method('submitblock', SubmitBlock);
	Method('getcurrencyid', GetCurrencyId, True);
	Method('getlastblockheader', GetLastHeader);
	Method('getblockheaderbyhash', GetHeaderByHash);
	Method('getblockheaderbyheight', GetHeaderByHeight);
	Method('get_blockchain_settings', GetSettings, True);
	Method('blocks_list_json', ListBlocks);
	Method('block_json', ShowBlock);
	Method('transaction_json', ShowTx);
	Method('transactions_pool_json', ShowPool);
	Method('console', Command, True);          // у C++-узла такого нет: так с узлом говорит вторая копия программы
end;
//----------------------------------------------------------------------------------------------------------------------
destructor TzRpc.Destroy;
begin
	FMethods.Free;
	FJson.Free;
	FBinary.Free;
	inherited;
end;
//----------------------------------------------------------------------------------------------------------------------
// Пока узел отстаёт, баланс вышел бы неверным, и кошельку честнее отказать
function TzRpc.IsReady: Boolean;
begin
	Result:=IsTestNetwork or FNode.HasCaughtUp;
end;
//----------------------------------------------------------------------------------------------------------------------
// ВОПРОС И ОТВЕТ
//----------------------------------------------------------------------------------------------------------------------
function ToText(const _Data: TBytes): string;
begin
	try
		Result:=TEncoding.UTF8.GetString(_Data);
	except
		on EEncodingError do Result:='';
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzRpc.Answer(const _Path: string; const _Body: TBytes): TzRpcReply;
var
	binary: TMethod<TBinary>;
	json: TMethod<TJson>;
	parcel: TzParcel;
	ask, answer_: TzJson;
	w: TzParcelWriter;
	//------------------------------------------------------------------------------------------------------------------
	function Busy(_IsAlways: Boolean): Boolean;
	begin
		Result:=not _IsAlways and not IsReady;
		if not Result then Exit;
		Answer.Code:=500;
		Answer.Data:=TEncoding.UTF8.GetBytes('Core is busy');
	end;
	//------------------------------------------------------------------------------------------------------------------
begin
	Result:=Default(TzRpcReply);
	Result.Code:=200;
	if _Path='/json_rpc'
	then
		begin
			Result.IsJson:=True;
			Result.Data:=AnswerRpc(_Body);
			Exit;
		end;
	if FBinary.TryGetValue(_Path, binary)
	then
		begin
			if Busy(binary.IsAlways) then Exit;
			try
				parcel:=TzParcel.Read(_Body);
			except
				on EzBroken do Exit;           // не посылка: пустой ответ
			end;
			try
				w.Clear;
				try
					// Статус каждый ставит сам: у одних ответов он первый, у других последний
					binary.Handler(parcel, w);
				except
					on EzBroken do Exit;
				end;
				Result.Data:=w.ToBytes;
			finally
				parcel.Free;
			end;
			Exit;
		end;
	if FJson.TryGetValue(_Path, json)
	then
		begin
			if Busy(json.IsAlways) then Exit;
			Result.IsJson:=True;
			ask:=nil;
			answer_:=TzJson.Create(jkDict);
			try
				try
					ask:=TzJson.Parse(ToText(_Body));
				except
					on EzJson do Exit;
				end;
				if ask.Kind<>jkDict then Exit;
				json.Handler(ask, answer_);
				Result.Data:=answer_.Write;
			finally
				answer_.Free;
				ask.Free;
			end;
			Exit;
		end;
	Result.Code:=404;
	Result.Data:=TEncoding.UTF8.GetBytes('Requested url is not found'#10);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzRpc.AnswerRpc(const _Body: TBytes): TBytes;
var
	ask, answer_, result_, error, params, nothing, id: TzJson;
	method: TMethod<TJson>;
begin
	ask:=nil;
	nothing:=TzJson.Create(jkDict);
	answer_:=TzJson.Create(jkDict);
	try
		try
			try
				ask:=TzJson.Parse(ToText(_Body));
			except
				on EzJson do raise EzRpc.Create(ERROR_PARSE, 'Parse error');
			end;
			if (ask.Kind<>jkDict) or not ask.Has('method') then raise EzRpc.Create(ERROR_REQUEST, 'Invalid request');
			id:=ask.Find('id');
			if id<>nil then answer_.Put('id', id.Clone);
			if not FMethods.TryGetValue(ask.GetText('method'), method) then raise EzRpc.Create(ERROR_METHOD, 'Method not found');
			if not method.IsAlways and not IsReady then raise EzRpc.Create(ERROR_BUSY, 'Core is busy');
			params:=ask.Find('params');
			if params=nil then params:=nothing;
			result_:=TzJson.Create(jkDict);
			try
				method.Handler(params, result_);
			except
				result_.Free;
				raise;
			end;
			// у двух методов ответ — не словарь, а одно значение
			if result_.Has('') then answer_.Put('result', result_.Extract('')) else answer_.Put('result', result_.Clone);
			result_.Free;
		except
			on e: Exception do
				begin
					error:=TzJson.Create(jkDict);
					if e is EzRpc then error.PutInt('code', EzRpc(e).Code) else error.PutInt('code', ERROR_INSIDE);
					error.PutText('message', e.Message);
					answer_.Put('error', error);
				end;
		end;
		answer_.PutText('jsonrpc', '2.0');
		Result:=answer_.Write;
	finally
		answer_.Free;
		nothing.Free;
		ask.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// ДЛЯ КОШЕЛЬКА: БЛОКИ
//----------------------------------------------------------------------------------------------------------------------
function PaymentsOf(const _Stored: TzStoredBlock): TArray<TzTx>;
var
	i: Integer;
begin
	SetLength(Result, High(_Stored.Txs));
	for i:=0 to High(Result) do Result[i]:=_Stored.Txs[i+1].Tx;
end;
//----------------------------------------------------------------------------------------------------------------------
// Первый блок не раньше этого часа. Время блоков идёт не строго вверх, поэтому ищем с запасом в два часа
function TzRpc.FindTime(_Time: UInt64; _From: UInt32; out _Height: UInt32): Boolean;
var
	first, last, middle: UInt64;
begin
	if _Time>FUTURE_SECONDS then Dec(_Time, FUTURE_SECONDS) else _Time:=0;
	first:=_From;
	last:=FChain.Tail.Height;
	while first<last do
		begin
			middle:=first+(last-first) div 2;
			if FChain.Store.ReadBlock(UInt32(middle)).Block.Time<_Time then first:=middle+1 else last:=middle;
		end;
	_Height:=UInt32(first);
	Result:=first<FChain.Tail.Height;
end;
//----------------------------------------------------------------------------------------------------------------------
// _Start — последний общий с кошельком блок. До _Full кошельку хватит одних хешей: он моложе этих блоков, и его монет в них нет
function TzRpc.FindStart(const _Known: TArray<TzHash>; _Since: UInt64; out _Start, _Full: UInt32): Boolean;
var
	hash: TzHash;
begin
	Result:=(_Known<>nil) and (_Known[High(_Known)]=GenesisHash);
	if not Result then Exit;
	_Start:=0;
	for hash in _Known do
		if FChain.Store.FindBlock(hash, _Start) then Break;
	if FindTime(_Since, _Start, _Full) then Exit;
	_Full:=FChain.Tail.Height-1;
	if _Full<_Start then _Full:=_Start;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzRpc.GetBlocks(_Ask: TzParcel; var _W: TzParcelWriter): string;
var
	known: TArray<TzHash>;
	start, height: UInt32;
	items: TArray<TzParcelWriter>;
	stored: TzStoredBlock;
	hash: TzHash;
begin
	Result:=STATUS_FAILED;
	known:=_Ask.Hashes('block_ids');
	items:=nil;
	start:=0;
	height:=0;
	if (known<>nil) and (known[High(known)]=GenesisHash)
	then
		begin
			Result:=STATUS_OK;
			for hash in known do
				if FChain.Store.FindBlock(hash, start) then Break;
			for height:=start to start+WALLET_BLOCKS-1 do
				begin
					if height>=FChain.Tail.Height then Break;
					stored:=FChain.Store.ReadBlock(height);
					SetLength(items, Length(items)+1);
					TzBlockBytes.Create(stored.Block, PaymentsOf(stored)).Write(items[High(items)]);
				end;
			height:=FChain.Tail.Height;
		end;
	_W.Sections('blocks', items);
	_W.Num64('start_height', start);
	_W.Num64('current_height', height);
	_W.Bytes('status', BytesOf(Result));
end;
//----------------------------------------------------------------------------------------------------------------------
// Платёж без подписей, полями. Кошельку подписи не нужны: их проверил узел, а искать он будет по выходам
procedure WritePrefix(var _W: TzParcelWriter; const _Tx: TzTx);
const
	TAG_MINED: Byte = $FF;
	TAG_COIN: Byte = 2;
	TAG_SHARED: Byte = 3;
var
	items: TArray<TzParcelWriter>;
	value: TzParcelWriter;
	i, k: Integer;
	keys: TArray<TBytes>;
	target: TzParcelWriter;
begin
	_W.Clear;
	_W.Num8('version', _Tx.Version);
	_W.Num64('unlock_time', _Tx.Unlock);
	SetLength(items, Length(_Tx.Inputs));
	for i:=0 to High(items) do
		begin
			items[i].Clear;
			value.Clear;
			case _Tx.Inputs[i].Kind of
				ikMined:
					begin
						items[i].Raw('type', @TAG_MINED, 1);
						value.Num32('height', _Tx.Inputs[i].Height);
					end;
				ikCoin:
					begin
						items[i].Raw('type', @TAG_COIN, 1);
						value.Num64('amount', _Tx.Inputs[i].Amount);
						value.Nums32('key_offsets', _Tx.Inputs[i].Steps);
						value.Hash('k_image', _Tx.Inputs[i].KeyImage);
					end;
				ikShared:
					begin
						items[i].Raw('type', @TAG_SHARED, 1);
						value.Num64('amount', _Tx.Inputs[i].Amount);
						value.Num8('signatures', _Tx.Inputs[i].Signers);
						value.Num32('outputIndex', _Tx.Inputs[i].Index);
						value.Num32('term', _Tx.Inputs[i].Term);
					end;
			end;
			items[i].Section('value', value);
		end;
	_W.Sections('vin', items);
	items:=nil;
	SetLength(items, Length(_Tx.Outputs));
	for i:=0 to High(items) do
		begin
			items[i].Clear;
			items[i].Num64('amount', _Tx.Outputs[i].Amount);
			target.Clear;
			value.Clear;
			if _Tx.Outputs[i].Kind=okCoin
			then
				begin
					target.Raw('type', @TAG_COIN, 1);
					value.Hash('key', _Tx.Outputs[i].Key);
				end
			else
				begin
					target.Raw('type', @TAG_SHARED, 1);
					SetLength(keys, Length(_Tx.Outputs[i].Keys));
					for k:=0 to High(keys) do
						begin
							SetLength(keys[k], SizeOf(TzHash));
							Move(_Tx.Outputs[i].Keys[k], keys[k][0], SizeOf(TzHash));
						end;
					value.List('keys', keys);
					value.Num8('required_signatures', _Tx.Outputs[i].Needed);
					value.Num32('term', _Tx.Outputs[i].Term);
				end;
			target.Section('data', value);
			items[i].Section('target', target);
		end;
	_W.Sections('vout', items);
	_W.Raw('extra', Pointer(_Tx.Extra), Length(_Tx.Extra));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure WriteNamed(var _W: TzParcelWriter; const _Tx: TzTx; const _Hash: TzHash);
var
	prefix: TzParcelWriter;
begin
	_W.Clear;
	_W.Hash('txHash', _Hash);
	WritePrefix(prefix, _Tx);
	_W.Section('txPrefix', prefix);
end;
//----------------------------------------------------------------------------------------------------------------------
// Комиссия, как её показывает C++-узел: не меньше единицы, даже если её нет; у платежа майнера — ноль
function FeeOf(const _Tx: TzTx; _IsMiner: Boolean): UInt64;
begin
	Result:=0;
	if _IsMiner then Exit;
	Result:=TzPool.LEAST_FEE;
	if _Tx.InputSum>_Tx.OutputSum then Result:=_Tx.InputSum-_Tx.OutputSum;
end;
//----------------------------------------------------------------------------------------------------------------------
// Два следующих вопроса похожи: сперва хеши того, что было до кошелька, потом блоки. Полный ответ отдаёт платежи байтами, короткий — полями и без подписей
function TzRpc.SelectBlocks(_Ask: TzParcel; out _Since: UInt64; out _Start, _Full: UInt32; out _Hashes: TArray<TzHash>; out _Blocks: TArray<TzStoredBlock>): Boolean;
var
	height, count: UInt32;
	bytes: Int64;
begin
	_Hashes:=nil;
	_Blocks:=nil;
	_Since:=_Ask.Num('timestamp');
	Result:=FindStart(_Ask.Hashes('block_ids'), _Since, _Start, _Full);
	if not Result
	then
		begin
			_Start:=0;
			_Full:=0;
			Exit;
		end;
	if _Full>_Start then _Hashes:=FChain.Store.BlockHashes(_Start, Min(WALLET_HASHES, Integer(_Full-_Start)));
	count:=UInt32(Min(WALLET_BLOCKS, WALLET_HASHES-Length(_Hashes)));
	bytes:=0;
	height:=_Full;
	while (height<FChain.Tail.Height) and (height<_Full+count) and (bytes<WALLET_BYTES) do
		begin
			_Blocks:=_Blocks+[FChain.Store.ReadBlock(height)];
			// блок старше кошелька: пойдёт один хеш
			if _Blocks[High(_Blocks)].Block.Time>=_Since then Inc(bytes, Int64(_Blocks[High(_Blocks)].Size));
			Inc(height);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzRpc.QueryBlocks(_Ask: TzParcel; var _W: TzParcelWriter): string;
var
	start, full: UInt32;
	since: UInt64;
	hashes: TArray<TzHash>;
	blocks: TArray<TzStoredBlock>;
	items: TArray<TzParcelWriter>;
	bytes: TzBlockBytes;
	i, k: Integer;
begin
	if SelectBlocks(_Ask, since, start, full, hashes, blocks) then Result:=STATUS_OK else Result:='Failed to perform query';
	SetLength(items, Length(hashes)+Length(blocks));
	for i:=0 to High(items) do
		begin
			items[i].Clear;
			k:=i-Length(hashes);
			bytes:=Default(TzBlockBytes);
			if k<0 then items[i].Hash('block_id', hashes[i])
			else
				begin
					items[i].Hash('block_id', blocks[k].Block.Hash);
					if blocks[k].Block.Time>=since then bytes:=TzBlockBytes.Create(blocks[k].Block, PaymentsOf(blocks[k]));
				end;
			items[i].Bytes('block', bytes.Block);
			items[i].List('txs', bytes.Txs);
		end;
	_W.Bytes('status', BytesOf(Result));
	_W.Num64('start_height', start);
	if Result=STATUS_OK then _W.Num64('current_height', FChain.Tail.Height) else _W.Num64('current_height', 0);
	_W.Num64('full_offset', full);
	_W.Sections('items', items);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzRpc.QueryBlocksLite(_Ask: TzParcel; var _W: TzParcelWriter): string;
var
	start, full: UInt32;
	since: UInt64;
	hashes: TArray<TzHash>;
	blocks: TArray<TzStoredBlock>;
	items, txs: TArray<TzParcelWriter>;
	i, k, n: Integer;
	bytes: TBytes;
begin
	if SelectBlocks(_Ask, since, start, full, hashes, blocks) then Result:=STATUS_OK else Result:='Failed to perform query';
	SetLength(items, Length(hashes)+Length(blocks));
	for i:=0 to High(items) do
		begin
			items[i].Clear;
			k:=i-Length(hashes);
			bytes:=nil;
			txs:=nil;
			if k<0 then items[i].Hash('blockId', hashes[i])
			else
				begin
					items[i].Hash('blockId', blocks[k].Block.Hash);
					if blocks[k].Block.Time>=since
					then
						begin
							bytes:=TzBlockBytes.Create(blocks[k].Block, nil).Block;
							SetLength(txs, High(blocks[k].Txs));
							for n:=0 to High(txs) do WriteNamed(txs[n], blocks[k].Txs[n+1].Tx, blocks[k].Block.TxHashes[n]);
						end;
				end;
			items[i].Bytes('block', bytes);
			items[i].Sections('txPrefixes', txs);
		end;
	_W.Bytes('status', BytesOf(Result));
	_W.Num64('startHeight', start);
	if Result=STATUS_OK then _W.Num64('currentHeight', FChain.Tail.Height) else _W.Num64('currentHeight', 0);
	_W.Num64('fullOffset', full);
	_W.Sections('items', items);
end;
//----------------------------------------------------------------------------------------------------------------------
// ДЛЯ КОШЕЛЬКА: МОНЕТЫ
//----------------------------------------------------------------------------------------------------------------------
// Номера монет платежа. Кошелёк нашёл свою монету, а чтобы потратить её, должен назвать по номеру
function TzRpc.GetCoinNumbers(_Ask: TzParcel; var _W: TzParcelWriter): string;
var
	height: UInt32;
	index, i: Integer;
	numbers: TArray<UInt32>;
	wide: TArray<UInt64>;
begin
	numbers:=nil;
	if FChain.Store.FindPayment(_Ask.Hash('txid'), height, index) then numbers:=FChain.Store.ReadBlock(height).Txs[index].Numbers;
	if numbers=nil then Result:=STATUS_FAILED else Result:=STATUS_OK;
	SetLength(wide, Length(numbers));
	for i:=0 to High(numbers) do wide[i]:=numbers[i];
	_W.Nums64('o_indexes', wide);
	_W.Bytes('status', BytesOf(Result));
end;
//----------------------------------------------------------------------------------------------------------------------
// Чужие монеты для кольца, наугад. Самых свежих не даём: сменится ветка — и платёж с такой монетой станет негоден.
//
// Кошелёк просит с запасом и сразу для всех своих монет, а какая из них настоящая, узел не знает
function TzRpc.GetRandomCoins(_Ask: TzParcel; var _W: TzParcelWriter): string;
type
	TCoin = packed record
		Number: UInt64;
		Key: TzHash;
	end;
var
	amounts: TArray<UInt64>;
	wanted, unlock: UInt64;
	items: TArray<TzParcelWriter>;
	coins: TArray<TCoin>;
	coin: TCoin;
	i: Integer;
	count, height, at, other, picked: UInt32;
	moved: TDictionary<UInt32, UInt32>;
	//------------------------------------------------------------------------------------------------------------------
	function Place(_Index: UInt32): UInt32;
	begin
		if not moved.TryGetValue(_Index, Result) then Result:=_Index;
	end;
	//------------------------------------------------------------------------------------------------------------------
begin
	amounts:=_Ask.Nums('amounts');
	wanted:=_Ask.Num('outs_count');
	items:=nil;
	Result:=STATUS_FAILED;
	if (Length(amounts)<=MOST_AMOUNTS) and (wanted<=MOST_COINS) and (UInt64(Length(amounts))*wanted<=MOST_COINS_AT_ONCE)
	then
		begin
			Result:=STATUS_OK;
			SetLength(items, Length(amounts));
		end;
	for i:=0 to High(items) do
		begin
			count:=FChain.Store.Book.CountCoins(amounts[i]);
			while (count>0) and FChain.Store.Book.FindHeight(amounts[i], count-1, height) and (UInt64(height)+MaturityAt(height)>FChain.Tail.Height) do Dec(count);
			coins:=nil;
			// Тасуем колоду, но вытаскиваем лишь столько карт, сколько надо: запомнены только сдвинутые
			moved:=TDictionary<UInt32, UInt32>.Create;
			try
				at:=0;
				while (at<count) and (UInt64(Length(coins))<wanted) do
					begin
						other:=at+zRandomBelow(count-at);
						picked:=Place(other);
						moved.AddOrSetValue(other, Place(at));
						Inc(at);
						coin.Number:=picked;
						if FChain.Store.Book.FindCoin(amounts[i], picked, coin.Key, unlock) and IsUnlocked(unlock, FChain.Tail.Height, FChain.Clock()) then coins:=coins+[coin];
					end;
			finally
				moved.Free;
			end;
			items[i].Clear;
			items[i].Num64('amount', amounts[i]);
			items[i].Raw('outs', Pointer(coins), Length(coins)*SizeOf(TCoin));
		end;
	_W.Sections('outs', items);
	_W.Bytes('status', BytesOf(Result));
end;
//----------------------------------------------------------------------------------------------------------------------
// ДЛЯ КОШЕЛЬКА: ОЧЕРЕДЬ
//----------------------------------------------------------------------------------------------------------------------
// Что в очереди нового и чего в ней больше нет, считая от того, что кошелёк уже видел
function TzRpc.PoolChanges(_Ask: TzParcel; out _Added: TArray<TzWaiting>; out _Gone: TArray<TzHash>): Boolean;
var
	known, ready: TzHashSet;
	hash: TzHash;
	item: TzWaiting;
begin
	_Added:=nil;
	_Gone:=nil;
	known:=TzHashSet.Create;
	ready:=TzHashSet.Create;
	try
		for hash in _Ask.Hashes('knownTxsIds') do known.Add(hash);
		for item in FNode.Pool.Ready do
			begin
				ready.Add(item.Hash);
				if not known.Has(item.Hash) then _Added:=_Added+[item];
			end;
		for hash in _Ask.Hashes('knownTxsIds') do
			if not ready.Has(hash) then _Gone:=_Gone+[hash];
	finally
		ready.Free;
		known.Free;
	end;
	// последний блок у кошелька тот же, что у нас? Нет — пусть сперва спросит блоки
	Result:=_Ask.Hash('tailBlockId')=FChain.Tail.Hash;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzRpc.GetPool(_Ask: TzParcel; var _W: TzParcelWriter): string;
var
	added: TArray<TzWaiting>;
	gone: TArray<TzHash>;
	txs: TArray<TBytes>;
	item: TzWaiting;
begin
	Result:=STATUS_OK;
	_W.Bool('isTailBlockActual', PoolChanges(_Ask, added, gone));
	txs:=nil;
	for item in added do txs:=txs+[TzBlockBytes.BytesOf(item.Tx)];
	_W.List('addedTxs', txs);
	_W.Hashes('deletedTxsIds', gone);
	_W.Bytes('status', BytesOf(Result));
end;
//----------------------------------------------------------------------------------------------------------------------
function TzRpc.GetPoolLite(_Ask: TzParcel; var _W: TzParcelWriter): string;
var
	added: TArray<TzWaiting>;
	gone: TArray<TzHash>;
	items: TArray<TzParcelWriter>;
	i: Integer;
begin
	Result:=STATUS_OK;
	_W.Bool('isTailBlockActual', PoolChanges(_Ask, added, gone));
	SetLength(items, Length(added));
	for i:=0 to High(items) do WriteNamed(items[i], added[i].Tx, added[i].Hash);
	_W.Sections('addedTxs', items);
	_W.Hashes('deletedTxsIds', gone);
	_W.Bytes('status', BytesOf(Result));
end;
//----------------------------------------------------------------------------------------------------------------------
// JSON: О САМОМ УЗЛЕ
//----------------------------------------------------------------------------------------------------------------------
procedure TzRpc.GetInfo(_Ask, _Answer: TzJson);
var
	n: TzNeighbour;
	guests, own: Integer;
begin
	guests:=0;
	own:=0;
	for n in FNode.Neighbours do
		if n.IsIntroduced and not n.IsGone then
			if n.IsGuest then Inc(guests) else Inc(own);
	_Answer.PutText('status', STATUS_OK);
	_Answer.PutInt('height', FChain.Tail.Height);
	_Answer.PutInt('difficulty', Int64(FChain.NextWork));
	// без платежей майнеров: их ровно по одному на блок
	_Answer.PutInt('tx_count', Int64(FChain.Store.TxCountAt(FChain.Tail.Height-1))-FChain.Tail.Height);
	_Answer.PutInt('tx_pool_size', FNode.Pool.Count);
	_Answer.PutInt('alt_blocks_count', FChain.BranchCount);
	_Answer.PutInt('outgoing_connections_count', own);
	_Answer.PutInt('incoming_connections_count', guests);
	_Answer.PutInt('white_peerlist_size', Length(FNode.Book.Known));
	_Answer.PutInt('grey_peerlist_size', Length(FNode.Book.Heard));
	_Answer.PutInt('last_known_block_index', Int64(FNode.Sync.CountInNetwork)-1);
	// вкладов у Soldo нет, но старые кошельки о них спрашивают
	_Answer.PutInt('full_deposit_amount', 0);
	_Answer.PutInt('full_deposit_interest', 0);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzRpc.GetHeight(_Ask, _Answer: TzJson);
begin
	_Answer.PutInt('height', FChain.Tail.Height);
	_Answer.PutText('status', STATUS_OK);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzRpc.GetBlockCount(_Ask, _Answer: TzJson);
begin
	_Answer.PutInt('count', FChain.Tail.Height);
	_Answer.PutText('status', STATUS_OK);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzRpc.GetCurrencyId(_Ask, _Answer: TzJson);
begin
	_Answer.PutText('currency_id_blob', GenesisHash.ToHex);
end;
//----------------------------------------------------------------------------------------------------------------------
// Паспорт монеты для обозревателей цепочки. Половина полей досталась от других монет, в них нули
procedure TzRpc.GetSettings(_Ask, _Answer: TzJson);
var
	coin, core: TzJson;
	text: string;
begin
	coin:=_Answer.Dict('base_coin');
	coin.PutText('name', 'soldo');
	coin.PutText('git', 'https://github.com/laspezia/sld.git');
	core:=_Answer.Dict('core');
	core.List('SEED_NODES');
	core.PutInt('DIFFICULTY_TARGET', BlockSeconds(FChain.Tail.Height));
	core.PutInt('EXPECTED_NUMBER_OF_BLOCKS_PER_DAY', 24*60*60 div BlockSeconds(FChain.Tail.Height));
	core.PutInt('CRYPTONOTE_DISPLAY_DECIMAL_POINT', 6);
	core.PutText('MONEY_SUPPLY', UIntToStr(High(UInt64)));
	core.PutInt('DEFAULT_DUST_THRESHOLD', DUST);
	core.PutInt('MINIMUM_FEE', TzPool.LEAST_FEE);
	core.PutInt('CRYPTONOTE_MINED_MONEY_UNLOCK_WINDOW', MaturityAt(FChain.Tail.Height));
	core.PutInt('CRYPTONOTE_PUBLIC_ADDRESS_BASE58_PREFIX', ADDRESS_PREFIX);
	core.PutInt('MAX_BLOCK_SIZE_INITIAL', MAX_BLOCK_START);
	core.PutInt('P2P_DEFAULT_PORT', FNode.Setup.Port);
	core.PutInt('RPC_DEFAULT_PORT', FNode.Setup.Port+1);
	core.PutText('GENESIS_COINBASE_TX_HEX', GENESIS_TX);
	for text in ['EMISSION_SPEED_FACTOR', 'MIN_MIXIN', 'MANDATORY_MIXIN_BLOCK_VERSION', 'MIXIN_START_HEIGHT', 'MANDATORY_TRANSACTION', 'TAIL_EMISSION_REWARD',
		'CRYPTONOTE_COIN_VERSION'] do core.PutInt(text, 0);
	for text in ['GENESIS_BLOCK_REWARD', 'CRYPTONOTE_NETWORK', 'CRYPTONOTE_NAME'] do core.PutText(text, '');
	core.List('CHECKPOINTS');
	_Answer.List('extensions');
	_Answer.PutText('status', STATUS_OK);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzRpc.StopNode(_Ask, _Answer: TzJson);
begin
	if FIsPublic then _Answer.PutText('status', STATUS_PUBLIC)
	else
		begin
			FHost.StopAll;
			_Answer.PutText('status', STATUS_OK);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
// JSON: ПЛАТЕЖИ
//----------------------------------------------------------------------------------------------------------------------
// Из цепочки или из очереди. _Stored — блок, где он лежит; Height = 0 и пустые Txs — блока ещё нет
function TzRpc.FindTx(const _Hash: TzHash; out _Tx: TzTx; out _Stored: TzStoredBlock): Boolean;
var
	height: UInt32;
	index: Integer;
	item: TzWaiting;
begin
	_Stored:=Default(TzStoredBlock);
	Result:=FChain.Store.FindPayment(_Hash, height, index);
	if Result
	then
		begin
			_Stored:=FChain.Store.ReadBlock(height);
			_Tx:=_Stored.Txs[index].Tx;
			Exit;
		end;
	Result:=FNode.Pool.Find(_Hash, item);
	if Result then _Tx:=item.Tx;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzRpc.GetTxs(_Ask, _Answer: TzJson);
var
	wanted, found, missed: TzJson;
	i: Integer;
	hash: TzHash;
	hashes: TArray<TzHash>;
	tx: TzTx;
	stored: TzStoredBlock;
begin
	found:=_Answer.List('txs_as_hex');
	missed:=_Answer.List('missed_tx');
	wanted:=_Ask.Find('txs_hashes');
	hashes:=nil;
	if (wanted<>nil) and (wanted.Kind=jkList) then
		for i:=0 to wanted.Count-1 do
			begin
				if not TzHash.TryFromHex(wanted[i].AsText, hash)
				then
					begin
						_Answer.PutText('status', 'Failed to parse hex representation of transaction hash');
						Exit;
					end;
				hashes:=hashes+[hash];
			end;
	for hash in hashes do
		if FindTx(hash, tx, stored) then found.Add(TzJson.CreateText(BytesToHex(TzBlockBytes.BytesOf(tx))))
		else missed.Add(TzJson.CreateText(hash.ToHex));
	_Answer.PutText('status', STATUS_OK);
end;
//----------------------------------------------------------------------------------------------------------------------
// Кошелёк отдаёт готовый платёж: он уже подписан, и узел ничего в нём изменить не может — только принять и разослать
procedure TzRpc.SendTx(_Ask, _Answer: TzJson);
var
	data: TBytes;
	tx: TzTx;
	r: TzReader;
	offer: TzOffer;
begin
	offer:=ofWrong;
	tx:=Default(TzTx);
	if TryHexToBytes(_Ask.GetText('tx_as_hex'), data)
	then
		try
			r:=TzReader.Create(data);
			tx.Read(r);
			if r.IsEnd then offer:=FNode.Send(tx);
		except
			on EzBroken do ;                   // не прочёлся — негоден
		end;
	case offer of
		ofTaken: _Answer.PutText('status', STATUS_OK);
		ofCheap, ofWrong: _Answer.PutText('status', STATUS_FAILED);
	else
		_Answer.PutText('status', 'Not relayed');
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzRpc.PutShortTx(_To: TzJson; const _Tx: TzTx; _IsMiner: Boolean);
begin
	_To.PutText('hash', _Tx.Hash.ToHex);
	_To.PutInt('fee', Int64(FeeOf(_Tx, _IsMiner)));
	_To.PutInt('amount_out', Int64(_Tx.OutputSum));
	_To.PutInt('size', _Tx.Size);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzRpc.ShowPool(_Ask, _Answer: TzJson);
var
	list: TzJson;
	item: TzWaiting;
	one: TzJson;
begin
	list:=_Answer.List('transactions');
	for item in FNode.Pool.All do
		begin
			one:=TzJson.Create(jkDict);
			PutShortTx(one, item.Tx, False);
			list.Add(one);
		end;
	_Answer.PutText('status', STATUS_OK);
end;
//----------------------------------------------------------------------------------------------------------------------
// Платёж целиком, полями
procedure PutTx(_To: TzJson; const _Tx: TzTx);
const
	TAGS: array[TzInputKind] of string = ('ff', '02', '03');
var
	list, item, value, numbers, target: TzJson;
	i, k: Integer;
begin
	_To.PutInt('version', _Tx.Version);
	_To.PutInt('unlock_time', Int64(_Tx.Unlock));
	list:=_To.List('vin');
	for i:=0 to High(_Tx.Inputs) do
		begin
			item:=TzJson.Create(jkDict);
			list.Add(item);
			item.PutText('type', TAGS[_Tx.Inputs[i].Kind]);
			value:=item.Dict('value');
			if _Tx.Inputs[i].Kind=ikMined
			then
				begin
					value.PutInt('height', _Tx.Inputs[i].Height);
					Continue;
				end;
			value.PutInt('amount', Int64(_Tx.Inputs[i].Amount));
			if _Tx.Inputs[i].Kind=ikShared
			then
				begin
					value.PutInt('signatures', _Tx.Inputs[i].Signers);
					value.PutInt('outputIndex', _Tx.Inputs[i].Index);
					value.PutInt('term', _Tx.Inputs[i].Term);
					Continue;
				end;
			numbers:=value.List('key_offsets');
			for k:=0 to High(_Tx.Inputs[i].Steps) do numbers.Add(TzJson.CreateNumber(_Tx.Inputs[i].Steps[k]));
			value.PutText('k_image', _Tx.Inputs[i].KeyImage.ToHex);
		end;
	list:=_To.List('vout');
	for i:=0 to High(_Tx.Outputs) do
		begin
			item:=TzJson.Create(jkDict);
			list.Add(item);
			item.PutInt('amount', Int64(_Tx.Outputs[i].Amount));
			target:=item.Dict('target');
			if _Tx.Outputs[i].Kind=okCoin
			then
				begin
					target.PutText('type', '02');
					target.Dict('data').PutText('key', _Tx.Outputs[i].Key.ToHex);
					Continue;
				end;
			target.PutText('type', '03');
			value:=target.Dict('data');
			numbers:=value.List('keys');
			for k:=0 to High(_Tx.Outputs[i].Keys) do numbers.Add(TzJson.CreateText(_Tx.Outputs[i].Keys[k].ToHex));
			value.PutInt('required_signatures', _Tx.Outputs[i].Needed);
			value.PutInt('term', _Tx.Outputs[i].Term);
		end;
	_To.PutText('extra', BytesToHex(_Tx.Extra));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzRpc.ShowTx(_Ask, _Answer: TzJson);
var
	hash, paymentId: TzHash;
	tx: TzTx;
	stored: TzStoredBlock;
	details, block: TzJson;
	i, ring: Integer;
	isMiner: Boolean;
begin
	if not TzHash.TryFromHex(_Ask.GetText('hash'), hash)
	then
		raise EzRpc.Create(ERROR_PARAM, 'Failed to parse hex representation of transaction hash. Hex = '+_Ask.GetText('hash')+'.');
	if not FindTx(hash, tx, stored) then raise EzRpc.Create(ERROR_PARAM, 'transaction wasn''t found. Hash = '+_Ask.GetText('hash')+'.');
	isMiner:=(tx.Inputs<>nil) and (tx.Inputs[0].Kind=ikMined);
	PutTx(_Answer.Dict('tx'), tx);
	details:=_Answer.Dict('txDetails');
	PutShortTx(details, tx, isMiner);
	ring:=0;
	for i:=0 to High(tx.Inputs) do
		if (tx.Inputs[i].Kind=ikCoin) and (Length(tx.Inputs[i].Steps)>ring) then ring:=Length(tx.Inputs[i].Steps);
	details.PutInt('mixin', ring);
	if TzExtra.Parse(tx.Extra).FindPaymentId(paymentId) then details.PutText('paymentId', paymentId.ToHex) else details.PutText('paymentId', '');
	block:=_Answer.Dict('block');
	if stored.Txs<>nil then PutShortBlock(block, stored)
	else
		begin
			// ещё ждёт: блока у него нет
			block.PutInt('timestamp', 0);
			block.PutInt('height', 0);
			block.PutInt('difficulty', 0);
			block.PutText('hash', '');
			block.PutInt('cumul_size', 0);
			block.PutInt('tx_count', 0);
		end;
	_Answer.PutText('status', STATUS_OK);
end;
//----------------------------------------------------------------------------------------------------------------------
// JSON: БЛОКИ
//----------------------------------------------------------------------------------------------------------------------
function TzRpc.DifficultyAt(_Height: UInt32): UInt64;
begin
	Result:=0;
	if _Height>=FChain.Tail.Height then Exit;
	Result:=FChain.Store.ReadBlock(_Height).Work;
	if _Height>0 then Dec(Result, FChain.Store.ReadBlock(_Height-1).Work);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzRpc.BlockAt(_Height: Int64): TzStoredBlock;
begin
	if (_Height<0) or (_Height>=FChain.Tail.Height)
	then
		raise EzRpc.Create(ERROR_HEIGHT, Format('To big height: %d, current blockchain height = %u', [_Height, FChain.Tail.Height]));
	Result:=FChain.Store.ReadBlock(UInt32(_Height));
end;
//----------------------------------------------------------------------------------------------------------------------
function TzRpc.GetBlock(const _Hash: string; out _IsBranch: Boolean; out _Id: TzHash): TzStoredBlock;
begin
	if not TzHash.TryFromHex(_Hash, _Id) then raise EzRpc.Create(ERROR_PARAM, 'Failed to parse hex representation of block hash. Hex = '+_Hash+'.');
	if not FChain.FindBlock(_Id, Result, _IsBranch) then raise EzRpc.Create(ERROR_INTERNAL, 'Internal error: can''t get block by hash. Hash = '+_Hash+'.');
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzRpc.PutHeader(_To: TzJson; const _Stored: TzStoredBlock; const _Id: TzHash; _IsBranch: Boolean);
begin
	_To.PutInt('major_version', _Stored.Block.Major);
	_To.PutInt('minor_version', _Stored.Block.Minor);
	_To.PutInt('timestamp', Int64(_Stored.Block.Time));
	_To.PutText('prev_hash', _Stored.Block.Previous.ToHex);
	_To.PutInt('nonce', _Stored.Block.Nonce);
	_To.PutBool('orphan_status', _IsBranch);
	_To.PutInt('height', _Stored.Height);
	_To.PutInt('depth', Int64(FChain.Tail.Height)-1-_Stored.Height);
	_To.PutText('hash', _Id.ToHex);
	// У блока из ветки C++-узел называет сложность не его, а нашего на той же высоте
	_To.PutInt('difficulty', Int64(DifficultyAt(_Stored.Height)));
	_To.PutInt('reward', Int64(_Stored.Block.Miner.OutputSum));
end;
//----------------------------------------------------------------------------------------------------------------------
// Блок со всеми платежами, байтов
function WholeSize(const _Stored: TzStoredBlock): Int64;
begin
	Result:=Length(TzBlockBytes.Create(_Stored.Block, nil).Block)+Int64(_Stored.Size)-_Stored.Block.Miner.Size;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzRpc.PutShortBlock(_To: TzJson; const _Stored: TzStoredBlock);
begin
	_To.PutInt('timestamp', Int64(_Stored.Block.Time));
	_To.PutInt('height', _Stored.Height);
	_To.PutInt('difficulty', Int64(DifficultyAt(_Stored.Height)));
	_To.PutText('hash', _Stored.Block.Hash.ToHex);
	_To.PutInt('cumul_size', WholeSize(_Stored));
	_To.PutInt('tx_count', Length(_Stored.Txs));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzRpc.GetBlockHash(_Ask, _Answer: TzJson);
begin
	if (_Ask.Kind<>jkList) or (_Ask.Count<>1) then raise EzRpc.Create(ERROR_PARAM, 'Wrong parameters, expected height');
	_Answer.PutText('', BlockAt(_Ask[0].AsInt).Block.Hash.ToHex);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzRpc.GetLastHeader(_Ask, _Answer: TzJson);
begin
	PutHeader(_Answer.Dict('block_header'), BlockAt(Int64(FChain.Tail.Height)-1), FChain.Tail.Hash, False);
	_Answer.PutText('status', STATUS_OK);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzRpc.GetHeaderByHash(_Ask, _Answer: TzJson);
var
	stored: TzStoredBlock;
	isBranch: Boolean;
	id: TzHash;
begin
	stored:=GetBlock(_Ask.GetText('hash'), isBranch, id);
	PutHeader(_Answer.Dict('block_header'), stored, id, isBranch);
	_Answer.PutText('status', STATUS_OK);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzRpc.GetHeaderByHeight(_Ask, _Answer: TzJson);
var
	stored: TzStoredBlock;
begin
	stored:=BlockAt(_Ask.GetInt('height'));
	PutHeader(_Answer.Dict('block_header'), stored, stored.Block.Hash, False);
	_Answer.PutText('status', STATUS_OK);
end;
//----------------------------------------------------------------------------------------------------------------------
// Тридцать один блок, начиная с этого и вниз
procedure TzRpc.ListBlocks(_Ask, _Answer: TzJson);
var
	list, one: TzJson;
	height, last: Int64;
begin
	height:=_Ask.GetInt('height');
	BlockAt(height);
	last:=height-30;
	if last<0 then last:=0;
	list:=_Answer.List('blocks');
	while height>=last do
		begin
			one:=TzJson.Create(jkDict);
			list.Add(one);
			PutShortBlock(one, BlockAt(height));
			Dec(height);
		end;
	_Answer.PutText('status', STATUS_OK);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzRpc.ShowBlock(_Ask, _Answer: TzJson);
var
	stored: TzStoredBlock;
	isBranch: Boolean;
	id: TzHash;
	block, list, one: TzJson;
	i: Integer;
	fees, median, generated: UInt64;
	tail: TzTail;
	most, taken: TzReward;
begin
	stored:=GetBlock(_Ask.GetText('hash'), isBranch, id);
	block:=_Answer.Dict('block');
	PutHeader(block, stored, id, isBranch);
	tail:=FChain.Store.LoadTail(Min(stored.Height+1, FChain.Tail.Height));
	median:=MedianOf(tail.Sizes.Values);
	generated:=0;
	if stored.Height>0 then generated:=FChain.Store.ReadBlock(stored.Height-1).Generated;
	fees:=0;
	list:=block.List('transactions');
	for i:=0 to High(stored.Txs) do
		begin
			one:=TzJson.Create(jkDict);
			list.Add(one);
			PutShortTx(one, stored.Txs[i].Tx, i=0);
			if i>0 then Inc(fees, FeeOf(stored.Txs[i].Tx, False));
		end;
	block.PutInt('blockSize', WholeSize(stored));
	block.PutInt('sizeMedian', Int64(median));
	block.PutInt('effectiveSizeMedian', FREE_BLOCK_SIZE);
	block.PutInt('transactionsCumulativeSize', Int64(stored.Size));
	block.PutText('alreadyGeneratedCoins', UIntToStr(stored.Generated));
	block.PutInt('alreadyGeneratedTransactions', Int64(FChain.Store.TxCountAt(stored.Height)));
	block.PutInt('baseReward', Int64(stored.Block.Miner.OutputSum)-Int64(fees));
	// какую долю награды отняли за размер
	FindReward(stored.Height, 0, median, generated, 0, TzHash.Zero, most);
	if FindReward(stored.Height, stored.Size, median, generated, 0, TzHash.Zero, taken) and (taken.NewCoins<most.NewCoins)
	then
		block.Put('penalty', TzJson.Parse(FloatToStr((most.NewCoins-taken.NewCoins)/most.NewCoins, TFormatSettings.Invariant)))
	else
		block.Put('penalty', TzJson.Parse('0.0'));
	block.PutInt('totalFeeAmount', Int64(fees));
	_Answer.PutText('status', STATUS_OK);
end;
//----------------------------------------------------------------------------------------------------------------------
// JSON: ДОБЫЧА
//----------------------------------------------------------------------------------------------------------------------
procedure TzRpc.StartMining(_Ask, _Answer: TzJson);
var
	address: TzAddress;
	threads: Int64;
begin
	threads:=_Ask.GetInt('threads_count');
	if FIsPublic then _Answer.PutText('status', STATUS_PUBLIC)
	else if not TzAddress.TryParse(_Ask.GetText('miner_address'), address) then _Answer.PutText('status', 'Failed, wrong address')
	else if (threads<1) or (threads>256) or not FHost.StartMining(address, Integer(threads)) then _Answer.PutText('status', 'Failed, mining not started')
	else _Answer.PutText('status', STATUS_OK);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzRpc.StopMining(_Ask, _Answer: TzJson);
begin
	if FIsPublic then _Answer.PutText('status', STATUS_PUBLIC)
	else
		begin
			FHost.StopMining;
			_Answer.PutText('status', STATUS_OK);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzRpc.Command(_Ask, _Answer: TzJson);
var
	text: string;
begin
	if FIsPublic then raise EzRpc.Create(ERROR_REQUEST, STATUS_PUBLIC);
	_Answer.PutInt('code', FHost.Command(_Ask.GetText('line'), text));
	_Answer.PutText('text', text);
	_Answer.PutText('status', STATUS_OK);
end;
//----------------------------------------------------------------------------------------------------------------------
// Заготовка для отдельной программы-майнера. Метку во внешний блок она ставит сама, а в reserve_size байтов по этому месту может писать что хочет
procedure TzRpc.GetTemplate(_Ask, _Answer: TzJson);
var
	address: TzAddress;
	reserve: Int64;
	bytes, key: TBytes;
	template: TzTemplate;
	data: TBytes;
	at: Integer;
begin
	if FNode.IsAlone
	then
		raise EzRpc.Create(ERROR_BUSY, 'The node has no neighbours, nobody would take the block');
	reserve:=_Ask.GetInt('reserve_size');
	if (reserve<0) or (reserve>255) then raise EzRpc.Create(ERROR_RESERVE, 'To big reserved size, maximum 255');
	if not TzAddress.TryParse(_Ask.GetText('wallet_address'), address) then raise EzRpc.Create(ERROR_ADDRESS, 'Failed to parse wallet address');
	SetLength(bytes, reserve);
	if reserve>0 then FillChar(bytes[0], reserve, 0);
	try
		template:=TzTemplate.Make(FChain, FNode.Pool, address, bytes);
	except
		on EzTemplate do raise EzRpc.Create(ERROR_INTERNAL, 'Internal error: failed to create block template');
	end;
	data:=TzBlockBytes.Create(template.Block, nil).Block;
	at:=0;
	if reserve>0
	then
		begin
			// ключ платежа майнера, метка запаса и его длина — и начинается запас
			key:=Copy(template.Block.Miner.Extra, 1, SizeOf(TzHash));
			while not CompareMem(@data[at], @key[0], SizeOf(TzHash)) do Inc(at);
			Inc(at, SizeOf(TzHash)+2);
		end;
	_Answer.PutInt('difficulty', Int64(template.Difficulty));
	_Answer.PutInt('height', template.Height);
	_Answer.PutInt('reserved_offset', at);
	_Answer.PutText('blocktemplate_blob', BytesToHex(data));
	_Answer.PutText('status', STATUS_OK);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzRpc.SubmitBlock(_Ask, _Answer: TzJson);
var
	data: TBytes;
	block: TzBlock;
	r: TzReader;
begin
	if (_Ask.Kind<>jkList) or (_Ask.Count<>1) then raise EzRpc.Create(ERROR_PARAM, 'Wrong param');
	if not TryHexToBytes(_Ask[0].AsText, data) then raise EzRpc.Create(ERROR_BLOB, 'Wrong block blob');
	block:=Default(TzBlock);
	try
		r:=TzReader.Create(data);
		block.Read(r);
		if not r.IsEnd then raise EzBroken.Create('');
	except
		on EzBroken do raise EzRpc.Create(ERROR_NOT_ACCEPTED, 'Block not accepted');
	end;
	if not (FNode.TakeOwn(block) in [vdAdded, vdSwitched]) then raise EzRpc.Create(ERROR_NOT_ACCEPTED, 'Block not accepted');
	_Answer.PutText('status', STATUS_OK);
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
