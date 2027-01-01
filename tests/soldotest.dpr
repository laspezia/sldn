//----------------------------------------------------------------------------------------------------------------------
// soldotest — сверка правил Soldo с C++-узлом и порча блоков
//----------------------------------------------------------------------------------------------------------------------
//   soldotest                      - все проверки; код выхода - число провалов
//   soldotest cases <file>         - записать вопросы для oracle (tests\oracle)
//   soldotest compare <answers>    - сличить свои ответы с ответами oracle, каждый по отдельности
//   soldotest sample               - заново вырезать блоки-образцы из цепочки в tests\data\blocks.bin
//
// Настоящая цепочка доказывает, что правильные блоки мы принимаем. Она молчит о том, чего в ней не было: о правилах после перехода, об огромных блоках
// и об испорченных. На такие вопросы отвечает сам C++-узел: одни и те же случаи, придуманные из одного зерна, считают обе программы. Хеш всех
// ответов после сличения записан здесь (ETALON), поэтому дальше C++ не нужен. Сошлось раньше, не сошлось теперь — ошибка в свежей правке.
//----------------------------------------------------------------------------------------------------------------------
program soldotest;
{$APPTYPE CONSOLE}
//----------------------------------------------------------------------------------------------------------------------
uses
	Winapi.Windows,
	Winapi.Winsock2,
	System.SysUtils,
	System.Classes,
	System.IOUtils,
	System.Threading,
	System.Generics.Collections,
	System.Generics.Defaults,
	z.u.exec,
	z.net.tcp,
	z.u.json,
	z.u.winsqlite,
	z.crypto.keccak,
	z.crypto.blake2b,
	z.crypto.blake256,
	z.crypto.groestl,
	z.crypto.jh,
	z.crypto.skein,
	z.crypto.ed25519,
	soldo.params in '..\soldo.params.pas',
	soldo.hash in '..\soldo.hash.pas',
	soldo.bytes in '..\soldo.bytes.pas',
	soldo.tx in '..\soldo.tx.pas',
	soldo.extra in '..\soldo.extra.pas',
	soldo.root in '..\soldo.root.pas',
	soldo.block in '..\soldo.block.pas',
	soldo.wide in '..\soldo.wide.pas',
	soldo.field in '..\soldo.field.pas',
	soldo.scalar in '..\soldo.scalar.pas',
	soldo.curve in '..\soldo.curve.pas',
	soldo.signature in '..\soldo.signature.pas',
	soldo.cryptonight in '..\soldo.cryptonight.pas',
	soldo.argon2 in '..\soldo.argon2.pas',
	soldo.work in '..\soldo.work.pas',
	soldo.money in '..\soldo.money.pas',
	soldo.difficulty in '..\soldo.difficulty.pas',
	soldo.checkpoints.data in '..\soldo.checkpoints.data.pas',
	soldo.checkpoints in '..\soldo.checkpoints.pas',
	soldo.pool in '..\soldo.pool.pas',
	soldo.lone in '..\soldo.lone.pas',
	soldo.address in '..\soldo.address.pas',
	soldo.template in '..\soldo.template.pas',
	soldo.parcel in '..\soldo.parcel.pas',
	soldo.levin in '..\soldo.levin.pas',
	soldo.peers in '..\soldo.peers.pas',
	soldo.messages in '..\soldo.messages.pas',
	soldo.chainfile in '..\soldo.chainfile.pas',
	soldo.coins in '..\soldo.coins.pas',
	soldo.coins.memory in '..\soldo.coins.memory.pas',
	soldo.tail in '..\soldo.tail.pas',
	soldo.judge in '..\soldo.judge.pas',
	soldo.store in '..\soldo.store.pas',
	soldo.tone in '..\soldo.tone.pas',
	soldo.chain in '..\soldo.chain.pas',
	soldo.rules in '..\soldo.rules.pas',
	soldo.report in '..\soldo.report.pas',
	soldo.walk in '..\soldo.walk.pas',
	soldo.neighbour in '..\soldo.neighbour.pas',
	soldo.adopt in '..\soldo.adopt.pas',
	soldo.sync in '..\soldo.sync.pas',
	soldo.node in '..\soldo.node.pas',
	soldo.show in '..\soldo.show.pas',
	soldo.rpc in '..\soldo.rpc.pas',
	sldn.miner in '..\sldn.miner.pas',
	sldn.http in '..\sldn.http.pas',
	sldn.screen in '..\sldn.screen.pas',
	sldn.log in '..\sldn.log.pas',
	sldn.names in '..\sldn.names.pas',
	sldn.firewall in '..\sldn.firewall.pas',
	sldn.conf in '..\sldn.conf.pas',
	sldn.settings in '..\sldn.settings.pas',
	sldn.net in '..\sldn.net.pas',
	soldolab in 'soldolab.pas',
	soldotown in 'soldotown.pas';
//----------------------------------------------------------------------------------------------------------------------
const
	SAMPLE_FILE = 'blocks.bin';
	SIGNED_FILE = 'signed.bin';        // oracle make
	CHAINS_FILE = 'chains.bin';
	POOLS_FILE = 'pools.bin';
	CHAIN_FOLDER = 'T:\BC\sld-work';    // настоящая цепочка старого вида; нет её — проверки на ней пропускаются
	// Хеш ответов на все вопросы, снят после сличения с кодом C++-узла 3de6e75 (сборка 786)
	ETALON = 'c6d617f466c00e20ccd325c6dc776a5ed25bc2c6bd073736fb16ff3c2c859eef';
	// и ответов кошелькам, после сличения tools\net-test.ps1
	RPC_ETALON = '60b11c646431898ad3661434b78b757d2e7114a051e7b95d70d065e6d84f99f3';
//----------------------------------------------------------------------------------------------------------------------
type
	TSample = record
		Height: UInt32;
		Data: TBytes;
	end;
	TCaseKind = (ckNone, ckBlock, ckTx, ckExtra, ckReward, ckDifficulty, ckMaxSize, ckTree, ckBranch, ckEnough, ckRewardRight, ckUnlock, ckMedian,
		ckKey, ckHashToPoint, ckProducts, ckRing, ckCryptoNight, ckArgon2, ckSignature, ckLastHash, ckWork, ckMessage, ckAddress, ckGather);
	TCase = record
		Kind: TCaseKind;
		IsTest: Boolean;               // правила пробной сети
		Data: TBytes;
	end;
//----------------------------------------------------------------------------------------------------------------------
const
	KIND_NAMES: array[TCaseKind] of string = ('', 'blocks', 'transactions', 'extra', 'reward', 'difficulty', 'the limit of a block', 'trees', 'branches',
		'hash against difficulty', 'what the miner takes', 'locks', 'middles',
		'keys', 'points from a hash', 'products of points', 'rings', 'CryptoNight', 'Argon2d', 'signatures', 'BLAKE Groestl JH Skein', 'work of blocks', 'messages', 'addresses', 'payments that gather small coins');
//----------------------------------------------------------------------------------------------------------------------
var
	Failed, Passed: Integer;
	Seed: UInt64 = 20261229;
	Samples: TArray<TSample>;
	Cases: TArray<TCase>;
	CaseCount: Integer;
	Signed: TArray<TCase>;             // верные подписи, сделанные C++-узлом
	Work: TzWork;
	CryptoNight: TzCryptoNight;
	Argon2: TzArgon2;
//----------------------------------------------------------------------------------------------------------------------
// SOLDO_FIRST: довольно первой неудачи, остальное бросить. Для порчи кода (mutants.pl): сломанному незачем доигрывать все проверки
var
	IsEnough: Boolean;
//----------------------------------------------------------------------------------------------------------------------
function IsHasty: Boolean;
begin
	Result:=GetEnvironmentVariable('SOLDO_FIRST')<>'';
end;
//----------------------------------------------------------------------------------------------------------------------
procedure Check(_IsRight: Boolean; const _What: string);
begin
	if _IsRight then Inc(Passed)
	else
		begin
			Inc(Failed);
			if IsHasty then IsEnough:=True;
			Writeln('  FAILED: ', _What);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
// СЛУЧАЙ. Свой счётчик, а не Random: ответы должны повторяться и через год, и на другой версии Delphi
//----------------------------------------------------------------------------------------------------------------------
function Rnd64: UInt64;
begin
	{$Q-}
	Inc(Seed, UInt64($9E3779B97F4A7C15));
	Result:=Seed;
	Result:=(Result xor (Result shr 30))*UInt64($BF58476D1CE4E5B9);
	Result:=(Result xor (Result shr 27))*UInt64($94D049BB133111EB);
	Result:=Result xor (Result shr 31);
end;
//----------------------------------------------------------------------------------------------------------------------
function Rnd(_Limit: UInt64): UInt64;
begin
	Result:=Rnd64 mod _Limit;
end;
//----------------------------------------------------------------------------------------------------------------------
// и маленькое, и огромное одинаково часто
function RndWide: UInt64;
begin
	Result:=Rnd64 shr Rnd(64);
end;
//----------------------------------------------------------------------------------------------------------------------
function RndHash: TzHash;
var
	i: Integer;
begin
	for i:=0 to 3 do Result.Words[i]:=Rnd64;
end;
//----------------------------------------------------------------------------------------------------------------------
// Хеш, которому везёт в лотерее: старшие половины байтов — из немногих цифр
function RndLuckyHash: TzHash;
var
	i, digits: Integer;
begin
	Result:=RndHash;
	digits:=1+Integer(Rnd(6));
	for i:=0 to 31 do Result.Bytes[i]:=(Result.Bytes[i] and 15) or Byte(Rnd(digits) shl 4);
	if Rnd(40)=0 then Result:=TzHash.Zero;
end;
//----------------------------------------------------------------------------------------------------------------------
function RndHeight: UInt32;
const
	EDGES: array[0..19] of UInt32 = (0, 1, 2, 3, 4, 5, 6, 99, 100, 101, 1001, 1002, 23999, 24000, 740621, 740622, 14499999, 14500000, 14500001, 499999999);
begin
	if Rnd(2)=0 then Result:=EDGES[Rnd(Length(EDGES))] else Result:=UInt32(Rnd(16000000));
end;
//----------------------------------------------------------------------------------------------------------------------
function RndBytes(_Count: Integer): TBytes;
var
	i: Integer;
begin
	SetLength(Result, _Count);
	for i:=0 to _Count-1 do Result[i]:=Byte(Rnd64);
end;
//----------------------------------------------------------------------------------------------------------------------
// Испортить: бит, байт, вставка, пропажа, обрыв
function Damage(const _Data: TBytes): TBytes;
var
	times, at: Integer;
begin
	Result:=Copy(_Data);
	for times:=0 to Integer(Rnd(3)) do
		begin
			if Result=nil then Exit;
			at:=Integer(Rnd(Length(Result)));
			case Rnd(6) of
				0, 1: Result[at]:=Result[at] xor (1 shl Rnd(8));
				2: Result[at]:=Byte(Rnd64);
				3: Insert([Byte(Rnd64)], Result, at);
				4: Delete(Result, at, 1);
				5: if Rnd(4)=0 then SetLength(Result, at) else Result[at]:=Byte(Rnd(4));
			end;
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
// ВОПРОСЫ
//----------------------------------------------------------------------------------------------------------------------
procedure Add(_Kind: TCaseKind; const _Data: TBytes; _IsTest: Boolean = False);
begin
	if CaseCount=Length(Cases) then SetLength(Cases, CaseCount*2+1024);
	Cases[CaseCount].Kind:=_Kind;
	Cases[CaseCount].IsTest:=_IsTest;
	Cases[CaseCount].Data:=_Data;
	Inc(CaseCount);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure Put64(var _W: TzWriter; _Value: UInt64);
begin
	_W.Raw(@_Value, SizeOf(_Value));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure Put32(var _W: TzWriter; _Value: UInt32);
begin
	_W.Raw(@_Value, SizeOf(_Value));
end;
//----------------------------------------------------------------------------------------------------------------------
// Файл из tests\data. Программа лежит где угодно, поэтому папку проекта она ищет вверх от себя; не нашла — берёт ту, где лежит проект у автора
function DataFile(const _Name: string): string;
const
	AT_HOME = 'Z:\DEV\SoldoD';
var
	folder: string;
begin
	folder:=ExcludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0)));
	while (folder<>'') and not TDirectory.Exists(TPath.Combine(folder, 'tests\data')) and (ExtractFileDir(folder)<>folder) do folder:=ExtractFileDir(folder);
	if not TDirectory.Exists(TPath.Combine(folder, 'tests\data')) then folder:=AT_HOME;
	Result:=TPath.Combine(TPath.Combine(folder, 'tests\data'), _Name);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure LoadSamples;
var
	r: TzReader;
	data: TBytes;
	size: UInt32;
	sample: TSample;
begin
	data:=TFile.ReadAllBytes(DataFile(SAMPLE_FILE));
	r:=TzReader.Create(data);
	Samples:=nil;
	while not r.IsEnd do
		begin
			r.Raw(@sample.Height, 4);
			r.Raw(@size, 4);
			sample.Data:=nil;
			SetLength(sample.Data, size);
			r.Raw(Pointer(sample.Data), size);
			Samples:=Samples+[sample];
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure LoadSigned;
var
	r: TzReader;
	data: TBytes;
	size: UInt32;
	one: TCase;
begin
	data:=TFile.ReadAllBytes(DataFile(SIGNED_FILE));
	r:=TzReader.Create(data);
	Signed:=nil;
	while not r.IsEnd do
		begin
			one.Kind:=TCaseKind(r.Tag);
			one.IsTest:=False;
			r.Raw(@size, 4);
			one.Data:=nil;
			SetLength(one.Data, size);
			r.Raw(Pointer(one.Data), size);
			Signed:=Signed+[one];
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
function ReadStored(const _Data: TBytes): TzStoredBlock;
var
	r: TzReader;
begin
	r:=TzReader.Create(_Data);
	Result.Read(r);
end;
//----------------------------------------------------------------------------------------------------------------------
// Блок, у которого платёж майнера внешнего блока — версии 2, как у Monero. В цепочке таких нет, а прочесть их узел обязан
function WithRingCt(const _Block: TzBlock; _Kind, _Inputs, _Outputs, _Ring: Integer): TBytes;
const
	RANGE = 6176;
var
	b: TzBlock;
	w: TzWriter;
	i, k, signers, columns: Integer;
begin
	b:=_Block;
	b.Root.Miner.Tx.Version:=2;
	b.Root.Miner.Tx.Signatures:=nil;
	b.Root.Miner.Tx.Inputs:=nil;
	SetLength(b.Root.Miner.Tx.Inputs, _Inputs);
	for i:=0 to _Inputs-1 do
		if _Ring=0
		then
			begin
				b.Root.Miner.Tx.Inputs[i].Kind:=ikMined;
				b.Root.Miner.Tx.Inputs[i].Height:=UInt32(RndWide);
			end
		else
			begin
				b.Root.Miner.Tx.Inputs[i].Kind:=ikCoin;
				SetLength(b.Root.Miner.Tx.Inputs[i].Steps, _Ring);
				for k:=0 to _Ring-1 do b.Root.Miner.Tx.Inputs[i].Steps[k]:=UInt32(RndWide);
			end;
	SetLength(b.Root.Miner.Tx.Outputs, _Outputs);
	for i:=0 to _Outputs-1 do
		begin
			b.Root.Miner.Tx.Outputs[i].Kind:=okCoin;
			b.Root.Miner.Tx.Outputs[i].Key:=RndHash;
		end;
	if _Inputs>0
	then
		begin
			w.Clear;
			w.Num(_Kind);
			if _Kind<>0
			then
				begin
					w.Num(RndWide);
					signers:=1;
					columns:=_Inputs+1;
					if _Kind=2
					then
						begin
							signers:=_Inputs;
							columns:=2;
							w.Raw(Pointer(RndBytes(32*_Inputs)), 32*_Inputs);
						end;
					w.Raw(Pointer(RndBytes(96*_Outputs)), 96*_Outputs);
					k:=_Ring;
					if _Ring=0 then k:=1;
					b.Root.Miner.RingCtRest:=RndBytes(RANGE*_Outputs+signers*(k*columns*32+32));
				end;
			b.Root.Miner.RingCtBase:=w.ToBytes;
		end;
	w.Clear;
	b.Write(w);
	Result:=w.ToBytes;
end;
//----------------------------------------------------------------------------------------------------------------------
// Точки, на которых спотыкаются: ноль, числа у края и восемь точек вредной подгруппы
const
	STRANGE_KEYS: array[0..15] of string = (
		'0100000000000000000000000000000000000000000000000000000000000000',
		'0100000000000000000000000000000000000000000000000000000000000080',
		'0000000000000000000000000000000000000000000000000000000000000000',
		'0000000000000000000000000000000000000000000000000000000000000080',
		'ecffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f',
		'ecffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff',
		'edffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f',
		'eeffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f',
		'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff',
		'26e8958fc2b227b045c3f489f2ef98f0d5dfac05d3c63339b13802886d53fc05',
		'26e8958fc2b227b045c3f489f2ef98f0d5dfac05d3c63339b13802886d53fc85',
		'c7176a703d4dd84fba3c0b760d10670f2a2053fa2c39ccc64ec7fd7792ac037a',
		'c7176a703d4dd84fba3c0b760d10670f2a2053fa2c39ccc64ec7fd7792ac03fa',
		'5866666666666666666666666666666666666666666666666666666666666666',
		'58666666666666666666666666666666666666666666666666666666666666e6',
		'0200000000000000000000000000000000000000000000000000000000000000');
//----------------------------------------------------------------------------------------------------------------------
// a·B, случайный годный ключ
function RndKey: TzHash;
begin
	Result:=WritePoint(TwoProducts(TzHash.Zero, BaseMultiples, ScalarOf(RndHash), BaseMultiples));
end;
//----------------------------------------------------------------------------------------------------------------------
// Прибавить L к числу подписи: смысл тот же, запись другая. Такую подпись обязаны отвергнуть, иначе у платежа было бы два имени
function PlusOrder(const _Data: TBytes; _At: Integer): TBytes;
var
	i, sum: Integer;
begin
	Result:=Copy(_Data);
	sum:=0;
	for i:=0 to 31 do
		begin
			sum:=sum+Result[_At+i]+GROUP_ORDER.Bytes[i];
			Result[_At+i]:=Byte(sum);
			sum:=sum shr 8;
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure MakeCryptoCases;
var
	w: TzWriter;
	i, k: Integer;
	key, strange: TzPoint;
	one: TCase;
	sample: TSample;
	stored: TzStoredBlock;
begin
	for i:=0 to High(STRANGE_KEYS) do
		begin
			Add(ckKey, HexToBytes(STRANGE_KEYS[i]));
			// годный ключ с вредной добавкой: из-за таких и проверяют образы
			if ReadPoint(TzHash.FromHex(STRANGE_KEYS[i]), strange) and ReadPoint(RndKey, key)
			then
				begin
					w.Clear;
					w.Hash(WritePoint(PointAdd(key, strange)));
					Add(ckKey, w.ToBytes);
				end;
		end;
	for i:=1 to 1500 do
		begin
			w.Clear;
			if i mod 3=0 then w.Hash(RndKey) else w.Hash(RndHash);
			Add(ckKey, w.ToBytes);
			w.Clear;
			w.Hash(RndHash);
			Add(ckHashToPoint, w.ToBytes);
			w.Clear;
			w.Hash(RndHash);
			w.Hash(RndKey);
			w.Hash(RndHash);
			Add(ckProducts, w.ToBytes);
		end;
	for one in Signed do
		begin
			Add(one.Kind, one.Data);
			// последние 64 байта — пара (c, r) последнего ключа
			Add(one.Kind, PlusOrder(one.Data, Length(one.Data)-64));
			Add(one.Kind, PlusOrder(one.Data, Length(one.Data)-32));
			for i:=1 to 40 do
				begin
					// длину не трогаем: портится всё, что после неё
					k:=0;
					if one.Kind=ckRing then k:=4;
					w.Clear;
					w.Raw(Pointer(one.Data), Length(one.Data));
					Add(one.Kind, w.ToBytes);
					k:=k+Integer(Rnd(Length(one.Data)-k));
					Cases[CaseCount-1].Data[k]:=Cases[CaseCount-1].Data[k] xor (1 shl Rnd(8));
				end;
		end;
	for i:=0 to 60 do Add(ckCryptoNight, RndBytes(Integer(Rnd(300))*Ord(i>0)));
	for i:=0 to 120 do
		begin
			w.Clear;
			case i mod 6 of
				0: Put32(w, 8);
				1: Put32(w, 12);
				2: Put32(w, 64);
				3: Put32(w, 256);
				4: Put32(w, 1024);
				5: Put32(w, 4096);
			end;
			w.Raw(Pointer(RndBytes(300)), Integer(Rnd(300))*Ord(i>5));
			Add(ckArgon2, w.ToBytes);
		end;
	// каждая длина вокруг границ блоков у всех четырёх
	for i:=0 to 280 do
		for k:=0 to 3 do
			begin
				w.Clear;
				w.Tag(Byte(k));
				w.Raw(Pointer(RndBytes(i)), i);
				Add(ckLastHash, w.ToBytes);
			end;
	for sample in Samples do
		begin
			if sample.Height=0 then Continue;
			stored:=ReadStored(sample.Data);
			for k:=0 to 2 do
				begin
					w.Clear;
					Put64(w, 1+Rnd(300000));
					// тот же блок по новым правилам: хеш другой
					if k=2 then stored.Block.Major:=5;
					stored.Block.Write(w);
					Add(ckWork, w.ToBytes);
				end;
			// Наш блок другой, а внешний прежний: работа сделана, да не для этого блока
			w.Clear;
			Put64(w, 1);
			stored.Block.Major:=ReadStored(sample.Data).Block.Major;
			stored.Block.TxHashes:=stored.Block.TxHashes+[RndHash];
			stored.Block.Write(w);
			Add(ckWork, w.ToBytes);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
// ПОСЫЛКИ: верные, испорченные и такие, каких честный узел не напишет, — числа другой ширины, поля дважды, чужие виды, вложенность
procedure MakeMessageCases;
const
	COMMANDS: array[0..11] of UInt32 = (MSG_HELLO, MSG_HELLO, MSG_COMPARE, MSG_COMPARE, MSG_PING, MSG_NEW_BLOCK, MSG_NEW_TXS, MSG_ASK_BLOCKS, MSG_BLOCKS,
		MSG_ASK_CHAIN, MSG_CHAIN, MSG_ASK_POOL);
	NAMES: array[0..23] of AnsiString = ('node_data', 'payload_data', 'network_id', 'version', 'peer_id', 'local_time', 'my_port', 'current_height', 'top_id',
		'local_peerlist', 'local_peerlist_v6', 'status', 'b', 'block', 'txs', 'blocks', 'missed_ids', 'current_blockchain_height', 'hop', 'block_ids',
		'm_block_ids', 'start_height', 'total_height', '');
	//------------------------------------------------------------------------------------------------------------------
	procedure Put(_Which: Integer; const _Data: TBytes);
	var
		w: TzWriter;
	begin
		w.Clear;
		Put32(w, COMMANDS[_Which]);
		w.Tag(Ord(_Which in [1, 3]));
		w.Raw(Pointer(_Data), Length(_Data));
		Add(ckMessage, w.ToBytes);
	end;
	//------------------------------------------------------------------------------------------------------------------
	function Hashes(_Limit: Integer): TArray<TzHash>;
	var
		i: Integer;
	begin
		SetLength(Result, Rnd(_Limit+1));
		for i:=0 to High(Result) do Result[i]:=RndHash;
	end;
	//------------------------------------------------------------------------------------------------------------------
	function Blobs(_Limit, _Size: Integer): TArray<TBytes>;
	var
		i: Integer;
	begin
		SetLength(Result, Rnd(_Limit+1));
		for i:=0 to High(Result) do Result[i]:=RndBytes(Integer(Rnd(_Size)));
	end;
	//------------------------------------------------------------------------------------------------------------------
	function Tip: TzTip;
	begin
		Result.Count:=UInt32(Rnd64);
		Result.Top:=RndHash;
	end;
	//------------------------------------------------------------------------------------------------------------------
	function Card: TzCard;
	var
		hash: TzHash;
	begin
		hash:=RndHash;
		Move(hash, Result.Network, SizeOf(Result.Network));
		Result.Version:=Byte(Rnd(3));
		Result.Id:=Rnd64;
		Result.Time:=Rnd64;
		Result.Port:=UInt32(Rnd(70000));
	end;
	//------------------------------------------------------------------------------------------------------------------
	function Peers: TArray<TzPeer>;
	var
		i, k: Integer;
	begin
		SetLength(Result, Rnd(8));
		for i:=0 to High(Result) do
			begin
				if Rnd(3)>0 then Result[i].Address:=TzPeerAddress.FromV4(Byte(Rnd64), Byte(Rnd64), Byte(Rnd64), Byte(Rnd64), 0)
				else
					for k:=0 to 15 do Result[i].Address.Ip[k]:=Byte(Rnd64);
				Result[i].Address.Port:=Word(Rnd64);
				Result[i].Id:=Rnd64;
				Result[i].Seen:=RndWide;
			end;
	end;
	//------------------------------------------------------------------------------------------------------------------
	function Block: TzBlockBytes;
	begin
		Result.Block:=RndBytes(Integer(Rnd(300)));
		Result.Txs:=Blobs(3, 200);
	end;
	//------------------------------------------------------------------------------------------------------------------
	function Good(_Which: Integer): TBytes;
	var
		hello: TzHello;
		answer: TzHelloAnswer;
		compare: TzCompare;
		compared: TzCompareAnswer;
		ping: TzPingAnswer;
		new: TzNewBlock;
		txs: TzNewTxs;
		ask: TzAskBlocks;
		blocks: TzBlocks;
		askChain: TzAskChain;
		part: TzChainPart;
		pool: TzAskPool;
		i: Integer;
	begin
		case _Which of
			0: begin hello.Card:=Card; hello.Tip:=Tip; Result:=hello.Write; end;
			1: begin answer.Card:=Card; answer.Tip:=Tip; answer.Peers:=Peers; Result:=answer.Write; end;
			2: begin compare.Tip:=Tip; Result:=compare.Write; end;
			3: begin compared.Time:=Rnd64; compared.Tip:=Tip; compared.Peers:=Peers; Result:=compared.Write; end;
			4: begin ping.Status:=PING_ANSWER; if Rnd(3)=0 then ping.Status:=''; ping.Id:=Rnd64; Result:=ping.Write; end;
			5: begin new.Block:=Block; new.Count:=UInt32(Rnd64); new.Hop:=UInt32(Rnd(9)); Result:=new.Write; end;
			6: begin txs.Txs:=Blobs(4, 300); if Rnd(20)=0 then txs.Txs:=Blobs(200, 20); Result:=txs.Write; end;
			7: begin ask.Txs:=Hashes(3); ask.Blocks:=Hashes(40); Result:=ask.Write; end;
			8:
				begin
					blocks.Txs:=Blobs(2, 100);
					SetLength(blocks.Blocks, Rnd(4));
					if Rnd(20)=0 then SetLength(blocks.Blocks, 70);
					for i:=0 to High(blocks.Blocks) do blocks.Blocks[i]:=Block;
					blocks.Missed:=Hashes(3);
					blocks.Count:=UInt32(Rnd64);
					Result:=blocks.Write;
				end;
			9: begin askChain.Hashes:=Hashes(30); if Rnd(20)=0 then askChain.Hashes:=Hashes(600); Result:=askChain.Write; end;
			10: begin part.Start:=UInt32(Rnd64); part.Count:=UInt32(Rnd64); part.Hashes:=Hashes(30); Result:=part.Write; end;
		else
			begin pool.Txs:=Hashes(5); Result:=pool.Write; end;
		end;
	end;
	//------------------------------------------------------------------------------------------------------------------
	// Поле с настоящим именем и каким попало содержимым
	procedure Strange(var _W: TzWriter; _Depth: Integer); forward;
	//------------------------------------------------------------------------------------------------------------------
	procedure Size(var _W: TzWriter; _Value: Integer);
	var
		value: UInt64;
	begin
		// одну и ту же длину можно записать четырьмя способами, и все годятся
		case Rnd(8) of
			0: begin value:=UInt64(_Value) shl 2 or 1; _W.Raw(@value, 2); end;
			1: begin value:=UInt64(_Value) shl 2 or 2; _W.Raw(@value, 4); end;
			2: begin value:=UInt64(_Value) shl 2 or 3; _W.Raw(@value, 8); end;
		else
			begin value:=UInt64(_Value) shl 2; if _Value<64 then _W.Tag(Byte(value)) else begin value:=value or 1; _W.Raw(@value, 2); end; end;
		end;
	end;
	//------------------------------------------------------------------------------------------------------------------
	procedure Value(var _W: TzWriter; _Kind: Byte; _Depth: Integer);
	const
		SIZES: array[1..9] of Integer = (8, 4, 2, 1, 8, 4, 2, 1, 8);
		LENGTHS: array[0..7] of Integer = (0, 1, 16, 32, 32, 24, 36, 64);
	var
		n, i: Integer;
		data: TBytes;
	begin
		case _Kind of
			1..9: data:=RndBytes(SIZES[_Kind]);
			10:
				begin
					n:=LENGTHS[Rnd(8)];
					Size(_W, n);
					data:=RndBytes(n);
				end;
			11: data:=RndBytes(1);
			12: Strange(_W, _Depth+1);
			13:
				begin
					n:=0;
					if _Depth<20 then n:=Integer(Rnd(3));
					Size(_W, n);
					for i:=1 to n do Value(_W, 13, _Depth+1);
				end;
		end;
		_W.Raw(Pointer(data), Length(data));
	end;
	//------------------------------------------------------------------------------------------------------------------
	procedure Strange(var _W: TzWriter; _Depth: Integer);
	var
		count, i, k, n: Integer;
		name: AnsiString;
		kind: Byte;
	begin
		count:=0;
		if _Depth<20 then count:=Integer(Rnd(6));
		if _Depth=0 then Inc(count, 3);
		Size(_W, count);
		for i:=1 to count do
			begin
				name:=NAMES[Rnd(Length(NAMES))];
				_W.Tag(Byte(Length(name)));
				_W.Raw(Pointer(name), Length(name));
				// чаще — то, что ждут
				if (name='node_data') or (name='payload_data') or (name='b') then kind:=12
				else if (name='txs') and (Rnd(2)=0) then kind:=10 or $80
				else if name='blocks' then kind:=12 or $80
				else if (name='version') or (name='my_port') or (name='hop') or string(name).EndsWith('height') or (name='peer_id') or (name='local_time') then kind:=Byte(1+Rnd(8))
				else kind:=10;
				if Rnd(8)=0 then kind:=Byte(Rnd(15)) or Byte(Rnd(2) shl 7);
				_W.Tag(kind);
				if kind and $80=0 then Value(_W, kind, _Depth)
				else
					begin
						n:=Integer(Rnd(4));
						Size(_W, n);
						for k:=1 to n do Value(_W, kind and $7F, _Depth+1);
					end;
			end;
	end;
	//------------------------------------------------------------------------------------------------------------------
var
	i, k, which: Integer;
	w: TzWriter;
	data: TBytes;
begin
	for which:=0 to High(COMMANDS) do
		for i:=1 to 60 do
			begin
				data:=Good(which);
				Put(which, data);
				for k:=1 to 4 do Put(which, Damage(data));
			end;
	for i:=1 to 6000 do
		begin
			w.Clear;
			w.Raw(Pointer(TBytes.Create($01, $11, $01, $01, $01, $01, $02, $01, 1)), 9);
			Strange(w, 0);
			if Rnd(10)=0 then w.Tag(7);                      // лишнее в конце
			Put(Integer(Rnd(Length(COMMANDS))), w.ToBytes);
		end;
	// вложенность на самом краю: шестнадцать разделов ещё можно, семнадцать — нет
	for i:=14 to 18 do
		begin
			w.Clear;
			w.Raw(Pointer(TBytes.Create($01, $11, $01, $01, $01, $01, $02, $01, 1)), 9);
			for k:=1 to i do w.Raw(Pointer(TBytes.Create(1 shl 2, 1, Ord('b'), 12)), 4);
			w.Tag(0);
			Put(5, w.ToBytes);
		end;
	// длина обещана, а данных нет
	for i:=0 to 3 do
		begin
			w.Clear;
			w.Raw(Pointer(TBytes.Create($01, $11, $01, $01, $01, $01, $02, $01, 1, 4, 3, Ord('t'), Ord('x'), Ord('s'), 10, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF)), 23);
			data:=w.ToBytes;
			data[15]:=Byte($FC or i);
			Put(7, data);
			data[14]:=10 or $80;
			Put(6, data);
			data[14]:=12 or $80;
			Put(6, data);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
// Прибавить к числу, записанному знаками Base58 с этого места. False — не уместилось
function AddToPiece(var _Text: string; _At, _Count: Integer; _Value: UInt64): Boolean;
const
	DIGITS = '123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz';
var
	i, sum: Integer;
begin
	sum:=0;
	for i:=_At+_Count-1 downto _At do
		begin
			Inc(sum, Pos(_Text[i], DIGITS)-1+Integer(_Value mod 58));
			_Value:=_Value div 58;
			_Text[i]:=DIGITS[sum mod 58+1];
			sum:=sum div 58;
		end;
	Result:=(sum=0) and (_Value=0);
end;
//----------------------------------------------------------------------------------------------------------------------
// Адрес с любой приставкой: у другой монеты всё то же самое, кроме неё
function AddressOf(_Prefix: UInt64; const _Spend, _View: TzHash): string;
var
	w: TzWriter;
	hash: TzHash;
	data: TBytes;
	i, k: Integer;
	number: UInt64;
begin
	w.Clear;
	w.Num(_Prefix);
	w.Hash(_Spend);
	w.Hash(_View);
	hash:=w.ToHash;
	w.Raw(@hash, 4);
	data:=w.ToBytes;
	Assert(Length(data)=69);
	Result:=StringOfChar('1', 95);
	for i:=0 to 8 do
		begin
			number:=0;
			for k:=8*i to 8*i+7 do
				if k<69 then number:=number shl 8 or data[k];
			if i<8 then AddToPiece(Result, 1+11*i, 11, number) else AddToPiece(Result, 89, 7, number);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
// Адреса верные и испорченные; платежи, которые собирают мелочь, и похожие на них
procedure MakeAddressCases;
const
	CHARS = '123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz0OIl -';
var
	i, k, count: Integer;
	address: TzAddress;
	text: string;
	tx: TzTx;
	digits: TArray<UInt64>;
	sum: UInt64;
	w: TzWriter;
begin
	for i:=1 to 300 do
		begin
			address.Spend:=RndKey;
			address.View:=RndKey;
			// ключ, который не точка: такой адрес негоден, хотя проверка сошлась
			if i mod 10=0 then address.View:=RndHash;
			text:=address.ToString;
			Add(ckAddress, TEncoding.ANSI.GetBytes(text));
			for k:=1 to 4 do
				begin
					count:=1+Integer(Rnd(Length(text)));
					case Rnd(5) of
						0: Add(ckAddress, TEncoding.ANSI.GetBytes(text.Remove(count-1, 1)));
						1: Add(ckAddress, TEncoding.ANSI.GetBytes(text.Insert(count, CHARS[1+Rnd(Length(CHARS))])));
						2: Add(ckAddress, TEncoding.ANSI.GetBytes(Copy(text, 1, count)));
					else
						Add(ckAddress, TEncoding.ANSI.GetBytes(Copy(text, 1, count-1)+CHARS[1+Rnd(Length(CHARS))]+Copy(text, count+1)));
					end;
				end;
		end;
	// в куске число больше, чем вмещают его байты: лишнее отбросится, и останется верный адрес. Он обязан быть негоден
	for i:=1 to 40 do
		begin
			address.Spend:=RndKey;
			address.View:=RndKey;
			text:=address.ToString;
			if AddToPiece(text, Length(text)-6, 7, UInt64(1) shl 40) then Add(ckAddress, TEncoding.ANSI.GetBytes(text));
			for k:=0 to 7 do
				begin
					text:=address.ToString;
					if AddToPiece(text, 1+11*k, 11, High(UInt64)) and AddToPiece(text, 1+11*k, 11, 1) then Add(ckAddress, TEncoding.ANSI.GetBytes(text));
				end;
		end;
	// адреса других монет, проверка у них сходится
	for i:=1 to 127 do Add(ckAddress, TEncoding.ANSI.GetBytes(AddressOf(UInt64(i), RndKey, RndKey)));
	Add(ckAddress, nil);
	Add(ckAddress, TEncoding.ANSI.GetBytes('1'));
	Add(ckAddress, TEncoding.ANSI.GetBytes(StringOfChar('z', 95)));

	for i:=1 to 700 do
		begin
			tx:=Default(TzTx);
			tx.Version:=1;
			count:=10+Integer(Rnd(50));
			sum:=0;
			SetLength(tx.Inputs, count);
			SetLength(tx.Signatures, count);
			for k:=0 to count-1 do
				begin
					tx.Inputs[k].Kind:=ikCoin;
					tx.Inputs[k].Amount:=UInt64(1+Rnd(9))*10000;
					if Rnd(3)=0 then tx.Inputs[k].Amount:=tx.Inputs[k].Amount*100;
					// пыль: ровно на границе и чуть меньше
					if (i mod 5=0) and (k=0) then tx.Inputs[k].Amount:=9999+Rnd(2);
					if (i mod 7=0) and (k=1) then tx.Inputs[k].Amount:=tx.Inputs[k].Amount+Rnd(20000);
					tx.Inputs[k].Steps:=[UInt32(Rnd(1000))];
					tx.Inputs[k].KeyImage:=RndHash;
					SetLength(tx.Signatures[k], 1);
					Inc(sum, tx.Inputs[k].Amount);
				end;
			digits:=DigitsOfAmount(sum);
			case Rnd(8) of
				0: if Length(digits)>1 then begin Inc(digits[0], digits[1]); Delete(digits, 1, 1); end;
				1: digits:=digits+[UInt64(10000)];
				2: if Length(digits)>1 then begin sum:=digits[0]; digits[0]:=digits[1]; digits[1]:=sum; end;
				3: Dec(digits[High(digits)]);
			end;
			SetLength(tx.Outputs, Length(digits));
			for k:=0 to High(digits) do
				begin
					tx.Outputs[k].Kind:=okCoin;
					tx.Outputs[k].Amount:=digits[k];
					tx.Outputs[k].Key:=RndHash;
				end;
			w.Clear;
			tx.Write(w);
			Add(ckGather, w.ToBytes);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure MakeCases;
var
	sample: TSample;
	stored: TzStoredBlock;
	w: TzWriter;
	i, k, n: Integer;
	blob, extra: TBytes;
	tx: TzStoredTx;
	time, work: UInt64;
	hash: TzHash;
	isTest: Boolean;
	at: Integer;
	wide: UInt64;
begin
	// чужое: блоки, платежи и «разное», целые и испорченные
	for sample in Samples do
		begin
			stored:=ReadStored(sample.Data);
			w.Clear;
			stored.Block.Write(w);
			blob:=w.ToBytes;
			Add(ckBlock, blob);
			for i:=1 to 120 do Add(ckBlock, Damage(blob));
			if stored.Block.HasRoot
			then
				begin
					// Число платежей внешнего блока шире 16 бит: старшие отбрасываются, и 65537 — это 1. Стоит оно после двух заголовков
					at:=2+32+2+NumSize(stored.Block.Time)+32+4;
					for wide in [65537, 65536, 131073, UInt64(1) shl 40+1] do
						begin
							w.Clear;
							w.Raw(Pointer(blob), at);
							w.Num(wide);
							w.Raw(@blob[at+1], Length(blob)-at-1);
							Add(ckBlock, w.ToBytes);
						end;
				end;
			for tx in stored.Txs do
				begin
					w.Clear;
					tx.Tx.Write(w);
					blob:=w.ToBytes;
					Add(ckTx, blob);
					for i:=1 to 80 do Add(ckTx, Damage(blob));
					Add(ckExtra, tx.Tx.Extra);
				end;
			for i:=1 to 40 do Add(ckExtra, Damage(stored.Block.Root.Miner.Tx.Extra));
			if stored.Block.HasRoot and (sample.Height mod 5=0)
			then
				begin
					Add(ckBlock, WithRingCt(stored.Block, 0, 0, 1, 0));
					Add(ckBlock, WithRingCt(stored.Block, 0, 1, 1, 0));
					Add(ckBlock, WithRingCt(stored.Block, 1, 1, 1, 0));
					Add(ckBlock, WithRingCt(stored.Block, 1, 3, 1, 4));
					Add(ckBlock, WithRingCt(stored.Block, 1, 2, 2, 3));
					Add(ckBlock, WithRingCt(stored.Block, 2, 2, 2, 3));
					Add(ckBlock, WithRingCt(stored.Block, 2, 1, 1, 0));
					Add(ckBlock, WithRingCt(stored.Block, 3, 1, 1, 0));
					// подписей больше, чем выходов: на таком блоке узлы до сборки 785 падали
					Add(ckBlock, WithRingCt(stored.Block, 2, 2, 1, 3));
					Add(ckBlock, WithRingCt(stored.Block, 2, 6, 1, 0));
					Add(ckBlock, WithRingCt(stored.Block, 1, 1, 0, 0));
					// меньше
					Add(ckBlock, WithRingCt(stored.Block, 2, 1, 2, 3));
					for i:=1 to 20 do Add(ckBlock, Damage(WithRingCt(stored.Block, 1, 1, 1, 2)));
				end;
		end;
	// Блок с 70 000 платежей: дерево такой ширины переполняло стек узлов до сборки 785
	stored:=ReadStored(Samples[High(Samples)].Data);
	SetLength(stored.Block.TxHashes, 70000);
	for i:=0 to High(stored.Block.TxHashes) do stored.Block.TxHashes[i]:=RndHash;
	w.Clear;
	stored.Block.Write(w);
	Add(ckBlock, w.ToBytes);
	// «разное» из ничего: метки, а за ними что попало
	for i:=1 to 3000 do
		begin
			w.Clear;
			for k:=0 to Integer(Rnd(6)) do
				begin
					w.Tag(Byte(Rnd(8)));
					case Rnd(5) of
						0: w.Raw(Pointer(RndBytes(32)), 32);
						1: w.Blob(RndBytes(Integer(Rnd(40))));
						2: w.Num(RndWide);
						3:
							begin
								w.Num(33);
								w.Num(Rnd(20));
								w.Raw(Pointer(RndBytes(32)), 32);
							end;
						4: w.Raw(Pointer(Copy(RndBytes(0)+[0, 0, 0, 0], 0, Integer(Rnd(5)))), 0);
					end;
				end;
			extra:=w.ToBytes;
			if Rnd(4)=0
			then
				begin
					// набивка: вокруг предела в 255 нулей
					n:=Length(extra);
					SetLength(extra, n+240+Integer(Rnd(30)));
					FillChar(extra[n], Length(extra)-n, 0);
				end;
			Add(ckExtra, extra);
		end;

	// деньги
	for i:=1 to 6000 do
		begin
			w.Clear;
			Put64(w, Rnd(4)*Rnd(1500000));                             // середина размеров
			if Rnd(2)=0 then Put64(w, Rnd(5000)) else Put64(w, Rnd(6000000));
			if Rnd(20)=0 then Put64(w, MONEY_SUPPLY+Rnd(3)-1) else Put64(w, Rnd(MONEY_SUPPLY));
			Put64(w, RndWide shr 8);
			Put32(w, RndHeight);
			w.Hash(RndLuckyHash);
			Add(ckReward, w.ToBytes, Rnd(3)=0);
		end;
	// размер у самой границы штрафа и у самого предела
	for i:=1 to 400 do
		begin
			w.Clear;
			time:=1048576+Rnd(1500000);
			Put64(w, time);
			case i mod 6 of
				0: Put64(w, time-1);
				1: Put64(w, time);
				2: Put64(w, time+1);
				3: Put64(w, time+2);
				4: Put64(w, 2*time);
				5: Put64(w, 2*time+1);
			end;
			Put64(w, Rnd(MONEY_SUPPLY));
			Put64(w, Rnd(1000));
			Put32(w, RndHeight);
			w.Hash(RndLuckyHash);
			Add(ckReward, w.ToBytes, Rnd(3)=0);
		end;
	for i:=1 to 1000 do
		begin
			w.Clear;
			time:=RndWide shr 1;
			work:=RndWide shr 2;
			Put64(w, time+Rnd(3)-1+Rnd(2)*Rnd(work+2));
			Put64(w, time);
			Put64(w, work);
			Put32(w, RndHeight);
			Add(ckRewardRight, w.ToBytes, Rnd(3)=0);
		end;
	for i:=1 to 500 do
		begin
			w.Clear;
			Put32(w, RndHeight);
			Add(ckUnlock, w.ToBytes, Rnd(3)=0);
			w.Clear;
			Put64(w, RndHeight);
			Add(ckMaxSize, w.ToBytes);
		end;

	// сложность: сеть ровная, сеть с простоями, времена вразброс, числа у края
	for i:=1 to 6000 do
		begin
			w.Clear;
			isTest:=Rnd(4)=0;
			Put32(w, RndHeight);
			n:=Integer(Rnd(381));
			if Rnd(3)=0 then n:=Integer(Rnd(5));
			Put32(w, n);
			time:=1509000000+Rnd(400000000);
			for k:=1 to n do
				begin
					case i mod 4 of
						0: Inc(time, 20);
						1: Inc(time, Rnd(240));
						2: if Rnd(30)=0 then Inc(time, Rnd(100000)) else Inc(time, Rnd(40));
						3: Inc(time, Rnd(200)-90);
					end;
					if Rnd(3000)=0 then Put64(w, RndWide) else Put64(w, time);
				end;
			work:=RndWide shr 1;
			for k:=1 to n do
				begin
					case i mod 5 of
						0: Inc(work, 1+Rnd(3));
						1, 2: Inc(work, 1+Rnd(200000));
						3: Inc(work, RndWide shr 9);
						4: Inc(work, RndWide);
					end;
					Put64(w, work);
				end;
			Add(ckDifficulty, w.ToBytes, isTest);
		end;
	// После перехода: самое позднее время — у самого края окна, на один блок ближе и дальше; и сложность, которая не помещается в 64 бита
	for i:=1 to 600 do
		begin
			w.Clear;
			Put32(w, FORK_HEIGHT_MAIN+1+UInt32(Rnd(1000)));
			n:=62+Integer(Rnd(20));
			Put32(w, n);
			time:=1800000000;
			at:=n-1-FORK_TIME_WINDOW+Integer(Rnd(4))-2;
			for k:=0 to n-1 do
				if k=at then Put64(w, time+1000) else Put64(w, time+UInt64(k)+Rnd(2)*UInt64(Ord(k=n-1))*Rnd(3000));
			for k:=0 to n-2 do Put64(w, UInt64(k));
			if i mod 2=0 then Put64(w, UInt64(n)+Rnd(1000000)) else Put64(w, UInt64(n-2)-1-Rnd(High(UInt64) div 8));
			Add(ckDifficulty, w.ToBytes);
		end;
	for i:=1 to 3000 do
		begin
			w.Clear;
			hash:=RndHash;
			for k:=31 downto 32-Integer(Rnd(10)) do hash.Bytes[k]:=0;
			w.Hash(hash);
			case Rnd(10) of
				0: Put64(w, Rnd(3));
				1: Put64(w, High(UInt64)-Rnd(3));
			else
				Put64(w, RndWide);
			end;
			Add(ckEnough, w.ToBytes);
		end;
	for i:=1 to 1000 do
		begin
			w.Clear;
			n:=Integer(Rnd(101));
			Put32(w, n);
			for k:=1 to n do Put64(w, RndWide);
			Add(ckMedian, w.ToBytes);
		end;

	// деревья
	for i:=1 to 700 do
		begin
			w.Clear;
			n:=i;
			if i>130 then n:=1+Integer(Rnd(600));
			Put32(w, n);
			for k:=1 to n do w.Hash(RndHash);
			Add(ckTree, w.ToBytes);
			w.Clear;
			n:=Integer(Rnd(20));
			Put32(w, n);
			for k:=1 to n+1 do w.Hash(RndHash);
			w.Tag(Byte(Rnd(2)));
			w.Hash(RndHash);
			Add(ckBranch, w.ToBytes);
		end;
	MakeCryptoCases;
	MakeMessageCases;
	MakeAddressCases;
end;
//----------------------------------------------------------------------------------------------------------------------
// НАШИ ОТВЕТЫ
//----------------------------------------------------------------------------------------------------------------------
procedure AnswerBlock(const _Data: TBytes; var _Out: TzWriter);
var
	r: TzReader;
	w: TzWriter;
	block: TzBlock;
	isRead: Boolean;
begin
	r:=TzReader.Create(_Data);
	isRead:=False;
	try
		block.Read(r);
		isRead:=r.IsEnd;
	except
		on EzBroken do ;
	end;
	_Out.Tag(Ord(isRead));
	if not isRead then Exit;
	_Out.Hash(block.Hash);
	_Out.Hash(HashOf(block.WorkData));
	// версию ноль C++-узел отсеивает в той же проверке, у нас это делает BlockVersion
	_Out.Tag(Ord((block.Major>0) and block.IsNamedByRoot));
	Put64(_Out, block.RootSize);
	Put32(_Out, block.Height);
	w.Clear;
	block.Write(w);
	_Out.Tag(Ord(w.IsSame(Pointer(_Data), Length(_Data))));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure AnswerTx(const _Data: TBytes; var _Out: TzWriter);
var
	r: TzReader;
	w: TzWriter;
	tx: TzTx;
	isRead: Boolean;
	i: Integer;
	number: UInt32;
begin
	r:=TzReader.Create(_Data);
	isRead:=False;
	try
		tx.Read(r);
		isRead:=r.IsEnd;
	except
		on EzBroken do ;
	end;
	_Out.Tag(Ord(isRead));
	if not isRead then Exit;
	_Out.Hash(tx.Hash);
	_Out.Hash(tx.PrefixHash);
	w.Clear;
	tx.Write(w);
	_Out.Tag(Ord(w.IsSame(Pointer(_Data), Length(_Data))));
	_Out.Tag(Ord(TxFault(tx)=''));
	_Out.Tag(Ord(HasRepeatInRing(tx)));
	w.Clear;
	for i:=0 to High(tx.Inputs) do
		if tx.Inputs[i].Kind=ikCoin then
			for number in tx.Inputs[i].Ring do Put32(w, number);
	_Out.Hash(w.ToHash);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure AnswerExtra(const _Data: TBytes; var _Out: TzWriter);
var
	extra: TzExtra;
	field: TzExtraField;
begin
	extra:=TzExtra.Parse(_Data);
	_Out.Tag(Ord(extra.IsWhole));
	for field in extra.Fields do
		begin
			_Out.Tag(Ord(field.Kind));
			case field.Kind of
				ekPadding, ekLifetime: Put64(_Out, field.Number);
				ekKey: _Out.Hash(field.Hash);
				ekNonce, ekMessage:
					begin
						Put32(_Out, Length(field.Data));
						_Out.Raw(Pointer(field.Data), Length(field.Data));
					end;
				ekMergeMark:
					begin
						Put64(_Out, field.Number);
						_Out.Hash(field.Hash);
					end;
			end;
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure AnswerRing(var _R: TzReader; var _Out: TzWriter);
var
	count: UInt32;
	message, image: TzHash;
	keys: TArray<TzHash>;
	signatures: TArray<TzSignature>;
begin
	_R.Raw(@count, 4);
	message:=_R.Hash;
	image:=_R.Hash;
	SetLength(keys, count);
	_R.Raw(Pointer(keys), 32*count);
	SetLength(signatures, count);
	_R.Raw(Pointer(signatures), 64*count);
	_Out.Tag(Ord(IsRingRight(message, image, keys, signatures)));
end;
//----------------------------------------------------------------------------------------------------------------------
function LastHash(_Which: Byte; const _Data: TBytes): TBytes;
begin
	case _Which of
		0: Result:=zBlake256(_Data);
		1: Result:=zGroestl256(_Data);
		2: Result:=zJh256(_Data);
	else
		Result:=zSkein256(_Data);
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure AnswerWork(var _R: TzReader; var _Out: TzWriter);
var
	difficulty: UInt64;
	block: TzBlock;
	hash: TzHash;
	isDone: Boolean;
begin
	_R.Raw(@difficulty, 8);
	try
		block.Read(_R);
	except
		on EzBroken do
			begin
				// первые блоки, у которых внешнего нет: версия 5 его требует
				_Out.Tag(0);
				Exit;
			end;
	end;
	isDone:=Work.IsDone(block, difficulty, hash);
	_Out.Tag(1);
	_Out.Tag(Ord(isDone));
	_Out.Hash(hash);
end;
//----------------------------------------------------------------------------------------------------------------------
// Прочесть посылку и написать её заново. Номер, вопрос это или ответ, и байты
procedure AnswerMessage(const _Data: TBytes; var _Out: TzWriter);
var
	command: UInt32;
	isAnswer: Boolean;
	data: TBytes;
begin
	Move(_Data[0], command, 4);
	isAnswer:=_Data[4]<>0;
	data:=Copy(_Data, 5);
	try
		case command of
			MSG_HELLO: if isAnswer then data:=TzHelloAnswer.Read(data).Write else data:=TzHello.Read(data).Write;
			MSG_COMPARE: if isAnswer then data:=TzCompareAnswer.Read(data).Write else data:=TzCompare.Read(data).Write;
			MSG_PING: data:=TzPingAnswer.Read(data).Write;
			MSG_NEW_BLOCK: data:=TzNewBlock.Read(data).Write;
			MSG_NEW_TXS: data:=TzNewTxs.Read(data).Write;
			MSG_ASK_BLOCKS: data:=TzAskBlocks.Read(data).Write;
			MSG_BLOCKS: data:=TzBlocks.Read(data).Write;
			MSG_ASK_CHAIN: data:=TzAskChain.Read(data).Write;
			MSG_CHAIN: data:=TzChainPart.Read(data).Write;
			MSG_ASK_POOL: data:=TzAskPool.Read(data).Write;
		end;
		_Out.Tag(1);
		_Out.Raw(Pointer(data), Length(data));
	except
		on EzBroken do _Out.Tag(0);
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure Answer(const _Case: TCase; var _Out: TzWriter);
var
	address: TzAddress;
	tx: TzTx;
	r: TzReader;
	//------------------------------------------------------------------------------------------------------------------
	function Get64: UInt64;
	begin
		r.Raw(@Result, 8);
	end;
	//------------------------------------------------------------------------------------------------------------------
	function Get32: UInt32;
	begin
		r.Raw(@Result, 4);
	end;
	//------------------------------------------------------------------------------------------------------------------
	function GetMany(_Count: Integer): TArray<UInt64>;
	begin
		SetLength(Result, _Count);
		r.Raw(Pointer(Result), 8*_Count);
	end;
	//------------------------------------------------------------------------------------------------------------------
	function GetHashes(_Count: Integer): TArray<TzHash>;
	begin
		SetLength(Result, _Count);
		r.Raw(Pointer(Result), 32*_Count);
	end;
	//------------------------------------------------------------------------------------------------------------------
var
	a, b, c, d: UInt64;
	height: UInt32;
	n: Integer;
	hash, path: TzHash;
	times, works: TArray<UInt64>;
	hashes: TArray<TzHash>;
	reward: TzReward;
	hasPath, isRight: Boolean;
	point: TzPoint;
	signature: TzSignature;
begin
	ForkHeight:=FORK_HEIGHT_MAIN;
	if _Case.IsTest then UseTestNetwork;
	_Out.Clear;
	r:=TzReader.Create(_Case.Data);
	case _Case.Kind of
		ckBlock: AnswerBlock(_Case.Data, _Out);
		ckTx: AnswerTx(_Case.Data, _Out);
		ckExtra: AnswerExtra(_Case.Data, _Out);
		ckReward:
			begin
				a:=Get64;
				b:=Get64;
				c:=Get64;
				d:=Get64;
				height:=Get32;
				isRight:=FindReward(height, b, a, c, d, r.Hash, reward);
				_Out.Tag(Ord(isRight));
				Put64(_Out, reward.Due);
				Put64(_Out, reward.NewCoins);
			end;
		ckDifficulty:
			begin
				height:=Get32;
				n:=Get32;
				times:=GetMany(n);
				works:=GetMany(n);
				Put64(_Out, NextDifficulty(height, times, works));
			end;
		ckMaxSize: Put64(_Out, MaxBlockSize(Get64));
		ckTree:
			begin
				n:=Get32;
				_Out.Hash(TreeRoot(GetHashes(n)));
				Put32(_Out, TreeDepth(n));
			end;
		ckBranch:
			begin
				n:=Get32;
				hashes:=GetHashes(n);
				hash:=r.Hash;
				hasPath:=r.Tag<>0;
				path:=r.Hash;
				if hasPath then _Out.Hash(RootFromBranch(hashes, hash, @path)) else _Out.Hash(RootFromBranch(hashes, hash));
			end;
		ckEnough:
			begin
				hash:=r.Hash;
				_Out.Tag(Ord(IsHashEnough(hash, Get64)));
			end;
		ckRewardRight:
			begin
				a:=Get64;
				b:=Get64;
				c:=Get64;
				_Out.Tag(Ord(IsRewardRight(Get32, a, b, c)));
			end;
		ckUnlock:
			begin
				height:=Get32;
				Put64(_Out, RewardUnlock(height));
				Put32(_Out, MaturityAt(height));
				Put32(_Out, BlockSeconds(height));
			end;
		ckMedian: Put64(_Out, MedianOf(GetMany(Get32)));
		ckKey:
			begin
				hash:=r.Hash;
				_Out.Tag(Ord(IsPoint(hash)));
				_Out.Tag(Ord(IsInMainGroup(hash)));
			end;
		ckHashToPoint: _Out.Hash(WritePoint(HashToPoint(r.Hash)));
		ckProducts:
			begin
				hash:=ScalarOf(r.Hash);
				isRight:=ReadPoint(r.Hash, point);
				path:=ScalarOf(r.Hash);
				_Out.Tag(Ord(isRight));
				if isRight then _Out.Hash(WritePoint(TwoProducts(hash, MultiplesOf(point), path, BaseMultiples)));
			end;
		ckRing: AnswerRing(r, _Out);
		ckSignature:
			begin
				hash:=r.Hash;
				path:=r.Hash;
				r.Raw(@signature, SizeOf(signature));
				_Out.Tag(Ord(IsSignatureRight(hash, path, signature)));
			end;
		ckCryptoNight: _Out.Hash(CryptoNight.Hash(_Case.Data));
		ckArgon2:
			begin
				n:=Get32;
				_Out.Hash(Argon2.Hash(Copy(_Case.Data, 4), n));
			end;
		ckLastHash: _Out.Raw(Pointer(LastHash(_Case.Data[0], Copy(_Case.Data, 1))), 32);
		ckWork: AnswerWork(r, _Out);
		ckMessage: AnswerMessage(_Case.Data, _Out);
		ckAddress:
			begin
				isRight:=TzAddress.TryParse(TEncoding.ANSI.GetString(_Case.Data), address);
				_Out.Tag(Ord(isRight));
				if not isRight then Exit;
				_Out.Hash(address.Spend);
				_Out.Hash(address.View);
			end;
		ckGather:
			begin
				tx.Read(r);
				_Out.Tag(Ord(IsGathering(tx, tx.Size)));
			end;
	end;
	ForkHeight:=FORK_HEIGHT_MAIN;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure WriteCases(const _FileName: string);
var
	f: TFileStream;
	i: Integer;
	kind: Byte;
	size: UInt32;
begin
	f:=TFileStream.Create(_FileName, fmCreate);
	try
		for i:=0 to CaseCount-1 do
			begin
				kind:=Ord(Cases[i].Kind);
				if Cases[i].IsTest then kind:=kind or $80;
				size:=Length(Cases[i].Data);
				f.WriteBuffer(kind, 1);
				f.WriteBuffer(size, 4);
				if size>0 then f.WriteBuffer(Cases[i].Data[0], size);
			end;
	finally
		f.Free;
	end;
	Writeln('Cases ', CaseCount);
end;
//----------------------------------------------------------------------------------------------------------------------
function AnswersHash: TzHash;
var
	i: Integer;
	answer_, all: TzWriter;
begin
	all.Clear;
	for i:=0 to CaseCount-1 do
		begin
			Answer(Cases[i], answer_);
			all.Blob(answer_.ToBytes);
		end;
	Result:=all.ToHash;
end;
//----------------------------------------------------------------------------------------------------------------------
// Ответы C++-узла по одному
procedure Compare(const _FileName: string);
var
	data, theirs, mine: TBytes;
	r: TzReader;
	size: UInt32;
	i: Integer;
	w: TzWriter;
	counts, wrong, accepted: array[TCaseKind] of Integer;
	kind: TCaseKind;
begin
	data:=TFile.ReadAllBytes(_FileName);
	r:=TzReader.Create(data);
	FillChar(counts, SizeOf(counts), 0);
	FillChar(wrong, SizeOf(wrong), 0);
	FillChar(accepted, SizeOf(accepted), 0);
	for i:=0 to CaseCount-1 do
		begin
			kind:=Cases[i].Kind;
			r.Raw(@size, 4);
			theirs:=nil;
			SetLength(theirs, size);
			r.Raw(Pointer(theirs), size);
			Answer(Cases[i], w);
			mine:=w.ToBytes;
			Inc(counts[kind]);
			if (theirs<>nil) and (theirs[0]=1) then Inc(accepted[kind]);
			if (Length(mine)<>Length(theirs)) or ((mine<>nil) and not CompareMem(Pointer(mine), Pointer(theirs), Length(mine)))
			then
				begin
					Inc(wrong[kind]);
					if wrong[kind]<=3
					then
						begin
							Writeln('  case ', i, ', ', KIND_NAMES[kind], ', test network ', Cases[i].IsTest);
							Writeln('    question ', Copy(BytesToHex(Cases[i].Data), 1, 200));
							Writeln('    mine     ', Copy(BytesToHex(mine), 1, 200));
							Writeln('    theirs   ', Copy(BytesToHex(theirs), 1, 200));
						end;
				end;
		end;
	for kind:=ckBlock to High(TCaseKind) do
		Writeln(Format('%-26s cases %6d, first byte is one %6d, different %d', [KIND_NAMES[kind], counts[kind], accepted[kind], wrong[kind]]));
	for kind:=ckBlock to High(TCaseKind) do Check(wrong[kind]=0, KIND_NAMES[kind]+' differ from the C++ node');
	Check(r.IsEnd, 'the answers are for other cases');
	Writeln('ETALON = ''', AnswersHash.ToHex, '''');
end;
//----------------------------------------------------------------------------------------------------------------------
// ПРОВЕРКИ
//----------------------------------------------------------------------------------------------------------------------
procedure TestHashes;
var
	w: TzWriter;
	i, k: Integer;
	hash: TzHash;
	hashes: TzHashSet;
	isRight: Boolean;
begin
	// известные значения Keccak-256
	Check(HashOf(nil).ToHex='c5d2460186f7233c927e7db2dcc703c0e500b653ca82273b7bfad8045d85a470', 'hash of nothing');
	Check(HashOf(TEncoding.ASCII.GetBytes('abc')).ToHex='4e03657aea45a94fc7d47ba826c8d667c0d1e6e33a64a036ec44f58fa12d6c45', 'hash of abc');
	Check(GenesisHash.ToHex='f7657c92a306c22f1546beb2d1819c9b85696d1ba35dfa5ec423276462e25c86', 'the first block');
	Check(TzHash.FromHex(GenesisHash.ToHex)=GenesisHash, 'a hash as a text and back');
	Check(not TzHash.TryFromHex(Copy(GenesisHash.ToHex, 2, 64), hash) and not TzHash.TryFromHex('g'+Copy(GenesisHash.ToHex, 2, 63), hash), 'not a hash');

	hashes:=TzHashSet.Create;
	try
		isRight:=True;
		for i:=0 to 99999 do
			begin
				k:=i;
				if not hashes.Add(HashOf(@k, 4)) then isRight:=False;
			end;
		for i:=0 to 99999 do
			begin
				k:=i;
				if hashes.Add(HashOf(@k, 4)) or not hashes.Has(HashOf(@k, 4)) then isRight:=False;
				k:=-1-i;
				if hashes.Has(HashOf(@k, 4)) then isRight:=False;
			end;
		Check(isRight and (hashes.Count=100000), 'the set of hashes');
	finally
		hashes.Free;
	end;

	isRight:=True;
	for i:=0 to 20000 do
		begin
			w.Clear;
			hash.Words[0]:=RndWide;
			w.Num(hash.Words[0]);
			if (w.Size<>NumSize(hash.Words[0])) or (TzReader.Create(w.ToBytes).Num64<>hash.Words[0]) then isRight:=False;
		end;
	Check(isRight, 'numbers are written and read');
end;
//----------------------------------------------------------------------------------------------------------------------
// Отвергнуть должен и TzReader, и память не раздуть
function IsBroken(const _Hex: string; _Bits: Integer): Boolean;
var
	r: TzReader;
	data: TBytes;
begin
	data:=HexToBytes(_Hex);
	r:=TzReader.Create(data);
	Result:=False;
	try
		case _Bits of
			8: r.Num8;
			32: r.Num32;
			64: r.Num64;
			0: r.Hashes;
		end;
	except
		on EzBroken do Result:=True;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TestNumbers;
begin
	Check(not IsBroken('ff01', 8) and IsBroken('8002', 8) and IsBroken('ff', 8), 'numbers of 8 bits');
	Check(not IsBroken('ffffffff0f', 32) and IsBroken('ffffffff10', 32), 'numbers of 32 bits');
	Check(not IsBroken('ffffffffffffffffff01', 64) and IsBroken('ffffffffffffffffff02', 64), 'numbers of 64 bits');
	Check(IsBroken('8000', 64) and IsBroken('ff8000', 64) and not IsBroken('00', 64), 'extra zeros');
	Check((GrownCount(0, 5)=5) and (GrownCount(0, 1000000)=64) and (GrownCount(64, 1000000)=192) and (GrownCount(64, 70)=70), 'a list grows by degrees');
	Check(IsBroken('80808080', 0) and IsBroken('ffffffff0f', 0) and IsBroken('01aa', 0), 'a list longer than the data');
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TestMoney;
var
	hash: TzHash;
	reward: TzReward;
begin
	Check(MoneyToStr(0)='0.000000', 'no money');
	Check(MoneyToStr(1)='0.000001', 'the smallest sum');
	Check(MoneyToStr(UInt64(1234567890123456))='1 234 567 890.123456', 'a big sum: '+MoneyToStr(UInt64(1234567890123456)));
	Check((NumberToStr(999)='999') and (NumberToStr(1000)='1 000') and (NumberToStr(High(UInt64))='18 446 744 073 709 551 615'), 'thousands');
	// с блока перехода за сутки выходит столько же: награда в шесть раз больше, блоков в шесть раз меньше
	hash:=HashOf(nil);
	Check(FindReward(FORK_HEIGHT_MAIN-1, 1000, 0, 100, 0, hash, reward), 'the last reward before the fork');
	Check(BaseReward(FORK_HEIGHT_MAIN, 100, hash)=6*reward.NewCoins, 'the reward after the fork');
end;
//----------------------------------------------------------------------------------------------------------------------
// Платежи, в которых нарушено ровно одно
procedure TestRules;
var
	good, bad: TzTx;
	//------------------------------------------------------------------------------------------------------------------
	procedure Copy_;
	var
		w: TzWriter;
		r: TzReader;
		data: TBytes;
	begin
		w.Clear;
		good.Write(w);
		data:=w.ToBytes;
		r:=TzReader.Create(data);
		bad.Read(r);
	end;
	//------------------------------------------------------------------------------------------------------------------
	procedure Expect(const _Text: string);
	begin
		Check(TxFault(bad)=_Text, Format('"%s" instead of "%s"', [TxFault(bad), _Text]));
		Copy_;
	end;
	//------------------------------------------------------------------------------------------------------------------
var
	sample: TSample;
	stored: TzStoredBlock;
	book: TzCoinBook;
	input: TzInput;
	keys: TArray<TzHash>;
	k1, k2, k3: TzHash;
	outputs: TArray<TzOutput>;
	i: Integer;
begin
	k1:=RndKey;
	k2:=RndKey;
	k3:=RndKey;
	for sample in Samples do
		begin
			stored:=ReadStored(sample.Data);
			for i:=1 to High(stored.Txs) do
				if (Length(stored.Txs[i].Tx.Inputs)>1) and (Length(stored.Txs[i].Tx.Outputs)>1) then good:=stored.Txs[i].Tx;
			Check(MinerTxFault(stored.Block.Miner, sample.Height)='', 'a good miner at '+UIntToStr(sample.Height));
			Check(MinerTxFault(stored.Block.Miner, sample.Height+1)<>'', 'the miner names another height');
		end;
	Check(Length(good.Inputs)>1, 'there is a transaction to spoil');
	Copy_;
	Expect('');
	bad.Inputs:=nil;
	Expect('a transaction without inputs');
	bad.Inputs[0].Kind:=ikMined;
	Expect('coins from nothing in an ordinary transaction');
	bad.Inputs[0].Kind:=ikShared;
	Expect('a shared input in an old transaction');
	bad.Version:=2;
	bad.Inputs[0].Kind:=ikShared;
	Expect('');
	bad.Version:=2;
	bad.Inputs[0].Kind:=ikShared;
	bad.Inputs[0].Term:=1;
	Expect('a deposit');
	bad.Version:=2;
	bad.Outputs[0].Kind:=okShared;
	bad.Outputs[0].Term:=1;
	Expect('a deposit');
	bad.Outputs[0].Kind:=okShared;
	Expect('a shared output in an old transaction');
	bad.Version:=2;
	bad.Outputs[0].Kind:=okShared;
	bad.Outputs[0].Keys:=[k1, TzHash.FromHex(STRANGE_KEYS[8])];
	Expect('a key that is not a point of the curve');
	bad.Version:=2;
	bad.Outputs[0].Kind:=okShared;
	bad.Outputs[0].Needed:=1;
	Expect('a shared output needs more signatures than it has keys');
	bad.Outputs[0].Amount:=0;
	Expect('an output of nothing');
	bad.Outputs[0].Key:=TzHash.FromHex(STRANGE_KEYS[8]);
	Expect('a key that is not a point of the curve');
	bad.Outputs[0].Key:=bad.Outputs[1].Key;
	Expect('the same key in two outputs');
	Inc(bad.Outputs[0].Amount, bad.InputSum);
	Expect('more coins come out than go in');
	bad.Outputs[0].Amount:=High(UInt64);
	Expect('the sum of the outputs is too big');
	bad.Inputs[0].Amount:=High(UInt64);
	Expect('the sum of the inputs is too big');
	bad.Inputs[0].KeyImage:=bad.Inputs[1].KeyImage;
	Expect('the same coin twice in one transaction');
	// много выходов ищут повтор другим способом
	SetLength(bad.Outputs, 60);
	for i:=0 to High(bad.Outputs) do
		begin
			bad.Outputs[i].Kind:=okCoin;
			bad.Outputs[i].Amount:=1;
			bad.Outputs[i].Key:=RndKey;
		end;
	bad.Inputs[0].Amount:=1000;
	outputs:=Copy(bad.Outputs);
	Expect('');
	bad.Inputs[0].Amount:=1000;
	bad.Outputs:=outputs;
	bad.Outputs[7].Key:=bad.Outputs[58].Key;
	Expect('the same key in two outputs');

	// кольца
	book:=TzMemoryBook.Create;
	try
		Check((book.AddCoin(5, 10, k1, 1)=0) and (book.AddCoin(5, 1800000000, k2, 1)=1) and (book.AddCoin(7, UInt64(1) shl 40, k3, 1)=0)
			and (book.AddCoin(5, 0, k3, 1)=2), 'numbers of coins');
		input:=Default(TzInput);
		input.Kind:=ikCoin;
		input.Amount:=5;
		Check(RingFault(input, book, 100, 0, keys)='an empty ring', 'an empty ring');
		input.Steps:=[0, 2];
		Check(RingFault(input, book, 10, 0, keys)='', 'a ripe coin');
		Check((Length(keys)=2) and (keys[0]=k1) and (keys[1]=k3), 'keys of the ring');
		Check(RingFault(input, book, 9, 0, keys)='a ring names a coin that is still locked', 'a coin that is locked by height');
		input.Steps:=[0, 1];
		Check(RingFault(input, book, 10, 1800000000-LOCK_SECONDS_AHEAD, keys)='', 'a coin that is not locked by time any more');
		Check(RingFault(input, book, 10, 1800000000-LOCK_SECONDS_AHEAD-1, keys)='a ring names a coin that is still locked', 'a coin locked by time');
		input.Steps:=[1, 2];
		Check(RingFault(input, book, 10, 1800000000, keys)='a ring names a coin that does not exist yet', 'a coin from the future');
		// шаг перескакивает через край 32 бит и возвращается к нулю: так же складывает C++-узел
		input.Steps:=[2, High(UInt32)-1];
		Check(RingFault(input, book, 10, 0, keys)='', 'a step around the edge');
		input.Amount:=7;
		input.Steps:=[0];
		Check(RingFault(input, book, 10, UInt64(1) shl 40, keys)='', 'a very long lock');
		Check(RingFault(input, book, 10, UInt64(1) shl 39, keys)<>'', 'a very long lock holds');
		input.Amount:=8;
		Check(RingFault(input, book, 10, 0, keys)<>'', 'no such sum');
		Check(book.Spend(HashOf(nil)) and not book.Spend(HashOf(nil)), 'a coin is spent once');
	finally
		book.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// С какой высоты образ с вредной добавкой — уже отказ
procedure TestImages;
var
	input: TzInput;
	key, strange: TzPoint;
	keys: TArray<TzHash>;
	signs: TArray<TzSignature>;
	message: TzHash;
	r: TzReader;
begin
	r:=TzReader.Create(Signed[0].Data);
	r.Skip(4);
	message:=r.Hash;
	input:=Default(TzInput);
	input.Kind:=ikCoin;
	input.KeyImage:=r.Hash;
	keys:=[r.Hash];
	SetLength(signs, 1);
	r.Raw(@signs[0], SizeOf(TzSignature));
	Check(RingSignatureFault(input, keys, signs, message, 14000000)='', 'a good ring');
	Check(RingSignatureFault(input, keys, signs, keys[0], 14000000)='a wrong ring signature', 'a ring for another message');
	Check(ReadPoint(input.KeyImage, key) and ReadPoint(TzHash.FromHex(STRANGE_KEYS[9]), strange), 'points');
	input.KeyImage:=WritePoint(PointAdd(key, strange));
	Check(RingSignatureFault(input, keys, signs, message, 385001)='a forged key image', 'a forged image is refused');
	Check(RingSignatureFault(input, keys, signs, message, 385000)<>'a forged key image', 'a forged image was not looked at');
end;
//----------------------------------------------------------------------------------------------------------------------
// Общая монета на три ключа, нужны две подписи. Подписи одного сообщения сделал C++-узел (последние три в signed.bin)
procedure TestShared;
var
	book: TzCoinBook;
	coin, other: TzSharedCoin;
	input: TzInput;
	r: TzReader;
	keys: TArray<TzHash>;
	signs: TArray<TzSignature>;
	message: TzHash;
	i: Integer;
begin
	SetLength(keys, 3);
	SetLength(signs, 3);
	for i:=0 to 2 do
		begin
			r:=TzReader.Create(Signed[High(Signed)-2+i].Data);
			message:=r.Hash;
			keys[i]:=r.Hash;
			r.Raw(@signs[i], SizeOf(TzSignature));
			Check(IsSignatureRight(message, keys[i], signs[i]), 'a right signature');
		end;
	book:=TzMemoryBook.Create;
	try
		Check((book.AddShared(9, 50, keys, 2)=0) and (book.AddShared(9, 0, keys, 1)=1), 'numbers of shared coins');
		Check(not book.FindShared(9, 2, other) and not book.FindShared(8, 0, other), 'there are no such shared coins');
		Check(book.FindShared(9, 0, coin), 'the shared coin is found');
		Check(AreSharedSignaturesRight(coin, [signs[0], signs[1]], message), 'signatures of the first and the second');
		Check(AreSharedSignaturesRight(coin, [signs[0], signs[2]], message), 'signatures of the first and the third');
		Check(not AreSharedSignaturesRight(coin, [signs[2], signs[0]], message), 'signatures in a wrong order');
		Check(not AreSharedSignaturesRight(coin, [signs[1], signs[1]], message), 'the same signature twice');
		Check(not AreSharedSignaturesRight(coin, [signs[0], signs[1]], keys[0]), 'signatures of another message');
		input:=Default(TzInput);
		input.Kind:=ikShared;
		input.Amount:=9;
		input.Signers:=2;
		Check(SharedFault(input, book, 50, 0, other)='', 'a good shared coin');
		Check(SharedFault(input, book, 49, 0, other)='a shared coin that is still locked', 'a locked shared coin');
		input.Index:=7;
		Check(SharedFault(input, book, 50, 0, other)='a shared coin that does not exist yet', 'no shared coin');
		input.Index:=0;
		input.Signers:=1;
		Check(SharedFault(input, book, 50, 0, other)='a wrong number of signatures of a shared coin', 'too few signatures');
		input.Signers:=2;
		book.SpendShared(9, 0);
		Check(SharedFault(input, book, 50, 0, other)='a shared coin is spent twice', 'a spent shared coin');
	finally
		book.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// Арифметика по модулю p против медленной: ассемблер против умножения в столбик и деления по одному биту
//----------------------------------------------------------------------------------------------------------------------
type
	TLong = array[0..15] of UInt32;
//----------------------------------------------------------------------------------------------------------------------
function SlowRest(const _A: TLong): TzField;
var
	bit, i: Integer;
	carry, next: UInt64;
begin
	Result:=FieldOfInt(0);
	for bit:=511 downto 0 do
		begin
			carry:=(_A[bit shr 5] shr (bit and 31)) and 1;
			for i:=0 to 3 do
				begin
					next:=Result[i] shr 63;
					Result[i]:=Result[i] shl 1 or carry;
					carry:=next;
				end;
			// остаток меньше 2p, поэтому вычесть p надо не больше раза; это умеет Reduced, она без ассемблера
			Result:=Reduced(Result);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
function SlowMul(const _A, _B: TzField): TzField;
var
	a, b: array[0..7] of UInt32;
	r: TLong;
	i, k: Integer;
	t: UInt64;
begin
	Move(_A, a, 32);
	Move(_B, b, 32);
	FillChar(r, SizeOf(r), 0);
	for i:=0 to 7 do
		begin
			t:=0;
			for k:=0 to 7 do
				begin
					t:=t+UInt64(a[i])*b[k]+r[i+k];
					r[i+k]:=UInt32(t);
					t:=t shr 32;
				end;
			r[i+8]:=UInt32(t);
		end;
	Result:=SlowRest(r);
end;
//----------------------------------------------------------------------------------------------------------------------
function SlowAdd(const _A, _B: TzField): TzField;
var
	r, b: TLong;
	i: Integer;
	t: UInt64;
begin
	FillChar(r, SizeOf(r), 0);
	FillChar(b, SizeOf(b), 0);
	Move(_A, r, 32);
	Move(_B, b, 32);
	t:=0;
	for i:=0 to 15 do
		begin
			t:=t+r[i]+b[i];
			r[i]:=UInt32(t);
			t:=t shr 32;
		end;
	Result:=SlowRest(r);
end;
//----------------------------------------------------------------------------------------------------------------------
function IsSame(const _A, _B: TzField): Boolean;
begin
	Result:=CompareMem(@_A, @_B, SizeOf(TzField));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TestField;
const
	// Последние семь подобраны: на них перенос в умножении и в квадрате переливается второй раз. У случайных чисел шанс на это — один на 2^245
	EDGES_: array[0..28] of string = (
		'0000000000000000000000000000000000000000000000000000000000000000',
		'0100000000000000000000000000000000000000000000000000000000000000',
		'1200000000000000000000000000000000000000000000000000000000000000',
		'1300000000000000000000000000000000000000000000000000000000000000',
		'2500000000000000000000000000000000000000000000000000000000000000',
		'2600000000000000000000000000000000000000000000000000000000000000',
		'2700000000000000000000000000000000000000000000000000000000000000',
		'ecffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f',
		'edffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f',
		'eeffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f',
		'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f',
		'0000000000000000000000000000000000000000000000000000000000000080',
		'd9ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff',
		'daffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff',
		'dbffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff',
		'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff',
		'ffffffffffffffff000000000000000000000000000000000000000000000000',
		'0000000000000000ffffffffffffffffffffffffffffffffffffffffffffffff',
		'0000000000000000000000000000000000000000000000000100000000000000',
		'0b209401d7647e3f6f0a43f0bf3c6f8d37e4cef875ff0ce52649f916f492c0b0',
		'1fa9562daa4791bba973cbf8dad9c241237a4e2b9addaa84b432e1c9d9455b86',
		'15adebfe2334e1c92d274fce0a5f55a2c0419d918ca13935cd0c577fbcd45e9b',
		'a71bda597d093ec76ffbc971af6eb90bd820b6d94ffffc03509db8f44423427b',
		'a2e32a5be97cc2d2ac89c9dbfcf3e2d9a8f478b057bd0061aa7113f2f2dea695',
		'a77889681213728f4ab911ed919fd17854075d27745c0e57041732d403756d9f',
		'3d5b57a73128b4bcfc553e9b185f5373aea6e51a8113e06cf4e1276d295592e1',
		'66a92d3da0171569f8a6fcf95f4e4bdf938b683ea395ed8d274e00376d176dea',
		'18a203b387466815dcf86b1a426b0e6a988a5d43f3c3072c1e553f377b54df6b',
		'c25dfc4c78b997ea230794e5bd94f1956775a2bc0c3cf8d3e1aac0c884ab2094');
var
	values: TArray<TzField>;
	a, b, r, root: TzField;
	text: string;
	i, wrong: Integer;
begin
	values:=nil;
	for text in EDGES_ do values:=values+[TzField(TzHash.FromHex(text).Words)];
	for i:=1 to 15 do values:=values+[TzField(RndHash.Words)];
	wrong:=0;
	for a in values do
		begin
			FieldSquare(r, a);
			if not IsSame(Reduced(r), SlowMul(a, a)) then Inc(wrong);
			if not FieldIsZero(a) and not IsSame(FieldOfInt(1), SlowMul(a, FieldInverse(a))) then Inc(wrong);
			for b in values do
				begin
					FieldMul(r, a, b);
					if not IsSame(Reduced(r), SlowMul(a, b)) then Inc(wrong);
					FieldAdd(r, a, b);
					if not IsSame(Reduced(r), SlowAdd(a, b)) then Inc(wrong);
					FieldSub(r, a, b);
					if not IsSame(SlowAdd(r, b), Reduced(a)) then Inc(wrong);
				end;
			// корень есть ровно у одного из двух: у числа или у удвоенного
			if not FieldIsZero(a)
			then
				if RootOfRatio(a, FieldOfInt(1), root)=RootOfRatio(SlowAdd(a, a), FieldOfInt(1), r) then Inc(wrong)
				else if RootOfRatio(a, FieldOfInt(1), root) and not IsSame(SlowMul(root, root), Reduced(a)) then Inc(wrong);
		end;
	Check(wrong=0, 'arithmetic of the field, wrong '+IntToStr(wrong));
end;
//----------------------------------------------------------------------------------------------------------------------
// Кривая. Хеши ответов сняты C++-проектом со старого кода, на котором сеть работает с 2014 года (его tests\check_crypto.cpp); числа — те же
//----------------------------------------------------------------------------------------------------------------------
type
	TNumbers = record
		Seed, Count: UInt64;
		procedure Start(_Seed: UInt64);
		function Any: TzHash;
		function Scalar: TzHash;
		function Point: TzPoint;
	end;
//----------------------------------------------------------------------------------------------------------------------
function TimesBase(const _A: TzHash): TzPoint;
begin
	Result:=TwoProducts(TzHash.Zero, BaseMultiples, _A, BaseMultiples);
end;
//----------------------------------------------------------------------------------------------------------------------
function Times(const _A: TzHash; const _P: TzPoint): TzPoint;
begin
	Result:=TwoProducts(_A, MultiplesOf(_P), TzHash.Zero, BaseMultiples);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TNumbers.Start(_Seed: UInt64);
begin
	Seed:=_Seed;
	Count:=0;
end;
//----------------------------------------------------------------------------------------------------------------------
function TNumbers.Any: TzHash;
begin
	Inc(Count);
	Result:=HashOf(@Self, SizeOf(Self));
end;
//----------------------------------------------------------------------------------------------------------------------
function TNumbers.Scalar: TzHash;
begin
	Result:=ScalarOf(Any);
end;
//----------------------------------------------------------------------------------------------------------------------
function TNumbers.Point: TzPoint;
begin
	Result:=TimesBase(Scalar);
end;
//----------------------------------------------------------------------------------------------------------------------
// числа, где перенос идёт до конца или ответ не меньше модуля
function Edges: TArray<TzHash>;
var
	high_, middle, low: Integer;
	one: TzHash;
begin
	Result:=nil;
	for high_ in [$00, $7F, $80, $FF] do
		for middle in [$00, $FF] do
			begin
				low:=0;
				while low<256 do
					begin
						FillChar(one, SizeOf(one), middle);
						one.Bytes[0]:=Byte(low);
						one.Bytes[31]:=Byte(high_);
						Result:=Result+[one];
						if low=40 then Inc(low, 180) else Inc(low);
					end;
			end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TestCurve;
var
	numbers: TNumbers;
	digest: TzWriter;
	one, view, spend, spendKey, key, secret, derivation, number: TzHash;
	i, k: Integer;
	a, b, p: TzPoint;
	x, y: TzHash;
	w: TzWriter;
	//------------------------------------------------------------------------------------------------------------------
	procedure Expect(const _Hex, _What: string);
	begin
		Check(digest.ToHash.ToHex=_Hex, _What+' '+digest.ToHash.ToHex);
		digest.Clear;
	end;
	//------------------------------------------------------------------------------------------------------------------
	procedure Read(const _Key: TzHash);
	begin
		digest.Tag(Ord(ReadPoint(_Key, p)));
		if IsPoint(_Key) then digest.Hash(WritePoint(p));
	end;
	//------------------------------------------------------------------------------------------------------------------
	// C++ пишет такую точку дважды, в двух видах
	procedure Both(const _P: TzPoint);
	begin
		digest.Hash(WritePoint(_P));
		digest.Hash(WritePoint(_P));
	end;
	//------------------------------------------------------------------------------------------------------------------
	procedure ToPoint(const _Number: TzHash);
	begin
		p:=NumberToPoint(TzField(_Number.Words));
		digest.Hash(WritePoint(p));
		Both(PointDouble(PointDouble(PointDouble(p))));
	end;
	//------------------------------------------------------------------------------------------------------------------
	function Minus(const _P: TzPoint): TzPoint;
	begin
		Result:=_P;
		Result.X:=FieldNegative(_P.X);
		Result.T:=FieldNegative(_P.T);
	end;
	//------------------------------------------------------------------------------------------------------------------
var
	seed_, public_: TzEdKey;
	digest_: TzEdDigest;
	isRight: Boolean;
begin
	digest.Clear;
	numbers.Start(1);
	for one in Edges do Read(one);
	for i:=1 to 3000 do Read(numbers.Any);
	Expect('71f33b70cc5598f716ae4dde397607f5c4e3ab3bd0b0ad0d71cf8ed33c0e882e', 'keys are read and written');

	numbers.Start(2);
	for one in Edges do ToPoint(one);
	for i:=1 to 3000 do ToPoint(numbers.Any);
	Expect('5a9e12facc7131d94475f44c196fa7dc9fdd52d9003656d3175fad9978051426', 'a hash becomes a point');

	numbers.Start(3);
	for i:=1 to 1000 do
		begin
			a:=numbers.Point;
			b:=numbers.Point;
			digest.Hash(WritePoint(a));
			Both(PointAdd(a, b));
			Both(PointAdd(a, Minus(b)));
			Both(PointAdd(a, Minus(a)));
			x:=numbers.Scalar;
			y:=numbers.Scalar;
			digest.Hash(WritePoint(Times(x, a)));
			digest.Hash(WritePoint(TwoProducts(x, MultiplesOf(a), y, BaseMultiples)));
			p:=TwoProducts(x, MultiplesOf(a), y, MultiplesOf(b));
			digest.Hash(WritePoint(p));
			Both(PointDouble(p));
		end;
	Expect('a0880e8a534bd13a126a743dc3da416ea266fa8fab565f522aba90e6cb66bbdf', 'points are added and multiplied');

	numbers.Start(4);
	a:=numbers.Point;
	for i:=0 to 299 do
		begin
			x:=TzHash.Zero;
			if i<45 then x.Bytes[0]:=Byte(i) else x.Bytes[(i-45) div 8]:=1 shl ((i-45) mod 8);
			digest.Hash(WritePoint(TimesBase(x)));
			digest.Hash(WritePoint(Times(x, a)));
			digest.Hash(WritePoint(TwoProducts(x, MultiplesOf(a), x, BaseMultiples)));
		end;
	Expect('cd8bcbefe9f68ddb5d3ab24846842ee6ee032ed3942845ebfa120652733a51f5', 'small and strange factors');

	// Одноразовые ключи: как отправитель делает ключ монеты, а получатель находит его и образ
	numbers.Start(5);
	isRight:=True;
	for i:=0 to 499 do
		begin
			view:=numbers.Scalar;
			spend:=numbers.Scalar;
			spendKey:=WritePoint(TimesBase(spend));
			// общий секрет: 8·a·B, где a знает один, а B — ключ другого
			ReadPoint(spendKey, a);
			p:=Times(view, a);
			for k:=1 to 3 do p:=PointDouble(p);
			derivation:=WritePoint(p);
			w.Clear;
			w.Hash(derivation);
			w.Num(i);
			number:=ScalarOf(w.ToHash);
			key:=WritePoint(PointAdd(a, TimesBase(number)));
			secret:=ScalarAdd(spend, number);
			if WritePoint(TimesBase(secret))<>key then isRight:=False;
			digest.Hash(derivation);
			digest.Hash(key);
			digest.Hash(WritePoint(Times(secret, HashToPoint(key))));
		end;
	Check(isRight, 'the secret fits the key');
	Expect('a5ea9f688a0ba44d656961655cc13cdb2559e0b713ae2ebd11aff1f57e2674d2', 'keys of payments');

	// второй путь, совсем другой код: открытый ключ Ed25519 из общего модуля
	isRight:=True;
	for i:=1 to 200 do
		begin
			one:=RndHash;
			Move(one, seed_, 32);
			zEdPublic(seed_, public_);
			zEdSha512(seed_, digest_);
			Move(digest_, x, 32);
			x.Bytes[0]:=x.Bytes[0] and 248;
			x.Bytes[31]:=(x.Bytes[31] and 127) or 64;
			key:=WritePoint(TimesBase(x));
			if not CompareMem(@key, @public_, 32) then isRight:=False;
		end;
	Check(isRight, 'the same public keys as in z.crypto.ed25519');
end;
//----------------------------------------------------------------------------------------------------------------------
// Медленные хеши: известные значения и блоки пробной монеты Quattrocento 2019 года — у трёх её цепочек была разная память
procedure TestWork;
const
	BLOCKS: array[0..5] of record
		Memory: Integer;
		Difficulty: UInt64;
		Data: string;
	end = (
		(Memory: 256; Difficulty: 137260; Data: '0100e78bd7e60500000000000000000000000000000000000000000000000000000000000000008f26a31389aff1df5e81f2a7a06ffe092a3a75a9125723272f874dc375853133ce6752ee01'),
		(Memory: 256; Difficulty: 363018; Data: '0100b88cd7e60500000000000000000000000000000000000000000000000000000000000000005414b87362218082adc778f6fdb85eb14b18908d672b726435708b16f11d5250fb86d98201'),
		(Memory: 512; Difficulty: 140088; Data: '0100e3cedae605000000000000000000000000000000000000000000000000000000000000000080478a9955841cad3c72b29627dd26946d0d860a5fc7636bd43f65a965d20c5b7127c5c801'),
		(Memory: 512; Difficulty: 129472; Data: '0100f3d0dae6050000000000000000000000000000000000000000000000000000000000000000821b7e37b36ede0737724a3a97093a39e86871f13fde4ea5009f11859fdb5d2fd0b124ca01'),
		(Memory: 1024; Difficulty: 66984; Data: '0100e3cfdae6050000000000000000000000000000000000000000000000000000000000000000c260e035ed5e7b31fd6235385e5897f7ff70406085ba761df2d397e227f2f64e114f032201'),
		(Memory: 1024; Difficulty: 61174; Data: '010087d3dae6050000000000000000000000000000000000000000000000000000000000000000af56ca4eb3caed2c8f7afeb7972a4858dfb52d419fda35c39aba15a3efb1b7a2e846e56801')
	);
var
	i, memory: Integer;
	data: TBytes;
	fast, slow: TzHash;
begin
	Check(BytesToHex(zBlake2b(TEncoding.ASCII.GetBytes('abc')))='ba80a53f981c4d0d6a2797b69f12f6e94c212f14685ac4b74b12bb6fdbffa2d17d87c5392aab792dc252d5de4533cc9518d38aa8dbf1925ab92386edd4009923', 'BLAKE2b of abc');
	Check(BytesToHex(zGroestl256(nil))='1a52d11d550039be16107f9c58db9ebcc417f16f736adb2502567119f0083467', 'Groestl-256 of nothing');
	Check(BytesToHex(zJh256(nil))='46e64619c18bb0a92a5e87185a47eef83ca747b8fcc8e1412921357e326df434', 'JH-256 of nothing');
	Check(BytesToHex(zSkein256(nil))='39ccc4554a8b31853b9de7a1fe638a24cce6b35a55f2431009e18780335d2621', 'Skein-512-256 of nothing');
	Check(Argon2.Hash(TEncoding.ASCII.GetBytes('The quick brown fox jumps over the lazy dog'), 256).ToHex
		='905436900f98de7e5956ecb6825d2f3ae1ecd0e997a4e7159affb63884b846c2', 'Argon2d of the fox');
	for i:=0 to High(BLOCKS) do
		begin
			data:=HexToBytes(BLOCKS[i].Data);
			for memory in [256, 512, 1024] do
				Check(IsHashEnough(Argon2.Hash(data, memory), BLOCKS[i].Difficulty)=(memory=BLOCKS[i].Memory), 'a block of Quattrocento '+IntToStr(i));
		end;
	// два пути CryptoNight: командами процессора и на Паскале
	if not CryptoNight.IsFast then Writeln('  no AES commands in this processor, one way only')
	else
		for i:=0 to 9 do
			begin
				data:=RndBytes(76+i);
				fast:=CryptoNight.Hash(data);
				CryptoNight.IsFast:=False;
				slow:=CryptoNight.Hash(data);
				CryptoNight.IsFast:=True;
				Check(fast=slow, 'CryptoNight in two ways');
			end;
	Check(not Work.IsDone(GenesisBlock, High(UInt64), fast), 'nobody has worked for the first block');
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TestSamples;
var
	i: Integer;
	stored: TzStoredBlock;
	w: TzWriter;
	points: Integer;
	text: string;
	view: TzBlockView;
	k: Integer;
begin
	points:=0;
	for i:=0 to High(Samples) do
		begin
			stored:=ReadStored(Samples[i].Data);
			Check(stored.Height=Samples[i].Height, 'height of a sample');
			w.Clear;
			stored.Write(w);
			Check(w.IsSame(Pointer(Samples[i].Data), Length(Samples[i].Data)), 'a sample is written back');
			Check(IsCheckpointRight(stored.Height, stored.Block.Hash), 'checkpoint '+UIntToStr(stored.Height));
			// другой хеш на той же высоте обязан не пройти, если точка там есть
			if not IsCheckpointRight(stored.Height, TzHash.Zero) then Inc(points);
			if (i>0) and (Samples[i-1].Height+1=Samples[i].Height)
			then
				Check(ReadStored(Samples[i-1].Data).Block.Hash=stored.Block.Previous, 'the chain of samples at '+UIntToStr(stored.Height));
			Check(stored.Block.IsNamedByRoot, 'the root block of '+UIntToStr(stored.Height));
			view:=Default(TzBlockView);
			view.Stored:=stored;
			text:=ShowBlock(view, nil)+ShowListLine(view);
			for k:=0 to High(stored.Txs) do text:=text+ShowTransaction(view, k);
			Check(text.Contains(stored.Block.Hash.ToHex), 'a block is shown');
		end;
	Check(points>=6, 'samples have checkpoints: '+IntToStr(points));
end;
//----------------------------------------------------------------------------------------------------------------------
// Один испорченный бит в любом месте цепочки обязан быть замечен
//----------------------------------------------------------------------------------------------------------------------
type
	TDamage = record
		Block, At, Bit: Integer;       // Block -1 — ничего не портить
	end;
//----------------------------------------------------------------------------------------------------------------------
function IsNoticed(const _Blocks: TArray<TBytes>; const _Damage: TDamage): Boolean;
var
	report: TzReport;
	walk: TzWalk;
	data: TBytes;
	i: Integer;
begin
	report:=TzReport.Create(nil);
	walk:=TzWalk.Create(report);
	try
		for i:=0 to High(_Blocks) do
			begin
				data:=_Blocks[i];
				if i=_Damage.Block
				then
					begin
						data:=Copy(data);
						data[_Damage.At]:=data[_Damage.At] xor (1 shl _Damage.Bit);
					end;
				walk.Take(Pointer(data), Length(data));
				if report.BrokenCount>0 then Break;
			end;
		Result:=report.BrokenCount>0;
	finally
		walk.Free;
		report.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TestDamage;
const
	COUNT = 3000;
	TRIALS = 200;
	THREADS = 4;
var
	chain: TzChainFile;
	blocks: TArray<TBytes>;
	damages: TArray<TDamage>;
	data: Pointer;
	size: NativeInt;
	i, noticed: Integer;
	pool: TThreadPool;
begin
	if not TDirectory.Exists(CHAIN_FOLDER)
	then
		begin
			Writeln('  no chain in ', CHAIN_FOLDER, ', damage is not tried');
			Exit;
		end;
	chain:=TzChainFile.Create(CHAIN_FOLDER);
	try
		chain.Load(0, COUNT);
		SetLength(blocks, COUNT);
		for i:=0 to COUNT-1 do
			begin
				chain.Raw(i, data, size);
				SetLength(blocks[i], size);
				Move(data^, blocks[i][0], size);
			end;
	finally
		chain.Free;
	end;
	SetLength(damages, TRIALS+1);
	damages[0].Block:=-1;
	for i:=1 to TRIALS do
		begin
			damages[i].Block:=Integer(Rnd(COUNT));
			damages[i].At:=Integer(Rnd(Length(blocks[damages[i].Block])));
			damages[i].Bit:=Integer(Rnd(8));
		end;
	noticed:=0;
	pool:=TThreadPool.Create;
	try
		pool.SetMaxWorkerThreads(THREADS);
		TParallel.For(1, TRIALS,
			procedure(_Index: Integer)
			begin
				if IsNoticed(blocks, damages[_Index]) then AtomicIncrement(noticed)
				else Writeln(Format('  not noticed: block %d, byte %d, bit %d', [damages[_Index].Block, damages[_Index].At, damages[_Index].Bit]));
			end, pool);
	finally
		pool.Free;
	end;
	Check(not IsNoticed(blocks, damages[0]), 'the undamaged chain has faults');
	Check(noticed=TRIALS, Format('damage noticed %d of %d', [noticed, TRIALS]));
	Writeln(Format('  damaged bits noticed: %d of %d', [noticed, TRIALS]));
end;
//----------------------------------------------------------------------------------------------------------------------
// ВЕТКИ. Череда блоков, которую получают наш узел и ядро C++-узла
//----------------------------------------------------------------------------------------------------------------------
const
	OP_BLOCK = 1;
	OP_BACK = 2;
	OP_TX = 3;                         // платёж в очередь
	OP_TEMPLATE = 4;                   // собрать следующий блок
//----------------------------------------------------------------------------------------------------------------------
type
	TOp = record
		Kind: Byte;
		Block: TBytes;
		Txs: TArray<TBytes>;
		Back: UInt32;                  // OP_BACK: сколько блоков снять
		Answer: TBytes;                // приговор, число блоков, последний хеш
	end;
	TScript = record
		Fork: UInt32;
		Ops: TArray<TOp>;
	end;
//----------------------------------------------------------------------------------------------------------------------
const
	VERDICTS: array[TzVerdict] of string = ('added', 'switched', 'branch', 'known', 'orphan', 'refused');
//----------------------------------------------------------------------------------------------------------------------
// Рядом с программой: копий пробника бывает несколько сразу (mutants.pl)
function LabFolder: string;
begin
	Result:=TPath.Combine(ExtractFilePath(ParamStr(0)), 'soldolab');
end;
//----------------------------------------------------------------------------------------------------------------------
function TxBytes(const _Tx: TzTx): TBytes;
var
	w: TzWriter;
begin
	w.Clear;
	_Tx.Write(w);
	Result:=w.ToBytes;
end;
//----------------------------------------------------------------------------------------------------------------------
// Выполнить один шаг на нашем узле. Возвращает то же, что oracle
// Очередь у обоих узлов своя, но на одни и те же платежи отвечать должна одинаково, и в новый блок класть те же
function PerformPool(_Pool: TzPool; const _Op: TOp): TBytes;
const
	MEANS: array[TzOffer] of Byte = (0, 1, 1, 1, 4, 5);      // почему не взял хороший платёж, C++-узел не говорит
var
	tx: TzTx;
	r: TzReader;
	w: TzWriter;
begin
	r:=TzReader.Create(_Op.Txs[0]);
	tx.Read(r);
	w.Clear;
	w.Tag(MEANS[_Pool.Offer(tx)]);
	Put32(w, _Pool.Count);
	w.Hash(TzHash.Zero);
	Result:=w.ToBytes;
end;
//----------------------------------------------------------------------------------------------------------------------
// Заготовка блока: ключи в ней случайные, время своё, а остальное обязано совпасть
function PerformTemplate(_Chain: TzChain; _Pool: TzPool): TBytes;
var
	template: TzTemplate;
	w, part: TzWriter;
	hashes: TArray<string>;
	address: TzAddress;
	hash: TzHash;
	output: TzOutput;
	text: string;
begin
	address.Spend:=TzHash.FromHex('5866666666666666666666666666666666666666666666666666666666666666');
	address.View:=address.Spend;
	template:=TzTemplate.Make(_Chain, _Pool, address);
	hashes:=nil;
	for hash in template.Block.TxHashes do hashes:=hashes+[hash.ToHex];
	TArray.Sort<string>(hashes);
	if GetEnvironmentVariable('SOLDO_DUMP')<>''
	then
		begin
			Write('template');
			for hash in template.Block.TxHashes do Write(' ', hash.ToHex.Substring(0, 8));
			Writeln;
		end;
	part.Clear;
	for text in hashes do part.Hash(TzHash.FromHex(text));
	for output in template.Block.Miner.Outputs do Put64(part, output.Amount);
	Put64(part, template.Block.Miner.Unlock);
	Put64(part, template.Difficulty);
	Put32(part, template.Height);
	Put32(part, UInt32(template.Block.Miner.Size));
	part.Tag(template.Block.Major);
	part.Hash(template.Block.Previous);
	w.Clear;
	w.Tag(Byte(Length(hashes)));
	Put32(w, UInt32(template.Difficulty));
	w.Hash(part.ToHash);
	Result:=w.ToBytes;
end;
//----------------------------------------------------------------------------------------------------------------------
function Perform(_Chain: TzChain; _Pool: TzPool; const _Op: TOp): TBytes;
var
	block: TzBlock;
	txs: TArray<TzTx>;
	r: TzReader;
	w: TzWriter;
	i: Integer;
	verdict: Byte;
begin
	verdict:=0;
	if _Op.Kind=OP_TX then Exit(PerformPool(_Pool, _Op));
	if _Op.Kind=OP_TEMPLATE then Exit(PerformTemplate(_Chain, _Pool));
	if _Op.Kind=OP_BACK
	then
		begin
			i:=Integer(_Chain.Store.Count)-1-Integer(_Op.Back);
			if i<0 then i:=0;
			_Chain.RollBack(UInt32(i));
		end
	else
		begin
			r:=TzReader.Create(_Op.Block);
			block.Read(r);
			SetLength(txs, Length(_Op.Txs));
			for i:=0 to High(txs) do
				begin
					r:=TzReader.Create(_Op.Txs[i]);
					txs[i].Read(r);
				end;
			verdict:=Ord(_Chain.Take(block, txs));
		end;
	w.Clear;
	w.Tag(verdict);
	Put32(w, _Chain.Store.Count);
	w.Hash(_Chain.Tail.Hash);
	Result:=w.ToBytes;
end;
//----------------------------------------------------------------------------------------------------------------------
function OpenLab(_Fork: UInt32; const _Name: string): TzChain;
var
	folder: string;
begin
	ForkHeight:=_Fork;
	ForgetCheckpoints;
	folder:=TPath.Combine(LabFolder, _Name);
	if TDirectory.Exists(folder) then TDirectory.Delete(folder, True);
	Result:=TzChain.Create(TzStore.Create(folder, ''));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure CloseLab(_Chain: TzChain);
var
	store: TzStore;
	folder: string;
begin
	store:=_Chain.Store;
	folder:=store.Folder;
	_Chain.Free;
	store.Free;
	TDirectory.Delete(folder, True);
end;
//----------------------------------------------------------------------------------------------------------------------
// Придумать череду: сеть живёт, ветвится, повторяется, врёт и откатывается
function MakeScript(_Seed: UInt64; _Fork: UInt32; _Count: Integer; const _Name: string; _Only: TzLabFault = lfNone;
	_IsLong: Boolean = False): TScript;
var
	lab: TzLab;
	chain: TzChain;
	pool: TzPool;
	places: TDictionary<TzHash, TzLabBlock>;
	op: TOp;
	counts: array[TzVerdict] of Integer;
	faults: array[TzLabFault] of Integer;
	//------------------------------------------------------------------------------------------------------------------
	function Tip: TzLabBlock;
	begin
		Result:=places[chain.Tail.Hash];
	end;
	//------------------------------------------------------------------------------------------------------------------
	procedure Send(_Block: TzLabBlock);
	var
		w: TzWriter;
		tx: TzTx;
	begin
		op:=Default(TOp);
		op.Kind:=OP_BLOCK;
		w.Clear;
		_Block.Block.Write(w);
		op.Block:=w.ToBytes;
		for tx in _Block.Txs do op.Txs:=op.Txs+[TxBytes(tx)];
		op.Answer:=Perform(chain, pool, op);
		Result.Ops:=Result.Ops+[op];
		Inc(counts[TzVerdict(op.Answer[0])]);
	end;
	//------------------------------------------------------------------------------------------------------------------
	function Make(_Parent: TzLabBlock; _Step: UInt64; _Payments: Integer; const _Old: TArray<TzTx>; _Fault: TzLabFault): TzLabBlock;
	begin
		Result:=lab.Make(_Parent, _Step, _Payments, _Old, _Fault);
		places.AddOrSetValue(Result.Hash, Result);
		Inc(faults[Result.Fault]);
	end;
	//------------------------------------------------------------------------------------------------------------------
	// Какое нарушение вставить. Два вида не годятся для сличения, C++-узел на них ведёт себя иначе, и это не правила сети, а его память:
	// блок ветки без платежа он кладёт в ветку, надеясь узнать платёж потом, — наш такой блок не берёт, пусть пришлют целиком;
	// на блоке, где тратится монета из него же, он до сборки 786 спотыкался и портил себе указатель, — наш просто отказывает
	function RndFault(_IsTip: Boolean): TzLabFault;
	begin
		if _Only<>lfNone then Exit(_Only);
		repeat
			Result:=TzLabFault(1+lab.Rnd(Ord(High(TzLabFault))));
		until (Result<>lfOwnCoin) and (_IsTip or (Result<>lfMissingTx));
	end;
	//------------------------------------------------------------------------------------------------------------------
	// предок на столько блоков ниже
	function Below(_Block: TzLabBlock; _Count: Integer): TzLabBlock;
	begin
		Result:=_Block;
		while (_Count>0) and (Result.Parent<>nil) do
			begin
				Result:=Result.Parent;
				Dec(_Count);
			end;
	end;
	//------------------------------------------------------------------------------------------------------------------
	// платежи главной цепочки выше этого места
	function PaymentsAbove(_Height: UInt32): TArray<TzTx>;
	var
		block: TzLabBlock;
	begin
		Result:=nil;
		block:=Tip;
		while (block<>nil) and (block.Tail.Height>_Height) do
			begin
				Result:=Copy(block.Txs)+Result;
				block:=block.Parent;
			end;
	end;
	//------------------------------------------------------------------------------------------------------------------
	// Ветка длиннее тридцати блоков: после перехода сложность падает быстро, и сорок медленных блоков весят меньше десяти частых. Правило о времени в такой
	// ветке смотрит на все её блоки, а не на тридцать последних, — на каждом шаге рядом с честным блоком идёт слишком ранний
	procedure PlayLongBranch;
	var
		i: Integer;
		block: TzLabBlock;
	begin
		for i:=1 to 32 do Send(Make(Tip, 20+90*Ord(IsForked(chain.Tail.Height)), 0, nil, lfNone));
		block:=Below(Tip, 10);
		for i:=1 to 45 do
			begin
				Send(Make(block, 1200+lab.Rnd(600), 0, nil, lfEarly));
				block:=Make(block, 1200+lab.Rnd(600), 0, nil, lfNone);
				Send(block);
			end;
	end;
	//------------------------------------------------------------------------------------------------------------------
var
	step, dice, length_, i: Integer;
	block, other: TzLabBlock;
	old: TArray<TzTx>;
	verdict: TzVerdict;
	fault: TzLabFault;
	text: string;
begin
	Result.Fork:=_Fork;
	Result.Ops:=nil;
	FillChar(counts, SizeOf(counts), 0);
	FillChar(faults, SizeOf(faults), 0);
	chain:=OpenLab(_Fork, _Name);
	pool:=TzPool.Create(chain);
	lab:=TzLab.Create(_Seed);
	places:=TDictionary<TzHash, TzLabBlock>.Create;
	try
		places.Add(lab.Blocks[0].Hash, lab.Blocks[0]);
		if _IsLong then PlayLongBranch;
		for step:=1 to _Count do
			begin
				dice:=Integer(lab.Rnd(100));
				if (dice<50) or (chain.Tail.Height<4) then Send(Make(Tip, 100+lab.Rnd(400), Integer(lab.Rnd(3)), nil, lfNone))
				else if dice<75
				then
					begin
						// ветка из нескольких блоков; торопится, чтобы за ней было больше работы. Половина берёт платежи главной цепочки
						block:=Below(Tip, 1+Integer(lab.Rnd(lab.Rnd(22)+1)));
						old:=nil;
						if lab.Rnd(3)>0 then old:=PaymentsAbove(block.Tail.Height);
						length_:=1+Integer(lab.Rnd(lab.Rnd(8)+1));
						for i:=1 to length_ do
							begin
								fault:=lfNone;
								if lab.Rnd(12)=0 then fault:=RndFault(False);
								block:=Make(block, 5+lab.Rnd(150), Integer(lab.Rnd(2)), old, fault);
								Send(block);
							end;
					end
				else if dice<91
				then
					begin
						block:=Below(Tip, Integer(lab.Rnd(2)));
						Send(Make(block, 100+lab.Rnd(300), 1+Integer(lab.Rnd(2)), PaymentsAbove(chain.Tail.Height-1), RndFault(block=Tip)));
					end
				else if dice<94
				then
					begin
						// старый блок ещё раз; недостающий платёж — только в свежем, причина — у RndFault
						repeat
							block:=lab.Blocks[lab.Rnd(lab.Blocks.Count)];
						until block.Fault<>lfMissingTx;
						Send(block);
					end
				else if dice<98
				then
					begin
						// сначала сын, потом отец, потом снова сын
						block:=Make(Below(Tip, Integer(lab.Rnd(3))), 50+lab.Rnd(300), 0, nil, lfNone);
						other:=Make(block, 50+lab.Rnd(300), 1, nil, lfNone);
						Send(other);
						Send(block);
						Send(other);
					end
				else
					begin
						op:=Default(TOp);
						op.Kind:=OP_BACK;
						op.Back:=1+UInt32(lab.Rnd(25));
						op.Answer:=Perform(chain, pool, op);
						Result.Ops:=Result.Ops+[op];
					end;
			end;
		text:='';
		for verdict:=Low(TzVerdict) to High(TzVerdict) do text:=text+Format(' %s %d', [VERDICTS[verdict], counts[verdict]]);
		Writeln(Format('  %s: fork at %u, steps %d, blocks in the chain %u,%s', [_Name, _Fork, Length(Result.Ops), chain.Tail.Height, text]));
		text:='';
		for fault:=Succ(lfNone) to High(TzLabFault) do text:=text+' '+IntToStr(faults[fault]);
		Writeln('    faults by kind:', text);
	finally
		places.Free;
		lab.Free;
		pool.Free;
		CloseLab(chain);
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure PutBytes(var _W: TzWriter; const _Data: TBytes);
begin
	Put32(_W, Length(_Data));
	_W.Raw(Pointer(_Data), Length(_Data));
end;
//----------------------------------------------------------------------------------------------------------------------
// _WithAnswers — для tests\data\chains.bin; для oracle — без них
procedure SaveScripts(const _Scripts: TArray<TScript>; const _FileName: string; _WithAnswers: Boolean);
var
	w: TzWriter;
	script: TScript;
	op: TOp;
	tx: TBytes;
begin
	w.Clear;
	Put32(w, Length(_Scripts));
	for script in _Scripts do
		begin
			Put32(w, script.Fork);
			Put32(w, Length(script.Ops));
			for op in script.Ops do
				begin
					w.Tag(op.Kind);
					if op.Kind=OP_BACK then Put32(w, op.Back)
					else if op.Kind=OP_TX then PutBytes(w, op.Txs[0])
					else if op.Kind=OP_BLOCK
					then
						begin
							PutBytes(w, op.Block);
							Put32(w, Length(op.Txs));
							for tx in op.Txs do PutBytes(w, tx);
						end;
					if _WithAnswers then w.Raw(Pointer(op.Answer), 37);
				end;
		end;
	TFile.WriteAllBytes(_FileName, w.ToBytes);
end;
//----------------------------------------------------------------------------------------------------------------------
function LoadScripts(const _FileName: string; _WithAnswers: Boolean): TArray<TScript>;
var
	data: TBytes;
	r: TzReader;
	i, k, n: Integer;
	count: UInt32;
	//------------------------------------------------------------------------------------------------------------------
	function GetBytes: TBytes;
	var
		size: UInt32;
	begin
		r.Raw(@size, 4);
		SetLength(Result, size);
		r.Raw(Pointer(Result), size);
	end;
	//------------------------------------------------------------------------------------------------------------------
begin
	data:=TFile.ReadAllBytes(_FileName);
	r:=TzReader.Create(data);
	r.Raw(@count, 4);
	SetLength(Result, count);
	for i:=0 to High(Result) do
		begin
			r.Raw(@Result[i].Fork, 4);
			r.Raw(@count, 4);
			SetLength(Result[i].Ops, count);
			for k:=0 to High(Result[i].Ops) do
				begin
					Result[i].Ops[k].Kind:=r.Tag;
					if Result[i].Ops[k].Kind=OP_BACK then r.Raw(@Result[i].Ops[k].Back, 4)
					else if Result[i].Ops[k].Kind=OP_TX then Result[i].Ops[k].Txs:=[GetBytes]
					else if Result[i].Ops[k].Kind=OP_BLOCK
					then
						begin
							Result[i].Ops[k].Block:=GetBytes;
							r.Raw(@count, 4);
							SetLength(Result[i].Ops[k].Txs, count);
							for n:=0 to High(Result[i].Ops[k].Txs) do Result[i].Ops[k].Txs[n]:=GetBytes;
						end;
					if _WithAnswers
					then
						begin
							SetLength(Result[i].Ops[k].Answer, 37);
							r.Raw(Pointer(Result[i].Ops[k].Answer), 37);
						end;
				end;
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
function AnswerToText(const _Answer: TBytes): string;
var
	count: UInt32;
	hash: TzHash;
begin
	Move(_Answer[1], count, 4);
	Move(_Answer[5], hash, 32);
	if _Answer[0]>Byte(High(TzVerdict)) then Result:='exception' else Result:=VERDICTS[TzVerdict(_Answer[0])];
	Result:=Format('%s, blocks %u, last %s', [Result, count, hash.Short]);
end;
//----------------------------------------------------------------------------------------------------------------------
// СОСТОЯНИЕ БАЗЫ одним хешем: монеты, образы, платежи и хеши блоков. Где лежат сами блоки, не считается
//----------------------------------------------------------------------------------------------------------------------
function StoreDigest(const _Folder: string; _IsTold: Boolean = False): string;
const
	QUERIES: array[0..4] of string = (
		'select height, hash from blocks order by height',
		'select amount, number, unlock, height, key from coins order by amount, number',
		'select image from spent order by image',
		'select height, number, mark from payments order by mark, height, number',
		'select amount, number, needed, unlock, is_spent, keys from shared order by amount, number');
	NUMBERS: array[0..4] of Integer = (1, 4, 0, 2, 5);     // сколько в строке чисел; после них — байты
var
	base: TzSqlite;
	query: TzSqlQuery;
	w: TzWriter;
	hash: TzHash;
	i, k, count: Integer;
begin
	base:=TzSqlite.Create(TPath.Combine(_Folder, 'node.db'));
	try
		hash:=TzHash.Zero;
		w.Clear;
		for i:=0 to High(QUERIES) do
			begin
				query:=base.Prepare(QUERIES[i]);
				w.Tag(Byte(i));
				count:=0;
				while query.Step do
					begin
						Inc(count);
						for k:=0 to NUMBERS[i]-1 do w.Num(UInt64(query.Int(k)));
						w.Blob(query.Blob(NUMBERS[i]));
						// у настоящей цепочки таких строк шестьдесят миллионов: хешируем кусками, хеш от хеша
						if w.Size<65536 then Continue;
						w.Hash(hash);
						hash:=w.ToHash;
						w.Clear;
					end;
				if _IsTold then Writeln(Format('%10d  %s', [count, QUERIES[i]]));
			end;
		w.Hash(hash);
		Result:=w.ToHash.ToHex;
	finally
		base.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function PaymentsOf(const _Stored: TzStoredBlock): TArray<TzTx>;
var
	i: Integer;
begin
	SetLength(Result, High(_Stored.Txs));
	for i:=0 to High(Result) do Result[i]:=_Stored.Txs[i+1].Tx;
end;
//----------------------------------------------------------------------------------------------------------------------
// Сколько бы ветвей и откатов ни было, база обязана быть такой же, как у узла, который получил те же блоки сразу по порядку
procedure CheckSameAsFresh(_Chain: TzChain; const _Name: string);
var
	fresh: TzChain;
	folder, freshFolder: string;
	height: UInt32;
	stored: TzStoredBlock;
	isTaken, isSame: Boolean;
begin
	fresh:=TzChain.Create(TzStore.Create(TPath.Combine(LabFolder, _Name+'-fresh'), ''));
	fresh.Clock:=_Chain.Clock;
	isTaken:=True;
	for height:=1 to _Chain.Tail.Height-1 do
		begin
			stored:=_Chain.Store.ReadBlock(height);
			if fresh.Take(stored.Block, PaymentsOf(stored))<>vdAdded then isTaken:=False;
		end;
	Check(isTaken, _Name+': the same blocks are taken in a row');
	isSame:=(fresh.Tail.Hash=_Chain.Tail.Hash) and (fresh.Tail.Work=_Chain.Tail.Work) and (fresh.Tail.Generated=_Chain.Tail.Generated)
		and (Length(fresh.Tail.Times.Values)=Length(_Chain.Tail.Times.Values)) and (MedianOf(fresh.Tail.Sizes.Values)=MedianOf(_Chain.Tail.Sizes.Values));
	Check(isSame, _Name+': the end of the chain is the same');
	Check(fresh.Store.TxCountAt(fresh.Tail.Height-1)=_Chain.Store.TxCountAt(_Chain.Tail.Height-1), _Name+': so many payments in all');
	fresh.Store.Commit;
	_Chain.Store.Commit;
	folder:=_Chain.Store.Folder;
	freshFolder:=fresh.Store.Folder;
	Check(StoreDigest(folder)=StoreDigest(freshFolder), _Name+': the base is the same');
	CloseLab(fresh);
end;
//----------------------------------------------------------------------------------------------------------------------
// Прогнать череду и сравнить с записанными ответами. Возвращает число расхождений
function RunScript(const _Script: TScript; const _Name: string): Integer;
var
	chain: TzChain;
	pool: TzPool;
	i: Integer;
	answer_: TBytes;
begin
	Result:=0;
	chain:=OpenLab(_Script.Fork, _Name);
	pool:=TzPool.Create(chain);
	try
		for i:=0 to High(_Script.Ops) do
			begin
				answer_:=Perform(chain, pool, _Script.Ops[i]);
				if CompareMem(Pointer(answer_), Pointer(_Script.Ops[i].Answer), 37) then Continue;
				Inc(Result);
				if Result<=3 then Writeln(Format('  %s, step %d: mine %s (%s), theirs %s', [_Name, i, AnswerToText(answer_), chain.Reason, AnswerToText(_Script.Ops[i].Answer)]));
			end;
		CheckSameAsFresh(chain, _Name);
	finally
		pool.Free;
		CloseLab(chain);
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// ОЧЕРЕДЬ: платежи хорошие, испорченные, повторные и спорящие за одну монету, вперемешку с блоками, ветками и откатами. После каждых двух шагов собирается следующий блок
function MakePoolScript(_Seed: UInt64; _Fork: UInt32; _Count: Integer; const _Name: string): TScript;
var
	lab: TzLab;
	chain: TzChain;
	pool: TzPool;
	places: TDictionary<TzHash, TzLabBlock>;
	busy, nothing: TzHashSet;
	block: TzLabBlock;
	step, i: Integer;
	op: TOp;
	tx: TzTx;
	offered: TArray<TBytes>;
	counts: array[0..5] of Integer;
	templates, inTemplates: Integer;
	old: TArray<TzTx>;
	//------------------------------------------------------------------------------------------------------------------
	procedure Play;
	begin
		op.Answer:=Perform(chain, pool, op);
		Result.Ops:=Result.Ops+[op];
	end;
	//------------------------------------------------------------------------------------------------------------------
	procedure Send(_Block: TzLabBlock);
	var
		w: TzWriter;
		one: TzTx;
	begin
		places.AddOrSetValue(_Block.Hash, _Block);
		op:=Default(TOp);
		op.Kind:=OP_BLOCK;
		w.Clear;
		_Block.Block.Write(w);
		op.Block:=w.ToBytes;
		for one in _Block.Txs do op.Txs:=op.Txs+[TxBytes(one)];
		Play;
	end;
	//------------------------------------------------------------------------------------------------------------------
	procedure Offer(const _Data: TBytes);
	begin
		op:=Default(TOp);
		op.Kind:=OP_TX;
		op.Txs:=[_Data];
		Play;
		Inc(counts[op.Answer[0]]);
	end;
	//------------------------------------------------------------------------------------------------------------------
	function Tip: TzLabBlock;
	begin
		Result:=places[chain.Tail.Hash];
	end;
	//------------------------------------------------------------------------------------------------------------------
	// Какие-то из ждущих: другой майнер мог положить в блок не всё
	function Some: TArray<TzTx>;
	var
		item: TzWaiting;
	begin
		Result:=nil;
		for item in pool.All do
			if lab.Rnd(3)>0 then Result:=Result+[item.Tx];
	end;
	//------------------------------------------------------------------------------------------------------------------
const
	FAULTS: array[0..4] of TzLabFault = (lfSignature, lfLockedCoin, lfNoCoin, lfRepeatInRing, lfMoreMoney);
begin
	Result.Fork:=_Fork;
	Result.Ops:=nil;
	FillChar(counts, SizeOf(counts), 0);
	templates:=0;
	inTemplates:=0;
	offered:=nil;
	chain:=OpenLab(_Fork, _Name);
	pool:=TzPool.Create(chain);
	lab:=TzLab.Create(_Seed);
	busy:=TzHashSet.Create;
	nothing:=TzHashSet.Create;
	places:=TDictionary<TzHash, TzLabBlock>.Create;
	try
		places.Add(lab.Blocks[0].Hash, lab.Blocks[0]);
		for i:=1 to 24 do Send(lab.Make(Tip, 200, 0, nil, lfNone));
		for step:=1 to _Count do
			begin
				case lab.Rnd(20) of
					0..4: Send(lab.Make(Tip, 100+lab.Rnd(300), Integer(lab.Rnd(2)), Some, lfNone));
					5..11: if lab.Pay(Tip, busy, lfNone, tx)
						then
							begin
								offered:=offered+[TxBytes(tx)];
								Offer(offered[High(offered)]);
							end;
					// спорит с теми, что уже ждут, или годен — как повезёт
					12: if lab.Pay(Tip, nothing, lfNone, tx) then Offer(TxBytes(tx));
					13, 14: if lab.Pay(Tip, nothing, FAULTS[lab.Rnd(5)], tx) then Offer(TxBytes(tx));
					15: if offered<>nil then Offer(offered[lab.Rnd(Length(offered))]);
					16, 17:
						begin
							block:=Tip;
							for i:=1 to 1+Integer(lab.Rnd(6)) do
								if block.Parent<>nil then block:=block.Parent;
							// платежи нашей ветки — в чужую, иначе до перехода на неё не перейти
							old:=nil;
							if lab.Rnd(4)>0
							then
								for i:=Integer(block.Tail.Height) to Integer(chain.Tail.Height)-1 do old:=old+PaymentsOf(chain.Store.ReadBlock(UInt32(i)));
							if lab.Rnd(2)=0 then old:=old+Some;
							for i:=1 to 1+Integer(lab.Rnd(7)) do
								begin
									block:=lab.Make(block, 5+lab.Rnd(150), Integer(lab.Rnd(2)), old, lfNone);
									Send(block);
								end;
						end;
					18:
						if chain.Tail.Height>30
						then
							begin
								op:=Default(TOp);
								op.Kind:=OP_BACK;
								op.Back:=1+UInt32(lab.Rnd(4));
								Play;
							end;
				end;
				if step mod 2=0
				then
					begin
						op:=Default(TOp);
						op.Kind:=OP_TEMPLATE;
						Play;
						Inc(templates);
						Inc(inTemplates, op.Answer[0]);
					end;
			end;
		Writeln(Format('  %s: fork at %u, steps %d, payments taken %d, known %d, without a fee %d, wrong %d; templates %d with %d payments', [_Name, _Fork, Length(Result.Ops), counts[0], counts[1],
			counts[4], counts[5], templates, inTemplates]));
	finally
		places.Free;
		nothing.Free;
		busy.Free;
		lab.Free;
		pool.Free;
		CloseLab(chain);
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// Очередь и заготовки блоков: цепочка с ветками, платежи приходят вперемешку, иногда просят собрать следующий блок. Ответы обязаны совпасть все
procedure MakePools(const _FileName: string);
const
	FORKS: array[0..2] of UInt32 = (14500000, 40, 12);
var
	scripts: TArray<TScript>;
	i: Integer;
begin
	for i:=0 to High(FORKS) do scripts:=scripts+[MakePoolScript(9000+UInt64(i), FORKS[i], 260, 'pool'+IntToStr(i))];
	SaveScripts(scripts, _FileName, False);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure MakeChains(const _FileName: string);
const
	FORKS: array[0..5] of UInt32 = (14500000, 60, 12, 40, 25, 100);
var
	scripts: TArray<TScript>;
	i: Integer;
begin
	for i:=0 to High(FORKS) do scripts:=scripts+[MakeScript(1000*(i+1), FORKS[i], 160, 'make'+IntToStr(i))];
	scripts:=scripts+[MakeScript(7000, 20, 0, 'make6', lfNone, True)];
	SaveScripts(scripts, _FileName, False);
end;
//----------------------------------------------------------------------------------------------------------------------
// Ответы ядра C++-узла: сличить со своими и сохранить вместе с чередой
procedure CompareChains(const _FileName, _AnswersName: string; const _Target: string);
var
	scripts: TArray<TScript>;
	data: TBytes;
	i, k, at, wrong: Integer;
begin
	scripts:=LoadScripts(_FileName, False);
	data:=TFile.ReadAllBytes(_AnswersName);
	at:=0;
	for i:=0 to High(scripts) do
		for k:=0 to High(scripts[i].Ops) do
			begin
				scripts[i].Ops[k].Answer:=Copy(data, at, 37);
				Inc(at, 37);
			end;
	Check(at=Length(data), 'the answers are for another script');
	for i:=0 to High(scripts) do
		begin
			wrong:=RunScript(scripts[i], 'compare'+IntToStr(i));
			Check(wrong=0, Format('chain %d: %d answers of %d differ from the C++ node', [i, wrong, Length(scripts[i].Ops)]));
		end;
	if Failed=0 then SaveScripts(scripts, _Target, True);
end;
//----------------------------------------------------------------------------------------------------------------------
// ГОРОД: узлы разговаривают друг с другом
//----------------------------------------------------------------------------------------------------------------------
type
	TTownTest = class
	public
		Town: TzTown;
		Lab: TzLab;
		constructor Create(const _Name: string);
		destructor Destroy; override;
		function Build(const _Friends: TArray<TzHouse>): TzHouse;
		// Дать дому готовые блоки, будто он получил их раньше
		procedure Give(_House: TzHouse; _Tip: TzLabBlock);
		// Дом нашёл блок и рассказал
		function Find(_House: TzHouse; _Parent: TzLabBlock; _Payments: Integer = 0): TzLabBlock;
		function Grow(_From: TzLabBlock; _Count, _Step: Integer; _Payments: Integer = 0): TzLabBlock;
		function IsAgreed(_Tip: TzLabBlock): Boolean;
		// Познакомились ли эти двое, с точки зрения первого
		function IsFriend(_House, _Other: TzHouse): Boolean;
		// последнее, что писали дома: чтобы понять, на чём встали
		procedure Tell(_Count: Integer = 26);
	end;
//----------------------------------------------------------------------------------------------------------------------
constructor TTownTest.Create(const _Name: string);
begin
	inherited Create;
	ForkHeight:=FORK_HEIGHT_MAIN;
	ForgetCheckpoints;
	Town:=TzTown.Create(TPath.Combine(LabFolder, _Name), 2026);
	Lab:=TzLab.Create(31);
end;
//----------------------------------------------------------------------------------------------------------------------
destructor TTownTest.Destroy;
begin
	Town.Free;
	Lab.Free;
	inherited;
end;
//----------------------------------------------------------------------------------------------------------------------
function TTownTest.Build(const _Friends: TArray<TzHouse>): TzHouse;
var
	setup: TzNodeSetup;
begin
	setup:=TzNodeSetup.Usual;
	// город маленький, работы в нём мало: по правилу одиночества (soldo.lone) каждый, кто остался один, бросал бы свою ветку. Оно проверяется отдельно
	setup.IsLoneForbidden:=False;
	Result:=Town.Build(_Friends, setup);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TTownTest.Give(_House: TzHouse; _Tip: TzLabBlock);
var
	road: TArray<TzLabBlock>;
	block: TzLabBlock;
	i: Integer;
begin
	road:=nil;
	block:=_Tip;
	while (block.Parent<>nil) and not _House.Chain.Has(block.Hash) do
		begin
			road:=[block]+road;
			block:=block.Parent;
		end;
	for i:=0 to High(road) do
		if _House.Chain.Take(road[i].Block, road[i].Txs) in [vdRefused, vdOrphan] then Check(False, 'the town was given a wrong block: '+_House.Chain.Reason);
end;
//----------------------------------------------------------------------------------------------------------------------
function TTownTest.Find(_House: TzHouse; _Parent: TzLabBlock; _Payments: Integer): TzLabBlock;
begin
	Town.Live(2);                          // прошлый блок успел дойти до всех
	ForkHeight:=_House.Fork;
	try
		Result:=Lab.Make(_Parent, 200, _Payments, nil, lfNone);
		Check(_House.Chain.Take(Result.Block, Result.Txs) in [vdAdded, vdSwitched], 'its own block is good '+_House.Chain.Reason);
		_House.Node.Sync.Publish(Result.Block, Result.Txs);
	finally
		ForkHeight:=FORK_HEIGHT_MAIN;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TTownTest.Grow(_From: TzLabBlock; _Count, _Step: Integer; _Payments: Integer): TzLabBlock;
var
	i: Integer;
begin
	Result:=_From;
	for i:=1 to _Count do Result:=Lab.Make(Result, UInt64(_Step), _Payments, nil, lfNone);
end;
//----------------------------------------------------------------------------------------------------------------------
function TTownTest.IsAgreed(_Tip: TzLabBlock): Boolean;
var
	house: TzHouse;
begin
	for house in Town.Houses do
		if not house.IsBurnt and (house.Chain.Tail.Hash<>_Tip.Hash) then Exit(False);
	Result:=True;
end;
//----------------------------------------------------------------------------------------------------------------------
function TTownTest.IsFriend(_House, _Other: TzHouse): Boolean;
var
	n: TzNeighbour;
begin
	Result:=False;
	for n in _House.Node.Neighbours do Result:=Result or n.IsIntroduced and not n.IsGone and (n.Id=_Other.Node.Id);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TTownTest.Tell(_Count: Integer);
var
	house: TzHouse;
	lines: TArray<string>;
	i: Integer;
begin
	for house in Town.Houses do
		begin
			if house.IsBurnt then Continue;
			Writeln('    ', house.Address.ToString, ', friends ', house.Friends, ', blocks ', house.Chain.Tail.Height, ', last ', house.Chain.Tail.Hash.Short);
			lines:=house.Log.Split([#10], TStringSplitOptions.ExcludeEmpty);
			if Length(lines)>_Count then Delete(lines, 0, Length(lines)-_Count);
			for i:=0 to High(lines) do Writeln('      ', lines[i]);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
// Переход. Старая программа о нём не слышала и строит свою цепочку дальше, а стоит она часто на той же машине, что и новая. Её блоков не берём, но новой, с того же адреса, это мешать не должно
procedure TestTownFork;
const
	FORK = 30;
var
	t: TTownTest;
	old, fresh, far: TzHouse;
	tip, theirs, ours: TzLabBlock;
	i: Integer;
	//------------------------------------------------------------------------------------------------------------------
	function Build(const _Friends: TArray<TzHouse>; _Fork: UInt32): TzHouse;
	begin
		ForkHeight:=_Fork;
		Result:=t.Build(_Friends);
		ForkHeight:=FORK_HEIGHT_MAIN;
	end;
	//------------------------------------------------------------------------------------------------------------------
	function CountOf(_House: TzHouse; const _Text: string): Integer;
	begin
		Result:=Length(_House.Log.Split([_Text]))-1;
	end;
	//------------------------------------------------------------------------------------------------------------------
begin
	t:=TTownTest.Create('fork');
	try
		old:=Build(nil, FORK_HEIGHT_MAIN);
		// та же машина, другой порт
		t.Town.Place:=old.Address;
		t.Town.Place.Port:=33721;
		fresh:=Build(nil, FORK);
		far:=Build([old, fresh], FORK);
		tip:=t.Grow(t.Lab.Blocks[0], FORK-1, 200);
		t.Give(old, tip);
		Check(t.Town.Wait(60, function: Boolean begin Result:=t.IsAgreed(tip); end), 'before the fork they are all together');
		Check(t.IsFriend(far, old) and t.IsFriend(far, fresh), 'the far one talks to both programs of one computer');

		theirs:=t.Find(old, tip);
		for i:=1 to 4 do theirs:=t.Find(old, theirs);
		ours:=t.Find(fresh, tip);
		Check(t.Town.Wait(10, function: Boolean begin Result:=far.Chain.Tail.Hash=ours.Hash; end), 'a new block comes by the new rules');
		Check((old.Chain.Tail.Hash=theirs.Hash) and (fresh.Chain.Tail.Hash=ours.Hash), 'and the old program goes on by itself');
		Check(not t.IsFriend(far, old) and not t.IsFriend(fresh, old), 'nobody talks to it');

		// связь пропала и вернулась: новым знакомиться заново, и адрес у одного из них тот же, что у старой программы
		t.Town.Split([0, 1, 2]);
		t.Town.Live(5);
		t.Town.Split([0, 0, 0]);
		Check(t.Town.Wait(60, function: Boolean begin Result:=t.IsFriend(far, fresh); end), 'the new ones find each other again');
		ours:=t.Find(far, ours);
		Check(t.Town.Wait(10, function: Boolean begin Result:=fresh.Chain.Tail.Hash=ours.Hash; end), 'and blocks come');

		// полчаса рядом: старая программа стучится, строит дальше, а её цепочку берутся догонять не чаще раза в десять минут
		far.Log:='';
		fresh.Log:='';
		for i:=1 to 15 do
			begin
				theirs:=t.Find(old, theirs);
				ours:=t.Find(fresh, ours);
				t.Town.Live(120);
			end;
		Check((far.Chain.Tail.Hash=ours.Hash) and t.IsFriend(far, fresh), 'half an hour later the new ones are still together');
		Check((CountOf(far, 'has blocks we do not know')<=4) and (CountOf(fresh, 'has blocks we do not know')<=4), Format('its chain is not asked for again and again: %d, %d',
			[CountOf(far, 'has blocks we do not know'), CountOf(fresh, 'has blocks we do not know')]));
		Check(CountOf(far, 'broken the rules')+CountOf(fresh, 'broken the rules')=0, 'and nobody is shut out by the address');
		Check(CountOf(far, 'is an old program')<=1, 'the long explanation is not repeated');

		// старую остановили и поставили на её место новую: номер у неё другой, и ждать ей нечего
		t.Town.Burn(old);
		t.Town.Place:=old.Address;
		old:=Build([far], FORK);
		Check(t.Town.Wait(60, function: Boolean begin Result:=old.Chain.Tail.Hash=ours.Hash; end), 'the old one is replaced with a new one, and it is taken in at once');
	finally
		if Failed>0 then t.Tell;
		t.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// Дома знают по одному соседу, а перезнакомиться и сойтись на одной цепочке должны все
procedure TestTownGrows;
var
	t: TTownTest;
	houses: TArray<TzHouse>;
	tip, left, right: TzLabBlock;
	i: Integer;
	before: UInt64;
begin
	t:=TTownTest.Create('town');
	try
		tip:=t.Grow(t.Lab.Blocks[0], 300, 200);
		for i:=0 to 7 do
			case i of
				0: houses:=[t.Build(nil)];
				6: houses:=houses+[t.Build([houses[4]])];              // до пятого, соседа по улице, не дозвониться
			else
				houses:=houses+[t.Build([houses[i-1]])];
			end;
		houses[5].IsDeaf:=True;
		t.Give(houses[0], tip);
		Check(t.Town.Wait(120, function: Boolean begin Result:=t.IsAgreed(tip); end), 'the whole town has the chain of the first house');
		t.Town.Live(700);
		for i:=0 to 7 do Check(houses[i].Friends>=6, Format('the house %d knows the others: %d', [i, houses[i].Friends]));
		Check(Length(houses[1].Node.Book.Known)>=6, 'the book of the second house '+IntToStr(Length(houses[1].Node.Book.Known)));
		for i:=0 to 7 do
			Check(Pos(houses[5].Address.ToString, houses[i].Log)=0, 'nobody is told of the house behind a router');

		// новый блок обходит всех
		tip:=t.Find(houses[3], tip, 2);
		before:=t.Town.Time;
		Check(t.Town.Wait(10, function: Boolean begin Result:=t.IsAgreed(tip); end), 'a new block goes round the town');
		Check(t.Town.Time-before<1000, Format('and quickly, %d ms', [t.Town.Time-before]));

		// город разрезан, обе половины добывают; потом верна та, где работы больше
		t.Town.Split([0, 0, 0, 0, 1, 1, 1, 1]);
		left:=tip;
		right:=tip;
		for i:=1 to 6 do left:=t.Find(houses[i mod 4], left, i mod 2);
		for i:=1 to 9 do right:=t.Find(houses[4+i mod 4], right);
		t.Town.Live(30);
		Check((houses[0].Chain.Tail.Hash=left.Hash) and (houses[7].Chain.Tail.Hash=right.Hash), 'each half has its own chain');
		t.Town.Split([0, 0, 0, 0, 0, 0, 0, 0]);
		if right.Tail.Work<=left.Tail.Work then right:=t.Find(houses[7], right);
		// в левой половине были платежи, которых нет справа, — по правилу до перехода это непреодолимо
		t.Town.Live(900);
		Check((houses[0].Chain.Tail.Hash=left.Hash) and (houses[7].Chain.Tail.Hash=right.Hash), 'before the fork a payment keeps the halves apart');
		Check(Pos('is on another branch', houses[7].Log+houses[0].Log)>0, 'and the nodes say why');
	finally
		if Failed>0 then t.Tell;
		t.Free;
	end;

	// то же без платежей: половины сходятся
	t:=TTownTest.Create('town');
	try
		houses:=nil;
		tip:=t.Grow(t.Lab.Blocks[0], 40, 200);
		for i:=0 to 5 do
			if i=0 then houses:=[t.Build(nil)] else houses:=houses+[t.Build([houses[0]])];
		t.Give(houses[0], tip);
		Check(t.Town.Wait(60, function: Boolean begin Result:=t.IsAgreed(tip); end), 'the second town agrees');
		t.Town.Live(400);                  // перезнакомились
		t.Town.Split([0, 0, 0, 1, 1, 1]);
		left:=tip;
		right:=tip;
		for i:=1 to 6 do left:=t.Find(houses[i mod 3], left);
		for i:=1 to 9 do right:=t.Find(houses[3+i mod 3], right);
		Check(right.Tail.Work>left.Tail.Work, 'the right half has worked more');
		t.Town.Live(30);
		t.Town.Split([0, 0, 0, 0, 0, 0]);
		Check(t.Town.Wait(700, function: Boolean begin Result:=t.IsAgreed(right); end), 'the halves agree on the chain with more work');

		// дом был один и добыл себе ветку длиннее, чем можно бросить: его не слушают, но и не обижаются
		t.Town.Split([0, 0, 0, 0, 0, 1]);
		tip:=right;
		for i:=1 to 25 do tip:=t.Find(houses[i mod 5], tip);
		left:=right;
		for i:=1 to 30 do left:=t.Find(houses[5], left);
		t.Town.Live(20);
		t.Town.Split([0, 0, 0, 0, 0, 0]);
		t.Town.Live(300);
		for i:=0 to 4 do Check(houses[i].Chain.Tail.Hash=tip.Hash, 'the town does not go over to a chain of a hermit');
		Check(houses[5].Chain.Tail.Hash=left.Hash, 'the hermit stays with its own');
		Check(Pos('is on another branch', houses[5].Log)>0, 'and says so');
		Check((Pos('is not let in', houses[5].Log)=0) and (Pos('is not let in', houses[0].Log)=0), 'nobody takes offence');
		i:=Length(houses[5].Log.Split([' has left']))-1;
		Check(i<150, 'they do not call each other every second: '+IntToStr(i));
		// снял последние блоки — и снова со всеми
		houses[5].Chain.RollBack(right.Tail.Height-1);
		Check(t.Town.Wait(700, function: Boolean begin Result:=t.IsAgreed(tip); end), 'after a roll back the hermit is with the others again');
	finally
		if Failed>0 then t.Tell;
		t.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// ЧУЖАК: говорит узлу что захочет
//----------------------------------------------------------------------------------------------------------------------
type
	TStranger = class
	private
		FTown: TzTown;
		FWire: TzTownWire;
		FFrames: TzFrameReader;
		FAt: Integer;
		FHeard: TList<TzFrame>;
	public
		constructor Create(_Town: TzTown; _House: TzHouse; const _Address: string);
		destructor Destroy; override;
		procedure Say(_Kind: TzFrameKind; _Command: UInt32; const _Data: TBytes);
		procedure Raw(const _Data: TBytes);
		// подождать секунду и посмотреть, сказали ли такое
		function Hears(_Kind: TzFrameKind; _Command: UInt32; out _Frame: TzFrame): Boolean;
		function Hello(_Count: UInt32; const _Top: TzHash): Boolean;
		function IsLetIn: Boolean;
		function IsCut: Boolean;
	end;
//----------------------------------------------------------------------------------------------------------------------
constructor TStranger.Create(_Town: TzTown; _House: TzHouse; const _Address: string);
var
	address: TzPeerAddress;
begin
	inherited Create;
	FTown:=_Town;
	Check(TzPeerAddress.TryParse(_Address, address), 'an address '+_Address);
	FWire:=_Town.Stranger(_House, address);
	FFrames:=TzFrameReader.Create(
		function(_Command: UInt32): Int64
		begin
			Result:=MaxInt;
		end);
	FHeard:=TList<TzFrame>.Create;
end;
//----------------------------------------------------------------------------------------------------------------------
destructor TStranger.Destroy;
begin
	if not IsCut then FWire.Hang;
	FTown.Live(1);
	FHeard.Free;
	FFrames.Free;
	inherited;
end;
//----------------------------------------------------------------------------------------------------------------------
function TStranger.IsLetIn: Boolean;
begin
	Result:=FWire<>nil;
end;
//----------------------------------------------------------------------------------------------------------------------
function TStranger.IsCut: Boolean;
begin
	Result:=(FWire=nil) or FWire.IsCut;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TStranger.Raw(const _Data: TBytes);
begin
	if not IsCut then FWire.Send(_Data);
	FTown.Live(1);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TStranger.Say(_Kind: TzFrameKind; _Command: UInt32; const _Data: TBytes);
begin
	Raw(TzFrame.Create(_Kind, _Command, _Data).ToBytes);
end;
//----------------------------------------------------------------------------------------------------------------------
function TStranger.Hears(_Kind: TzFrameKind; _Command: UInt32; out _Frame: TzFrame): Boolean;
var
	i: Integer;
begin
	if FWire=nil then Exit(False);
	while FFrames.Take(FWire.Heard, FAt, _Frame) do FHeard.Add(_Frame);
	for i:=0 to FHeard.Count-1 do
		if (FHeard[i].Kind=_Kind) and (FHeard[i].Command=_Command)
		then
			begin
				_Frame:=FHeard[i];
				FHeard.Delete(i);
				Exit(True);
			end;
	Result:=False;
end;
//----------------------------------------------------------------------------------------------------------------------
function TStranger.Hello(_Count: UInt32; const _Top: TzHash): Boolean;
var
	hello: TzHello;
	frame: TzFrame;
begin
	hello.Card:=Default(TzCard);
	hello.Card.Network:=NetworkId;
	hello.Card.Version:=1;
	hello.Card.Id:=Rnd64;
	hello.Tip.Count:=_Count;
	hello.Tip.Top:=_Top;
	Say(fkQuestion, MSG_HELLO, hello.Write);
	Result:=Hears(fkAnswer, MSG_HELLO, frame);
end;
//----------------------------------------------------------------------------------------------------------------------
function IsSameBytes(const _A, _B: TzBlockBytes): Boolean;
var
	a, b: TzBlocks;
begin
	a:=Default(TzBlocks);
	b:=Default(TzBlocks);
	a.Blocks:=[_A];
	b.Blocks:=[_B];
	Result:=HashOf(a.Write)=HashOf(b.Write);
end;
//----------------------------------------------------------------------------------------------------------------------
// Правила для тех, кто пришёл. За нарушение — десять минут молчания, а просто неудобного собеседника не наказывают
procedure TestTownStrangers;
const
	EMPTY: TBytes = [1, $11, 1, 1, 1, 1, 2, 1, 1, 0];
var
	t: TTownTest;
	house: TzHouse;
	tip: TzLabBlock;
	number: Integer;
	s: TStranger;
	frame: TzFrame;
	//------------------------------------------------------------------------------------------------------------------
	function Address: string;
	begin
		Result:=Format('90.%d.%d.1:5000', [number div 250, number mod 250]);
	end;
	//------------------------------------------------------------------------------------------------------------------
	function Come(_IsPolite: Boolean = True): TStranger;
	begin
		Inc(number);
		Result:=TStranger.Create(t.Town, house, Address);
		if _IsPolite then Check(Result.Hello(house.Chain.Tail.Height, house.Chain.Tail.Hash), 'a polite guest is answered');
	end;
	//------------------------------------------------------------------------------------------------------------------
	// Чем кончилось: отключён ли и пустят ли снова
	procedure Ends(_Guest: TStranger; _IsCut, _IsBanned: Boolean; const _What: string);
	var
		again: TStranger;
	begin
		t.Town.Live(1);
		Check(_Guest.IsCut=_IsCut, _What+': is the wire cut');
		_Guest.Free;
		again:=TStranger.Create(t.Town, house, Address);
		Check(again.IsLetIn<>_IsBanned, _What+': is the guest let in again');
		again.Free;
	end;
	//------------------------------------------------------------------------------------------------------------------
	function AskBlocks(_Count: Integer; _IsReal: Boolean): TBytes;
	var
		ask: TzAskBlocks;
		i: Integer;
	begin
		ask:=Default(TzAskBlocks);
		SetLength(ask.Blocks, _Count);
		for i:=0 to High(ask.Blocks) do
			if _IsReal then ask.Blocks[i]:=house.Chain.Store.BlockHash(UInt32(i)) else ask.Blocks[i]:=RndHash;
		Result:=ask.Write;
	end;
	//------------------------------------------------------------------------------------------------------------------
var
	hello: TzHello;
	askChain: TzAskChain;
	part: TzChainPart;
	blocks: TzBlocks;
	new: TzNewBlock;
	block: TzLabBlock;
	compare: TzCompare;
	guests: TObjectList<TStranger>;
	i, count: Integer;
	bad: TBytes;
begin
	t:=TTownTest.Create('strangers');
	guests:=TObjectList<TStranger>.Create(True);
	number:=0;
	try
		house:=t.Build(nil);
		tip:=t.Grow(t.Lab.Blocks[0], 40, 200, 1);
		t.Give(house, tip);

		// до знакомства
		s:=Come(False);
		s.Say(fkQuestion, MSG_PING, EMPTY);
		Check(s.Hears(fkAnswer, MSG_PING, frame) and (TzPingAnswer.Read(frame.Data).Id=house.Node.Id) and (TzPingAnswer.Read(frame.Data).Status='OK'), 'a ping is answered at once');
		Ends(s, False, False, 'a ping');
		s:=Come(False);
		s.Raw(RndBytes(100));
		Ends(s, True, True, 'garbage');
		s:=Come(False);
		s.Say(fkNotice, MSG_ASK_CHAIN, EMPTY);
		Ends(s, True, True, 'a question before the introduction');
		s:=Come(False);
		compare.Tip:=house.Node.Sync.Tip;
		s.Say(fkQuestion, MSG_COMPARE, compare.Write);
		Check(not s.Hears(fkAnswer, MSG_COMPARE, frame), 'a stranger is not told of the chain');
		Ends(s, True, True, 'a right question, but before the introduction');
		// хватает конверта: посылки, которую не возьмут, и ждать не стоит
		s:=Come(False);
		s.Raw(Copy(TzFrame.Create(fkQuestion, MSG_HELLO, RndBytes(300000)).ToBytes, 0, 100));
		Ends(s, True, True, 'a big message before the introduction');
		s:=Come(False);
		bad:=TzFrame.Create(fkQuestion, MSG_PING, EMPTY).ToBytes;
		bad[2]:=bad[2] xor 1;
		s.Raw(bad);
		Check(not s.Hears(fkAnswer, MSG_PING, frame), 'a message without the sign is not answered');
		Ends(s, True, True, 'a message without the sign');
		s:=Come(False);
		t.Town.Live(28);
		Check(not s.IsCut, 'a shy guest has half a minute');
		t.Town.Live(4);
		Ends(s, True, False, 'no introduction');
		s:=Come(False);
		hello.Card:=Default(TzCard);
		hello.Tip.Count:=1;
		hello.Card.Network[3]:=7;
		s.Say(fkQuestion, MSG_HELLO, hello.Write);
		Check(not s.Hears(fkAnswer, MSG_HELLO, frame), 'a node of another network is not answered');
		Ends(s, True, False, 'another network');
		s:=Come(False);
		Check(not s.Hello(0, GenesisHash), 'no blocks at all cannot be');
		Ends(s, True, True, 'no blocks');
		s:=Come(False);
		Check(not s.Hello(4000000000, GenesisHash), 'four milliards of blocks cannot be');
		Ends(s, True, True, 'too many blocks');

		// после
		s:=Come;
		Check(not s.Hello(1, GenesisHash), 'the second introduction is not answered');
		Ends(s, True, True, 'the second introduction');
		s:=Come;
		s.Say(fkQuestion, 7777, EMPTY);
		Check(s.Hears(fkAnswer, 7777, frame) and (frame.Code=-6) and (frame.Data=nil), 'an unknown question');
		s.Say(fkNotice, 7778, EMPTY);
		Ends(s, False, False, 'unknown messages');
		s:=Come;
		bad:=AskBlocks(41, True);
		s.Say(fkNotice, MSG_ASK_BLOCKS, bad);
		Check(s.Hears(fkNotice, MSG_BLOCKS, frame), 'blocks are given');
		blocks:=TzBlocks.Read(frame.Data);
		Check((Length(blocks.Blocks)=41) and (blocks.Missed=nil) and (blocks.Count=41) and (IsSameBytes(TzBlockBytes.Create(tip.Block, tip.Txs), blocks.Blocks[40])), 'all of them, and whole');
		s.Say(fkNotice, MSG_ASK_BLOCKS, AskBlocks(1000, False));
		Check(s.Hears(fkNotice, MSG_BLOCKS, frame) and (Length(TzBlocks.Read(frame.Data).Missed)=1000), 'a thousand of unknown ones');
		s.Say(fkNotice, MSG_ASK_BLOCKS, AskBlocks(1001, False));
		Ends(s, True, True, 'too many at once');
		s:=Come;
		askChain.Hashes:=[RndHash, house.Chain.Store.BlockHash(30), house.Chain.Store.BlockHash(20), GenesisHash];
		s.Say(fkNotice, MSG_ASK_CHAIN, askChain.Write);
		Check(s.Hears(fkNotice, MSG_CHAIN, frame), 'the chain is told');
		part:=TzChainPart.Read(frame.Data);
		Check((part.Start=30) and (part.Count=41) and (Length(part.Hashes)=11) and (part.Hashes[0]=house.Chain.Store.BlockHash(30)) and (part.Hashes[10]=tip.Hash), 'from the first common block to the end');
		askChain.Hashes:=[RndHash];
		s.Say(fkNotice, MSG_ASK_CHAIN, askChain.Write);
		Ends(s, True, False, 'the first block of another coin');
		s:=Come;
		askChain.Hashes:=nil;
		s.Say(fkNotice, MSG_ASK_CHAIN, askChain.Write);
		Ends(s, True, True, 'a question about nothing');
		s:=Come;
		compare.Tip:=house.Node.Sync.Tip;
		s.Say(fkQuestion, MSG_COMPARE, compare.Write);
		Check(s.Hears(fkAnswer, MSG_COMPARE, frame) and (TzCompareAnswer.Read(frame.Data).Tip.Count=41), 'a comparison');
		compare.Tip.Count:=0;
		s.Say(fkQuestion, MSG_COMPARE, compare.Write);
		Ends(s, True, True, 'a comparison with nothing');
		s:=Come;
		s.Say(fkNotice, MSG_BLOCKS, blocks.Write);
		Ends(s, True, True, 'blocks nobody has asked for');
		s:=Come;
		part.Start:=0;
		s.Say(fkNotice, MSG_CHAIN, part.Write);
		Ends(s, False, False, 'a chain nobody has asked for');

		// новый блок
		s:=Come;
		block:=t.Lab.Make(tip, 200, 1, nil, lfRewardMore);
		new.Block:=TzBlockBytes.Create(block.Block, block.Txs);
		new.Count:=42;
		new.Hop:=0;
		s.Say(fkNotice, MSG_NEW_BLOCK, new.Write);
		Ends(s, True, True, 'a wrong new block');
		Check(house.Chain.Tail.Height=41, 'and it is not taken');
		s:=Come;
		new.Block.Block:=new.Block.Block+[0];
		s.Say(fkNotice, MSG_NEW_BLOCK, new.Write);
		Ends(s, True, True, 'a new block with a tail');
		s:=Come;
		new.Block:=TzBlockBytes.Create(tip.Block, tip.Txs);
		new.Count:=4000000000;
		s.Say(fkNotice, MSG_NEW_BLOCK, new.Write);
		Ends(s, True, True, 'a known block and an impossible count with it');

		// зовёт за собой и обманывает
		s:=Come(False);
		Check(s.Hello(50, RndHash) and s.Hears(fkNotice, MSG_ASK_CHAIN, frame), 'the node asks a guest who has more');
		askChain:=TzAskChain.Read(frame.Data);
		Check((Length(askChain.Hashes)=7) and (askChain.Hashes[0]=tip.Hash) and (askChain.Hashes[1]=house.Chain.Store.BlockHash(39))
			and (askChain.Hashes[5]=house.Chain.Store.BlockHash(9)) and (askChain.Hashes[6]=GenesisHash), 'and names its own blocks, rarer and rarer');
		t.Town.Live(170);
		Check(not s.IsCut, 'it waits for three minutes');
		t.Town.Live(15);
		Ends(s, True, False, 'no answer about the chain');
		s:=Come(False);
		s.Hello(50, RndHash);
		part.Start:=40;
		part.Count:=50;
		part.Hashes:=[tip.Hash, RndHash, RndHash];
		s.Say(fkNotice, MSG_CHAIN, part.Write);
		Check(s.Hears(fkNotice, MSG_ASK_BLOCKS, frame) and (Length(TzAskBlocks.Read(frame.Data).Blocks)=2), 'only unknown blocks are asked for');
		blocks:=Default(TzBlocks);
		blocks.Count:=50;
		blocks.Blocks:=[TzBlockBytes.Create(tip.Block, tip.Txs), TzBlockBytes.Create(tip.Block, tip.Txs)];
		s.Say(fkNotice, MSG_BLOCKS, blocks.Write);
		Ends(s, True, True, 'not those blocks');
		s:=Come(False);
		s.Hello(50, RndHash);
		s.Say(fkNotice, MSG_CHAIN, part.Write);
		blocks.Blocks:=[];
		blocks.Missed:=[RndHash];
		s.Say(fkNotice, MSG_BLOCKS, blocks.Write);
		Ends(s, True, False, 'it has no longer those blocks');
		s:=Come(False);
		s.Hello(50, RndHash);
		part.Hashes:=[tip.Hash];
		s.Say(fkNotice, MSG_CHAIN, part.Write);
		Ends(s, True, False, 'promises without names');
		s:=Come(False);
		s.Hello(50, RndHash);
		part.Hashes:=[RndHash];
		s.Say(fkNotice, MSG_CHAIN, part.Write);
		Ends(s, True, False, 'a chain that begins nowhere');
		s:=Come(False);
		s.Hello(50, RndHash);
		part.Hashes:=[tip.Hash, RndHash];
		part.Count:=40;
		s.Say(fkNotice, MSG_CHAIN, part.Write);
		Ends(s, True, True, 'a chain longer than itself');
		s:=Come(False);
		block:=t.Lab.Make(tip, 200, 1, nil, lfSignature);
		s.Hello(42, block.Hash);
		part.Count:=42;
		part.Hashes:=[tip.Hash, block.Hash];
		s.Say(fkNotice, MSG_CHAIN, part.Write);
		blocks:=Default(TzBlocks);
		blocks.Count:=42;
		blocks.Blocks:=[TzBlockBytes.Create(block.Block, block.Txs)];
		s.Say(fkNotice, MSG_BLOCKS, blocks.Write);
		Ends(s, True, True, 'a wrong block among those we have asked for');
		Check((house.Chain.Tail.Height=41) and (house.Node.Sync.Leader=nil), 'after all the liars the chain is the same, and nobody is followed');

		// все места
		for i:=1 to 8 do guests.Add(TStranger.Create(t.Town, house, '91.1.1.1:'+IntToStr(4000+i)));
		Check(guests[7].IsLetIn, 'eight guests from one address');
		guests.Add(TStranger.Create(t.Town, house, '91.1.1.1:5000'));
		Check(not guests[8].IsLetIn, 'and not the ninth');
		count:=0;
		for i:=1 to 150 do
			begin
				guests.Add(TStranger.Create(t.Town, house, Format('92.1.%d.1:5000', [i])));
				if guests.Last.IsLetIn then Inc(count);
			end;
		Check(count=120, Format('128 guests at most, %d', [8+count]));
		guests.Clear;
		t.Town.Live(5);
		Check(house.Node.Neighbours.Count=0, 'and all are gone');

		// обида проходит
		Inc(number);
		s:=Come(False);
		s.Raw(RndBytes(50));
		s.Free;
		t.Town.Live(590);
		s:=TStranger.Create(t.Town, house, Address);
		Check(not s.IsLetIn, 'ten minutes have not passed yet');
		s.Free;
		t.Town.Live(20);
		s:=TStranger.Create(t.Town, house, Address);
		Check(s.IsLetIn, 'now they have');
		s.Free;
	finally
		if Failed>0 then t.Tell(12);
		guests.Free;
		t.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// Сравнивать обязаны честно: на «не меньше — значит, больше» сортировка уходит за край массива
function Sign_(_Value: Double): Integer;
begin
	Result:=0;
	if _Value<0 then Result:=-1 else if _Value>0 then Result:=1;
end;
//----------------------------------------------------------------------------------------------------------------------
function PlaceOf(_Lab: TzLab; const _Hash: TzHash): TzLabBlock;
begin
	for Result in _Lab.Blocks do
		if Result.Hash=_Hash then Exit;
	raise Exception.Create('The lab does not know the block');
end;
//----------------------------------------------------------------------------------------------------------------------
// Настоящая точка кривой, какая именно — не важно
function BaseTimesTwo: TzPoint;
begin
	Result:=TwoProducts(ScalarOf(HashOf(TBytes.Create(2))), BaseMultiples, TzHash.Zero, BaseMultiples);
end;
//----------------------------------------------------------------------------------------------------------------------
// Кошелёк хозяина: по закрытой половине ключа просмотра узнаёт свои монеты. Обе половины адреса BaseTimesTwo — одно и то же число
function IsForOwner(const _Tx: TzTx): Boolean;
var
	field: TzExtraField;
	point, shared: TzPoint;
	secret: TzHash;
	w: TzWriter;
	i, k: Integer;
begin
	Result:=TzExtra.Parse(_Tx.Extra).Find(ekKey, field) and ReadPoint(field.Hash, point);
	if not Result then Exit;
	secret:=ScalarOf(HashOf(TBytes.Create(2)));
	for i:=0 to High(_Tx.Outputs) do
		begin
			shared:=TwoProducts(secret, MultiplesOf(point), TzHash.Zero, BaseMultiples);
			for k:=1 to 3 do shared:=PointDouble(shared);
			w.Clear;
			w.Hash(WritePoint(shared));
			w.Num(UInt64(i));
			if WritePoint(TwoProducts(ScalarAdd(ScalarOf(w.ToHash), secret), BaseMultiples, TzHash.Zero, BaseMultiples))<>_Tx.Outputs[i].Key then Exit(False);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
function FindWork(var _Block: TzBlock; _Difficulty: UInt64): Boolean;
var
	work_: TzWork;
	hash: TzHash;
	i: Integer;
begin
	work_:=TzWork.Create;
	try
		for i:=1 to 100000 do
			begin
				if work_.IsDone(_Block, _Difficulty, hash) then Exit(True);
				Inc(_Block.Nonce);
			end;
		Result:=False;
	finally
		work_.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// ОДИНОЧЕСТВО
//----------------------------------------------------------------------------------------------------------------------
procedure TestLone;
var
	watch: TzLoneWatch;
	name: string;
begin
	ForkHeight:=FORK_HEIGHT_MAIN;
	TDirectory.CreateDirectory(LabFolder);
	name:=TPath.Combine(LabFolder, 'alone.txt');
	if TFile.Exists(name) then TFile.Delete(name);
	watch:=TzLoneWatch.Create(name);
	try
		// сложность 20 000 при блоке раз в 20 секунд — ровно тысяча хешей в секунду
		Check(watch.Look(0, 500, 10, 200, 1000)=0, 'just alone');
		Check(watch.Look(0, 500, 10, 200, 300999)=0, 'not five minutes yet');
		Check(watch.Look(1, 500, 10, 200, 301000)=0, 'somebody has come');
		Check(watch.Look(0, 500, 10, 200, 302000)=0, 'and has gone');
		Check(watch.Look(0, 500, 20000, 200, 700000)=0, 'the network is big enough');
		Check(watch.Look(0, 500, 10, 0, 700000)=0, 'nothing to throw away');
		Check(watch.Look(0, 500, 19999, 200, 700000)=100, 'a hundred at most');
		Check(TFile.ReadAllText(name)='400', 'it is remembered');
		Check(watch.Look(0, 400, 10, 100, 9000000)=0, 'not twice');
		watch.Free;
		watch:=TzLoneWatch.Create(name);
		Check((watch.Look(0, 400, 10, 100, 1)=0) and (watch.Look(0, 400, 10, 100, 9000000)=0), 'not after a restart either');
		Check(watch.Look(0, 401, 10, 7, 9000000)=7, 'new blocks of the same kind go again');
		Check((watch.Look(3, 394, 10, 7, 9000000)=0) and not TFile.Exists(name), 'neighbours are here, all is forgotten');
		ForkHeight:=100;
		watch.Look(0, 500, 10, 200, 10000000);
		Check((watch.Look(0, 500, 480000, 200, 10300000)=0) and (watch.Look(0, 500, 479999, 200, 10300000)=100), 'after the fork the least is four times bigger');
	finally
		ForkHeight:=FORK_HEIGHT_MAIN;
		watch.Free;
		TFile.Delete(name);
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// ПЛАТЕЖИ В ГОРОДЕ
//----------------------------------------------------------------------------------------------------------------------
procedure TestTownPayments;
var
	t: TTownTest;
	a, b, c, d, hermit: TzHouse;
	tip, other: TzLabBlock;
	busy, nothing: TzHashSet;
	tx, second, third: TzTx;
	payments: TArray<TzTx>;
	s: TStranger;
	frame: TzFrame;
	new: TzNewTxs;
	ask: TzAskPool;
	setup: TzNodeSetup;
	template: TzTemplate;
	address: TzAddress;
	shift: UInt64;
	i: Integer;
	name: string;
	pool: TzPool;
	item: TzWaiting;
	chain: TzChain;
	bad: TBytes;
	size: UInt64;
	hours: TzHashSet;
	clock: TFunc<UInt64>;
	//------------------------------------------------------------------------------------------------------------------
	// с комиссией: без неё в очередь не берут
	function Pay(_Parent: TzLabBlock; _Busy: TzHashSet): TzTx;
	begin
		if not t.Lab.Pay(_Parent, _Busy, lfNone, Result, True) then raise Exception.Create('The lab is out of money');
	end;
	//------------------------------------------------------------------------------------------------------------------
	function CountIs(_Count: Integer): Boolean;
	var
		house: TzHouse;
	begin
		for house in t.Town.Houses do
			if not house.IsBurnt and (house.Node.Pool.Count<>_Count) then Exit(False);
		Result:=True;
	end;
	//------------------------------------------------------------------------------------------------------------------
begin
	t:=TTownTest.Create('payments');
	busy:=TzHashSet.Create;
	nothing:=TzHashSet.Create;
	try
		a:=t.Build(nil);
		b:=t.Build([a]);
		c:=t.Build([b]);
		tip:=t.Grow(t.Lab.Blocks[0], 60, 200, 1);
		for i:=0 to 2 do t.Give(t.Town.Houses[i], tip);
		t.Town.Live(5);

		tx:=Pay(tip, busy);
		Check(a.Node.Send(tx)=ofTaken, 'a payment is taken '+a.Node.Pool.Reason);
		t.Town.Live(2);
		Check(CountIs(1), 'and goes round the town');
		Check((a.Node.Send(tx)=ofKnown) and (c.Node.Send(tx)=ofKnown), 'only once');
		second:=tx;
		second.Unlock:=second.Unlock+1;
		Check(c.Node.Send(second)=ofWrong, 'the same coin by another payment is refused');
		d:=t.Build([c]);
		t.Town.Live(5);
		Check(CountIs(1), 'a newcomer asks what waits');

		// в блок
		address.Spend:=WritePoint(BaseTimesTwo);
		address.View:=address.Spend;
		template:=TzTemplate.Make(b.Chain, b.Node.Pool, address);
		Check((Length(template.Block.TxHashes)=1) and (template.Block.TxHashes[0]=tx.Hash) and (template.Height=61), 'the payment is in the next block');
		Check(IsForOwner(template.Block.Miner), 'the owner of the address will find its coins');
		MarkInRoot(template.Block);
		Check(FindWork(template.Block, template.Difficulty), 'the work is found');
		Check(b.Node.TakeOwn(template.Block)=vdAdded, 'our own block is good '+b.Chain.Reason);
		t.Town.Live(2);
		Check(CountIs(0) and (a.Chain.Tail.Height=62) and (d.Chain.Tail.Hash=b.Chain.Tail.Hash), 'the block goes round, and nobody waits any more');
		Check(c.Node.Send(tx)=ofKnown, 'what is in the chain does not wait again');

		// блок ушёл в ветку — платёж снова ждёт
		other:=t.Grow(tip, 1, 20);
		third:=Pay(other, busy);
		other:=t.Lab.Make(other, 20, 0, [tx, third], lfNone);
		other:=t.Lab.Make(other, 20, 0, nil, lfNone);
		a.Chain.RollBack(60);
		Check(a.Node.Pool.Count=1, 'after a roll back the payment waits again');
		t.Give(a, other);
		Check((a.Node.Pool.Count=0) and (a.Chain.Tail.Hash=other.Hash), 'the other branch has it too');
		t.Town.Live(320);
		Check(t.IsAgreed(other) and CountIs(0), 'all are on the other branch');

		// чужак с негодными платежами
		s:=TStranger.Create(t.Town, a, '97.1.1.1:5000');
		s.Hello(a.Chain.Tail.Height, a.Chain.Tail.Hash);
		Check(s.Hears(fkNotice, MSG_ASK_POOL, frame) and (TzAskPool.Read(frame.Data).Txs=nil), 'a guest is asked what waits there');
		new.Txs:=nil;
		for i:=1 to 100 do new.Txs:=new.Txs+[TBytes.Create(1, 2, 3)];
		s.Say(fkNotice, MSG_NEW_TXS, new.Write);
		Check(not s.IsCut, 'a hundred of wrong payments are forgiven');
		payments:=[Pay(other, busy), Pay(other, busy)];
		new.Txs:=[TzBlockBytes.BytesOf(payments[0]), TzBlockBytes.BytesOf(payments[1])];
		s.Say(fkNotice, MSG_NEW_TXS, new.Write);
		t.Town.Live(2);
		Check(CountIs(2), 'good payments of a guest go round the town');
		Check(not s.Hears(fkNotice, MSG_NEW_TXS, frame), 'but not back');
		ask.Txs:=[payments[0].Hash, RndHash];
		s.Say(fkNotice, MSG_ASK_POOL, ask.Write);
		Check(s.Hears(fkNotice, MSG_NEW_TXS, frame) and (Length(TzNewTxs.Read(frame.Data).Txs)=1) and (HashOf(TzNewTxs.Read(frame.Data).Txs[0])=payments[1].Hash), 'the guest gets what it lacks');
		new.Txs:=[TBytes.Create(1, 2, 3)];
		s.Say(fkNotice, MSG_NEW_TXS, new.Write);
		Check(s.IsCut, 'and the hundred and first is not');
		s.Free;

		// тот, кого ещё догоняем, говорит о монетах, которых мы, может быть, не знаем
		s:=TStranger.Create(t.Town, a, '97.1.1.2:5000');
		s.Hello(a.Chain.Tail.Height+10, RndHash);
		new.Txs:=[TzBlockBytes.BytesOf(Pay(other, busy))];
		s.Say(fkNotice, MSG_NEW_TXS, new.Write);
		Check(a.Node.Pool.Count=2, 'payments are not taken while we are behind');
		s.Free;

		// платёж, который сам назвал свой час: ждёт и ходит по городу, но в блок не попадает
		pool:=TzPool.Create(b.Chain);
		t.Lab.Lifetime:=b.Chain.Clock()+100;
		// монеты этих платежей останутся целы: в город они не пойдут
		hours:=TzHashSet.Create;
		if not t.Lab.Pay(other, hours, lfNone, tx) then raise Exception.Create('The lab is out of money');
		Check((pool.Offer(tx)=ofTaken) and (Length(pool.Ready)=1), 'a payment with its own hour needs no fee '+pool.Reason);
		Check(TzTemplate.Make(b.Chain, pool, address).Block.TxHashes=nil, 'but it is never in a block');
		t.Lab.Lifetime:=b.Chain.Clock()-1;
		t.Lab.Pay(other, hours, lfNone, second);
		Check((pool.Offer(second)=ofWrong) and pool.Reason.Contains('has passed'), 'the hour has passed');
		t.Lab.Lifetime:=b.Chain.Clock()+TzPool.LIVES+10000;
		t.Lab.Pay(other, hours, lfNone, second);
		Check((pool.Offer(second)=ofWrong) and pool.Reason.Contains('too long'), 'the hour is too far');
		t.Lab.Lifetime:=0;
		hours.Free;
		pool.Clean;
		Check(pool.Count=1, 'its hour has not come');
		clock:=b.Chain.Clock;
		b.Chain.Clock:=
			function: UInt64
			begin
				Result:=clock()+100;
			end;
		pool.Clean;
		Check(pool.Count=0, 'its hour has come');
		b.Chain.Clock:=clock;
		pool.Free;
		b.Node.Pool.Clean;

		// файл
		name:=TPath.Combine(LabFolder, 'payments.data');
		a.Node.Pool.Save(name);
		a.Node.Pool.Save(name);
		chain:=OpenLab(FORK_HEIGHT_MAIN, 'poolfile');
		pool:=TzPool.Create(chain);
		pool.Load(name);
		Check((pool.Count=2) and (Length(pool.Ready)=0), 'the pool is read, and nothing of it fits another chain');
		pool.Free;
		CloseLab(chain);
		pool:=TzPool.Create(a.Chain);
		pool.Load(name);
		Check((Length(pool.Ready)=2) and pool.Find(payments[1].Hash, item) and not item.IsFromBlock, 'and here everything is ready');
		pool.Free;
		bad:=TFile.ReadAllBytes(name);
		SetLength(bad, Length(bad)-10);
		TFile.WriteAllBytes(name, bad);
		pool:=TzPool.Create(a.Chain);
		pool.Load(name);
		Check(pool.Count=1, 'half a file gives what is whole');
		TFile.Delete(name);

		// мест мало: лучший вытесняет худшего, худший — никого
		pool.Free;
		pool:=TzPool.Create(a.Chain);
		pool.CountLimit:=3;
		payments:=nil;
		for i:=1 to 6 do payments:=payments+[Pay(other, busy)];
		TArray.Sort<TzTx>(payments, TComparer<TzTx>.Construct(
			function(const _A, _B: TzTx): Integer
			begin
				Result:=Sign_((_A.InputSum-_A.OutputSum)/_A.Size-(_B.InputSum-_B.OutputSum)/_B.Size);
			end));
		for i:=1 to 3 do Check(pool.Offer(payments[i])=ofTaken, 'there is room '+pool.Reason);
		// в блок — на четверть больше обычного, и ни байтом больше
		size:=100*(UInt64(pool.Bytes)+MINER_TX_RESERVE) div 125;
		Check((Length(pool.Choose(size+1, High(UInt64)))=3) and (Length(pool.Choose(size-1, High(UInt64)))=2) and (Length(pool.Choose(size+1, UInt64(pool.Bytes)-1))=2), 'a quarter over the usual size');
		Check((pool.Offer(payments[0])=ofNoRoom) and (pool.Count=3), 'the cheapest finds no room');
		Check((pool.Offer(payments[5])=ofTaken) and (pool.Count=3) and not pool.Find(payments[1].Hash, item) and pool.Find(payments[2].Hash, item), 'a better one pushes out the worst');
		pool.BytesLimit:=pool.Bytes+payments[4].Size-1;
		pool.CountLimit:=10;
		Check((pool.Offer(payments[4])=ofTaken) and not pool.Find(payments[2].Hash, item), 'and so do bytes');
		// время идёт
		shift:=0;
		a.Chain.Clock:=
			function: UInt64
			begin
				Result:=1800000000+shift;
			end;
		pool.Free;
		pool:=TzPool.Create(a.Chain);
		Check(pool.Offer(payments[4])=ofTaken, 'a payment before its time');
		shift:=TzPool.LIVES;
		pool.Clean;
		Check(pool.Count=1, 'four hours are not over');
		Inc(shift);
		pool.Clean;
		Check((pool.Count=0) and (pool.Offer(payments[4])=ofForgotten), 'now they are, and it is not taken back from the neighbours');
		Inc(shift, TzPool.REMEMBERS+1);
		pool.Clean;
		Check(pool.Offer(payments[4])=ofTaken, 'after a day it is a new one');
		t.Give(a, t.Lab.Make(other, 20, 0, [payments[4]], lfNone));
		Check(pool.Count=0, 'it has got into a block');
		pool.Free;

		// отшельник: добыл свою ветку, остался без соседей и сам с неё сошёл
		setup:=TzNodeSetup.Usual;
		hermit:=t.Town.Build([b], setup);
		Check(setup.IsLoneForbidden and hermit.Node.IsAlone, 'a new node is alone');
		t.Town.Live(30);
		Check(not hermit.Node.IsAlone and (hermit.Chain.Tail.Hash=b.Chain.Tail.Hash), 'and then is not');
		t.Town.Split([0, 0, 0, 0, 1]);
		tip:=PlaceOf(t.Lab, b.Chain.Tail.Hash);
		other:=tip;
		for i:=1 to 25 do other:=t.Lab.Make(other, 200, 0, nil, lfNone);
		t.Give(hermit, other);
		Check(hermit.Node.IsAlone, 'the hermit may not mine');
		t.Town.Live(200);
		t.Town.Split([0, 0, 0, 0, 0]);
		t.Town.Live(900);
		Check(hermit.Chain.Tail.Hash=b.Chain.Tail.Hash, 'the hermit has left its own branch by itself');
	finally
		if Failed>0 then t.Tell(12);
		nothing.Free;
		busy.Free;
		t.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// ПОВАДКИ: кому звонить, сколько ждать и что говорить без спроса
//----------------------------------------------------------------------------------------------------------------------
procedure TestTownManners;
var
	t: TTownTest;
	a, b, c, d: TzHouse;
	tip: TzLabBlock;
	s, other: TStranger;
	frame: TzFrame;
	new: TzNewBlock;
	setup: TzNodeSetup;
	nobody: TzPeerAddress;
	source: TzChainFile;
	stored: TzStoredBlock;
	height: UInt32;
	i: Integer;
	hello: TzHello;
	n: TzNeighbour;
	name: string;
begin
	t:=TTownTest.Create('manners');
	try
		a:=t.Build(nil);
		b:=t.Build([a]);
		tip:=t.Grow(t.Lab.Blocks[0], 20, 200);
		t.Give(a, tip);
		Check(t.Town.Wait(20, function: Boolean begin Result:=t.IsAgreed(tip); end), 'two neighbours');

		// о чём промолчали, узнают при сверке
		t.Town.Live(20);
		tip:=t.Grow(tip, 1, 200);
		t.Give(a, tip);
		t.Town.Live(200);
		Check(b.Chain.Tail.Height=21, 'nobody knows of a block kept in silence');
		Check(t.Town.Wait(110, function: Boolean begin Result:=t.IsAgreed(tip); end), 'till the next comparison');

		// новый блок — всем, кроме приславшего, и на шаг дальше
		s:=TStranger.Create(t.Town, a, '95.1.1.1:5000');
		other:=TStranger.Create(t.Town, a, '95.1.1.2:5000');
		s.Hello(22, tip.Hash);
		other.Hello(22, tip.Hash);
		tip:=t.Lab.Make(tip, 200, 1, nil, lfNone);
		new.Block:=TzBlockBytes.Create(tip.Block, tip.Txs);
		new.Count:=23;
		new.Hop:=4;
		s.Say(fkNotice, MSG_NEW_BLOCK, new.Write);
		Check(t.IsAgreed(tip), 'a block of a guest is taken and told');
		Check(not s.Hears(fkNotice, MSG_NEW_BLOCK, frame), 'but not to the guest itself');
		Check(other.Hears(fkNotice, MSG_NEW_BLOCK, frame) and (TzNewBlock.Read(frame.Data).Hop=5) and IsSameBytes(TzNewBlock.Read(frame.Data).Block, new.Block), 'the other one hears it');
		s.Say(fkNotice, MSG_NEW_BLOCK, new.Write);
		Check(not other.Hears(fkNotice, MSG_NEW_BLOCK, frame), 'once');
		// замолчал совсем
		t.Town.Live(700);
		Check(not s.IsCut, 'silence of eleven minutes is forgiven');
		t.Town.Live(40);
		Check(s.IsCut and other.IsCut, 'and of twelve is not');
		Check((a.Friends>=1) and (b.Friends>=1), 'those who compare their chains are not silent');
		s.Free;
		other.Free;

		// визитка с портом, по которому никто не отвечает или отвечает другой
		s:=TStranger.Create(t.Town, a, '95.1.1.3:5000');
		hello.Card:=Default(TzCard);
		hello.Card.Network:=NetworkId;
		hello.Card.Id:=777;
		hello.Card.Port:=5000;
		hello.Tip:=a.Node.Sync.Tip;
		s.Say(fkQuestion, MSG_HELLO, hello.Write);
		t.Town.Live(10);
		s.Free;
		Check(Length(a.Node.Book.Known)=1, 'who cannot be called back is not told of');
		b.Alias:=TzPeerAddress.FromV4(95, 1, 1, 4, 6000);
		s:=TStranger.Create(t.Town, a, '95.1.1.4:5000');
		hello.Card.Port:=6000;
		s.Say(fkQuestion, MSG_HELLO, hello.Write);
		t.Town.Live(10);
		s.Free;
		Check(Length(a.Node.Book.Known)=1, 'nor the one instead of whom another answers');

		// тот же дом по другому адресу и собственный адрес
		c:=t.Build([b]);
		setup:=TzNodeSetup.Usual;
		setup.Friends:=[b.Address, b.Alias, TzPeerAddress.FromV4(80, 1, 0, 4, 33711)];
		d:=t.Town.Build(nil, setup);
		Check(d.Address=setup.Friends[2], 'the fourth house has itself among its friends');
		t.Town.Live(100);
		Check(Pos('it is this node itself', d.Log)>0, 'a node knows itself');
		Check(Pos('by another address', d.Log)>0, 'and a neighbour with two addresses');
		Check((d.Node.Stage=sgReady) and (Pos('Up to date with the network', d.Log)>0), 'it tells when it has caught up');
		t.Town.Live(900);
		Check((Length(d.Log.Split(['it is this node itself']))=2) and (Length(d.Log.Split(['by another address']))=2), 'and calls neither of them again: '+IntToStr(Length(d.Log.Split(['by another address']))-1));
		Check(t.IsAgreed(tip) and (c.Friends>=2), 'all the same it works');

		// мёртвому адресу звонят всё реже
		nobody:=TzPeerAddress.FromV4(96, 1, 1, 1, 33711);
		setup:=TzNodeSetup.Usual;
		setup.Only:=[nobody, a.Address];
		d:=t.Town.Build(nil, setup);
		t.Town.Live(3600);
		Check((d.Calls>=8) and (d.Calls<=20), Format('calls in an hour to the dead address: %d', [d.Calls]));
		i:=0;
		for n in d.Node.Neighbours do
			if not n.IsGuest and not (n.Address=a.Address) then Inc(i);
		Check((i=0) and (d.Friends>0), 'and only the named ones are called');
		// а когда соседей нет вовсе — часто: вдруг пропала своя сеть
		setup.Only:=[nobody];
		d:=t.Town.Build(nil, setup);
		t.Town.Live(600);
		Check((d.Calls>=20) and (d.Calls<=60), Format('calls in ten minutes when there is nobody else: %d', [d.Calls]));
		Check((d.Node.Stage=sgAlone) and (Length(d.Log.Split(['No other node answers']))=2), 'it says once that nobody answers');
		// посевной узел: к нему — только когда больше не к кому
		setup:=TzNodeSetup.Usual;
		setup.Seeds:=[a.Address];
		d:=t.Town.Build(nil, setup);
		t.Town.Live(100);
		Check((d.Friends>=2) and (Length(d.Node.Book.Known)>=1), Format('a newcomer finds everybody through a seed node: %d', [d.Friends]));
		setup:=TzNodeSetup.Usual;
		setup.Friends:=[a.Address];
		setup.Seeds:=[nobody];
		d:=t.Town.Build(nil, setup);
		t.Town.Live(300);
		i:=d.Friends;
		Check((i>0) and not d.Node.IsWaitedFor(nobody), 'who has friends does not trouble the seeds');
		// имена названы, а адресов за ними пока нет: звонить кому попало всё равно нельзя
		setup:=TzNodeSetup.Usual;
		setup.IsOnly:=True;
		setup.Friends:=[a.Address];
		d:=t.Town.Build(nil, setup);
		t.Town.Live(60);
		Check(d.Calls=0, 'only the named ones, though nobody knows yet where they are');
		d.Node.Learn(nil, [b.Address], nil);
		t.Town.Live(60);
		i:=0;
		for n in d.Node.Neighbours do
			if not n.IsGuest and not (n.Address=b.Address) then Inc(i);
		Check((d.Friends>0) and (i=0), 'and now it is known');
	finally
		if Failed>0 then t.Tell(12);
		t.Free;
	end;

	// цепочка длиннее десяти тысяч: хеши спрашивают не один раз. Столько не добудешь, берём настоящую
	if not TDirectory.Exists(CHAIN_FOLDER) then Exit;
	t:=TTownTest.Create('manners');
	source:=TzChainFile.Create(CHAIN_FOLDER);
	try
		// точка на последнем блоке: иначе полторы минуты ушло бы на медленный хеш каждого
		source.Load(0, 12001);
		name:=TPath.Combine(LabFolder, 'manners.txt');
		TFile.WriteAllText(name, '12000 '+source.ReadLoaded(12000).Block.Hash.ToHex);
		LoadCheckpoints(name);
		TFile.Delete(name);
		a:=t.Build(nil);
		b:=t.Build([a]);
		for height:=1 to 12000 do
			begin
				stored:=source.ReadLoaded(height);
				if a.Chain.Take(stored.Block, PaymentsOf(stored))<>vdAdded then Check(False, 'a block of the real chain '+a.Chain.Reason);
			end;
		Check(t.Town.Wait(300, function: Boolean begin Result:=b.Chain.Tail.Hash=a.Chain.Tail.Hash; end), Format('twelve thousand blocks: %u', [b.Chain.Tail.Height]));
		i:=Length(b.Log.Split(['Caught up']))-1;
		Check(i=1, 'at one go');
	finally
		if Failed>0 then t.Tell(12);
		source.Free;
		t.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// БУРЯ: блоки находят кто попало и где попало, город режут и сшивают, дома горят и строятся, чужаки шлют испорченное. Когда всё стихнет, цепочка у всех одна
//----------------------------------------------------------------------------------------------------------------------
procedure TestTownStorm(_Seed: UInt64);
var
	t: TTownTest;
	places: TDictionary<TzHash, TzLabBlock>;
	house, best: TzHouse;
	tip: TzLabBlock;
	round, i, alive, sinceSplit, guest: Integer;
	sides: TArray<Integer>;
	isSplit: Boolean;
	s: TStranger;
	new: TzNewBlock;
	part: TzChainPart;
	askChain: TzAskChain;
	askBlocks: TzAskBlocks;
	data: TBytes;
	command: UInt32;
	kind: TzFrameKind;
	//------------------------------------------------------------------------------------------------------------------
	function Any: TzHouse;
	begin
		repeat
			Result:=t.Town.Houses[Integer(Rnd(t.Town.Houses.Count))];
		until not Result.IsBurnt;
	end;
	//------------------------------------------------------------------------------------------------------------------
	procedure Heal;
	var
		k: Integer;
	begin
		SetLength(sides, t.Town.Houses.Count);
		for k:=0 to High(sides) do sides[k]:=0;
		t.Town.Split(sides);
		isSplit:=False;
	end;
	//------------------------------------------------------------------------------------------------------------------
begin
	Seed:=_Seed;
	t:=TTownTest.Create('storm'+UIntToStr(_Seed));
	places:=TDictionary<TzHash, TzLabBlock>.Create;
	try
		tip:=t.Grow(t.Lab.Blocks[0], 30, 200);
		for i:=0 to 5 do
			if i<2 then t.Build(nil) else t.Build([t.Town.Houses[0], t.Town.Houses[Integer(Rnd(i))]]);
		t.Build([t.Town.Houses[1], t.Town.Houses[2]]);
		for house in t.Town.Houses do t.Give(house, tip);
		for i:=0 to t.Lab.Blocks.Count-1 do places.Add(t.Lab.Blocks[i].Hash, t.Lab.Blocks[i]);
		t.Town.Live(400);
		isSplit:=False;
		sinceSplit:=0;
		guest:=0;
		for round:=1 to 150 do
			begin
				case Rnd(20) of
					0..9:
						if not isSplit or (sinceSplit<8)
						then
							begin
								// блок на своём последнем, и о нём рассказано. Два дома часто находят блок почти разом
								if isSplit then Inc(sinceSplit);
								for i:=0 to Integer(Rnd(2)) do
									begin
										house:=Any;
										tip:=t.Lab.Make(places[house.Chain.Tail.Hash], 100+Rnd(200), 0, nil, lfNone);
										places.AddOrSetValue(tip.Hash, tip);
										if house.Chain.Take(tip.Block, tip.Txs)=vdAdded then house.Node.Sync.Publish(tip.Block, tip.Txs);
									end;
							end;
					10:
						if not isSplit
						then
							begin
								SetLength(sides, t.Town.Houses.Count);
								for i:=0 to High(sides) do sides[i]:=Integer(Rnd(2));
								t.Town.Split(sides);
								isSplit:=True;
								sinceSplit:=0;
							end;
					11, 12: Heal;
					13:
						begin
							alive:=0;
							for house in t.Town.Houses do
								if not house.IsBurnt then Inc(alive);
							if (alive>5) and not isSplit then t.Town.Burn(Any);
						end;
					14: if (t.Town.Houses.Count<14) and not isSplit then t.Build([Any, Any]);
				else
					begin
						// чужак: знакомится и шлёт что-то похожее на правду, но испорченное
						Inc(guest);
						house:=Any;
						s:=TStranger.Create(t.Town, house, Format('93.%d.%d.1:5000', [guest div 250, guest mod 250]));
						s.Hello(house.Chain.Tail.Height+UInt32(Rnd(3)), RndHash);
						for i:=1 to 6 do
							begin
								tip:=t.Lab.Blocks[Integer(Rnd(t.Lab.Blocks.Count))];
								new.Block:=TzBlockBytes.Create(tip.Block, tip.Txs);
								new.Count:=house.Chain.Tail.Height;
								new.Hop:=1;
								part.Start:=house.Chain.Tail.Height-1;
								part.Count:=house.Chain.Tail.Height+1;
								part.Hashes:=[house.Chain.Tail.Hash, tip.Hash, RndHash];
								askChain.Hashes:=[tip.Hash, GenesisHash];
								askBlocks.Blocks:=[tip.Hash, RndHash];
								askBlocks.Txs:=[tip.Hash];
								case Rnd(5) of
									0: begin command:=MSG_CHAIN; data:=part.Write; end;
									1: begin command:=MSG_ASK_CHAIN; data:=askChain.Write; end;
									2: begin command:=MSG_ASK_BLOCKS; data:=askBlocks.Write; end;
									3: begin command:=MSG_COMPARE; data:=new.Write; end;
								else
									begin command:=MSG_NEW_BLOCK; data:=new.Write; end;
								end;
								if Rnd(4)>0 then data:=Damage(data);
								kind:=TzFrameKind(Rnd(3));
								data:=TzFrame.Create(kind, command, data).ToBytes;
								if Rnd(10)=0 then data:=Damage(data);
								s.Raw(data);
							end;
						s.Free;
					end;
				end;
				t.Town.Live(Integer(Rnd(20)));
			end;
		Heal;
		// последнее слово: блок, после которого у одной ветки работы больше, чем у прочих
		t.Town.Live(700);
		best:=Any;
		for house in t.Town.Houses do
			if not house.IsBurnt and (house.Chain.Tail.Work>best.Chain.Tail.Work) then best:=house;
		tip:=t.Find(best, places[best.Chain.Tail.Hash]);
		Check(t.Town.Wait(700, function: Boolean begin Result:=t.IsAgreed(tip); end), Format('the storm %u is over, and all have the same chain', [_Seed]));
		i:=0;
		for house in t.Town.Houses do Inc(i, Length(house.Log.Split(['Another branch from']))-1);
		Check(i>=5, Format('the storm %u was a storm: %d times a node went over to another branch', [_Seed, i]));
		for house in t.Town.Houses do
			if not house.IsBurnt then CheckSameAsFresh(house.Chain, 'storm'+UIntToStr(_Seed));
	finally
		if Failed>0 then t.Tell(12);
		places.Free;
		t.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// НАСТОЯЩИЕ СОКЕТЫ, 127.0.0.1: два узла догоняют друг друга, пока чужаки шлют мусор, молчат и пропадают на полуслове
//----------------------------------------------------------------------------------------------------------------------
procedure TestSockets;
var
	names: TArray<TArray<string>>;
	lab: TzLab;
	chains: array[0..1] of TzChain;
	nets: array[0..1] of TzNet;
	tip: TzLabBlock;
	places, limits: array[0..1] of TzPeerAddress;
	setup: TzNodeSetup;
	i, k: Integer;
	log: string;
	port: Integer;
	started: UInt64;
	note: TProc<string>;
	countOf: TFunc<Integer, UInt32>;
	//------------------------------------------------------------------------------------------------------------------
	function Wait(const _What: TFunc<Boolean>): Boolean;
	var
		limit: UInt64;
	begin
		limit:=GetTickCount64+15000;
		repeat
			Result:=_What();
			if not Result then Sleep(50);
		until Result or (GetTickCount64>limit);
	end;
	//------------------------------------------------------------------------------------------------------------------
	procedure Bother(_Kind: Integer);
	var
		socket: TSocket;
		error: Integer;
		data: TBytes;
		stop: Boolean;
	begin
		stop:=False;
		socket:=zTcpConnect(places[0].ToEndpoint, 2000, @stop, error);
		if socket=INVALID_SOCKET then Exit;
		case _Kind mod 4 of
			0: data:=RndBytes(3000);
			1: data:=Copy(TzFrame.Create(fkQuestion, MSG_HELLO, RndBytes(500)).ToBytes, 0, 200);      // пропадёт на полуслове
			2: data:=TzFrame.Create(fkQuestion, MSG_PING, TBytes.Create(1, $11, 1, 1, 1, 1, 2, 1, 1, 0)).ToBytes;
			3: data:=nil;
		end;
		if data<>nil then zTcpSendAll(socket, data[0], Length(data), GetTickCount64+2000, @stop, error);
		if _Kind mod 2=1 then zTcpResetOnClose(socket);
		closesocket(socket);
	end;
	//------------------------------------------------------------------------------------------------------------------
begin
	// у каждой программы свой порт: проверок бывает несколько сразу
	port:=43000+Integer(GetCurrentProcessId mod 3000)*2;
	lab:=TzLab.Create(55);
	log:='';
	note:=
		procedure(_Line: string)
		begin
			TMonitor.Enter(lab);
			try
				log:=log+_Line+#10;
			finally
				TMonitor.Exit(lab);
			end;
		end;
	countOf:=
		function(_Which: Integer): UInt32
		var
			count: UInt32;
		begin
			nets[_Which].InNode(
				procedure
				begin
					count:=chains[_Which].Tail.Height;
				end);
			Result:=count;
		end;
	for i:=0 to 1 do chains[i]:=OpenLab(FORK_HEIGHT_MAIN, 'sockets'+IntToStr(i));
	tip:=lab.Blocks[0];
	for i:=1 to 600 do tip:=lab.Make(tip, 200, Ord(i mod 40=0), nil, lfNone);
	for i:=1 to lab.Blocks.Count-1 do chains[0].Take(lab.Blocks[i].Block, lab.Blocks[i].Txs);
	Check(chains[0].Tail.Height=601, 'the first node has the chain');
	for i:=0 to 1 do places[i]:=TzPeerAddress.FromV4(127, 0, 0, 1, Word(port+i));
	FillChar(limits, SizeOf(limits), 0);
	// друг, которого нет
	limits[0]:=TzPeerAddress.FromV4(127, 0, 0, 1, 1);

	for i:=0 to 1 do
		begin
			setup:=TzNodeSetup.Usual;
			setup.Port:=places[i].Port;
			names:=nil;
			// второй знает первого только по имени
			if i=1
			then
				begin
					setup.Friends:=[limits[0]];
					names:=[['localhost:'+IntToStr(port), 'no-such-node.invalid:1'], nil, nil];
				end;
			nets[i]:=TzNet.Create(chains[i], setup, [places[i]], chains[i].Store.Folder, note, names);
		end;
	for k:=0 to 60 do Bother(k);
	Check(Wait(function: Boolean begin Result:=countOf(1)=601; end), 'the second node has caught up over the sockets, '+UIntToStr(countOf(1)));
	Check(countOf(0)=601, 'and the first one is alive');
	for i:=1 to 5 do
		begin
			tip:=lab.Make(tip, 200, 0, nil, lfNone);
			nets[i mod 2].InNode(
				procedure
				begin
					if chains[i mod 2].Take(tip.Block, tip.Txs)=vdAdded then nets[i mod 2].Node.Sync.Publish(tip.Block, tip.Txs);
				end);
			Check(Wait(function: Boolean begin Result:=(countOf(0)=UInt32(601+i)) and (countOf(1)=UInt32(601+i)); end), 'a new block goes both ways');
		end;
	// ошибка в чужой процедуре возвращается тому, кто её прислал
	try
		nets[0].InNode(
			procedure
			begin
				raise EzRefused.Create('mine');
			end);
		Check(False, 'an error in the node is lost');
	except
		on e: EzRefused do Check(e.Message='mine', 'an error comes back');
	end;
	Check(Wait(
		function: Boolean
		var
			count: Integer;
		begin
			nets[0].InNode(
				procedure
				begin
					count:=nets[0].Node.Neighbours.Count;
				end);
			Result:=count<=2;
		end), 'strangers do not stay');
	started:=GetTickCount64;
	for i:=1 downto 0 do nets[i].Free;
	Check(GetTickCount64-started<8000, Format('the network stops quickly, %d ms', [GetTickCount64-started]));
	Check(not log.Contains('ERROR'), 'no errors of our own: '+log);
	Check(chains[0].Tail.Hash=chains[1].Tail.Hash, 'the same chain');
	for i:=0 to 1 do CloseLab(chains[i]);
	lab.Free;
	// замыкания держат друг друга, и сами не уйдут
	countOf:=nil;
	note:=nil;
end;
//----------------------------------------------------------------------------------------------------------------------
// ОТВЕТЫ КОШЕЛЬКАМ: одни и те же вопросы двум узлам, C++ и нашему, с одной и той же цепочкой
//----------------------------------------------------------------------------------------------------------------------
// Один вопрос по HTTP
function AskHttp(_Port: Word; const _Path: string; const _Body: TBytes; out _Reply: TBytes): Integer;
var
	socket: TSocket;
	error, size, head: Integer;
	stop: Boolean;
	data, chunk: TBytes;
	text: string;
	length_: Integer;
begin
	Result:=0;
	_Reply:=nil;
	stop:=False;
	socket:=zTcpConnect(TzPeerAddress.FromV4(127, 0, 0, 1, _Port).ToEndpoint, 3000, @stop, error);
	if socket=INVALID_SOCKET then raise Exception.CreateFmt('Nobody listens on the port %d', [_Port]);
	try
		data:=TEncoding.ANSI.GetBytes(Format('POST %s HTTP/1.1'#13#10'Host: 127.0.0.1'#13#10'Content-Length: %d'#13#10#13#10, [_Path, Length(_Body)]))+_Body;
		zTcpSendAll(socket, data[0], Length(data), GetTickCount64+5000, @stop, error);
		data:=nil;
		SetLength(chunk, 65536);
		length_:=-1;
		head:=0;
		repeat
			if (length_>=0) and (Length(data)>=head+length_) then Break;
			size:=zTcpRecv(socket, chunk[0], Length(chunk), GetTickCount64+20000, @stop, error);
			if size<=0 then raise Exception.CreateFmt('No answer from the port %d to %s', [_Port, _Path]);
			data:=data+Copy(chunk, 0, size);
			if length_>=0 then Continue;
			text:=TEncoding.ANSI.GetString(data);
			head:=Pos(#13#10#13#10, text);
			if head=0 then Continue;
			Inc(head, 3);
			text:=LowerCase(Copy(text, 1, head));
			Result:=StrToInt(Copy(text, 10, 3));
			length_:=0;
			if Pos('content-length: ', text)>0 then length_:=StrToInt(Copy(text, Pos('content-length: ', text)+16, 20).Split([#13])[0]);
		until False;
		_Reply:=Copy(data, head, length_);
	finally
		closesocket(socket);
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
type
	// Спрашивает обоих и сличает
	TPairAsker = class
	private
		FTheirs, FOurs: Word;
		FCount: Integer;
		procedure Differ(const _What: string; const _Theirs, _Ours: TBytes);
	public
		constructor Create(_Theirs, _Ours: Word);
		// Ответ C++-узла
		function Bin(const _Path: string; const _Body: TBytes): TBytes;
		// _Except — поля, которые вправе отличаться: каждое на любой глубине
		function Json(const _Path, _Body: string; const _Except: array of string): string;
		function Rpc(const _Method, _Params: string; const _Except: array of string): string; overload;
		function Rpc(const _Method, _Params: string): string; overload;
		property Count: Integer read FCount;
	end;
//----------------------------------------------------------------------------------------------------------------------
constructor TPairAsker.Create(_Theirs, _Ours: Word);
begin
	inherited Create;
	FTheirs:=_Theirs;
	FOurs:=_Ours;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TPairAsker.Differ(const _What: string; const _Theirs, _Ours: TBytes);
begin
	Check(False, _What);
	if Failed>8 then Exit;
	Writeln('    theirs ', Copy(TEncoding.ANSI.GetString(_Theirs), 1, 1500));
	Writeln('    ours   ', Copy(TEncoding.ANSI.GetString(_Ours), 1, 1500));
end;
//----------------------------------------------------------------------------------------------------------------------
function TPairAsker.Bin(const _Path: string; const _Body: TBytes): TBytes;
var
	ours: TBytes;
	code, i: Integer;
begin
	Inc(FCount);
	code:=AskHttp(FTheirs, _Path, _Body, Result);
	if (code=AskHttp(FOurs, _Path, _Body, ours)) and (Length(ours)=Length(Result)) and CompareMem(Pointer(ours), Pointer(Result), Length(ours)) then Exit;
	i:=0;
	while (i<Length(ours)) and (i<Length(Result)) and (ours[i]=Result[i]) do Inc(i);
	Check(False, Format('%s: %d bytes and %d, the first different is %d', [_Path, Length(Result), Length(ours), i]));
	if Failed<=8 then Writeln('    theirs ', BytesToHex(Copy(Result, i-20, 60)), #13#10'    ours   ', BytesToHex(Copy(ours, i-20, 60)));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure Strip(_Json: TzJson; const _Except: array of string);
var
	name: string;
	i: Integer;
begin
	if _Json.Kind=jkList then
		for i:=0 to _Json.Count-1 do Strip(_Json[i], _Except);
	if _Json.Kind<>jkDict then Exit;
	for name in _Except do _Json.Remove(name);
	for name in _Json.Names do Strip(_Json.Find(name), _Except);
end;
//----------------------------------------------------------------------------------------------------------------------
function TPairAsker.Json(const _Path, _Body: string; const _Except: array of string): string;
var
	theirs, ours: TBytes;
	a, b: TzJson;
	code: Integer;
begin
	Inc(FCount);
	code:=AskHttp(FTheirs, _Path, TEncoding.UTF8.GetBytes(_Body), theirs);
	Result:=TEncoding.UTF8.GetString(theirs);
	if code<>AskHttp(FOurs, _Path, TEncoding.UTF8.GetBytes(_Body), ours)
	then
		begin
			Differ('another code of the answer to '+_Path+' '+_Body, theirs, ours);
			Exit;
		end;
	if (theirs=nil) or (ours=nil) or (code<>200)
	then
		begin
			if (theirs=nil)<>(ours=nil) then Differ('only one has answered '+_Path+' '+_Body, theirs, ours);
			Exit;
		end;
	a:=nil;
	b:=nil;
	try
		a:=TzJson.Parse(Result);
		b:=TzJson.Parse(TEncoding.UTF8.GetString(ours));
		Strip(a, _Except);
		Strip(b, _Except);
		if not a.Same(b) then Differ(_Path+' '+_Body, a.Write, b.Write);
	finally
		b.Free;
		a.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TPairAsker.Rpc(const _Method, _Params: string; const _Except: array of string): string;
begin
	Result:=Json('/json_rpc', Format('{"jsonrpc":"2.0","id":7,"method":"%s","params":%s}', [_Method, _Params]), _Except);
end;
//----------------------------------------------------------------------------------------------------------------------
function TPairAsker.Rpc(const _Method, _Params: string): string;
begin
	Result:=Rpc(_Method, _Params, []);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure CompareRpc(_Theirs, _Ours: Word);
var
	ask: TPairAsker;
	count, i, k: Integer;
	hashes, txs: TArray<string>;
	json, list: TzJson;
	reply: TBytes;
	w: TzParcelWriter;
	known: TArray<TzHash>;
	since, last: UInt64;
	parcel, other: TzParcel;
	amounts, sums: TArray<UInt64>;
	a, b: TArray<TzParcel>;
	text: string;
	//------------------------------------------------------------------------------------------------------------------
	function Field(const _Text: string; const _Path: array of string): string;
	var
		root, node: TzJson;
		name: string;
	begin
		root:=TzJson.Parse(_Text);
		try
			node:=root;
			for name in _Path do
				if node<>nil then node:=node.Find(name);
			if node=nil then Exit('');
			Result:=node.AsText;
			if Result='' then Result:=node.AsNumber;
		finally
			root.Free;
		end;
	end;
	//------------------------------------------------------------------------------------------------------------------
	// Монеты одной суммы, по порядку: каждый узел тасует их по-своему
	function SortedCoins(const _Data: TBytes): string;
	var
		coins: TArray<string>;
		n: Integer;
	begin
		coins:=nil;
		for n:=0 to Length(_Data) div 40-1 do coins:=coins+[BytesToHex(Copy(_Data, n*40, 40))];
		TArray.Sort<string>(coins);
		Result:=string.Join(' ', coins);
	end;
	//------------------------------------------------------------------------------------------------------------------
begin
	zNetStartup;
	ask:=TPairAsker.Create(_Theirs, _Ours);
	try
		count:=StrToInt(Field(ask.Json('/getheight', '{}', []), ['height']));
		ask.Json('/getinfo', '{}', ['outgoing_connections_count', 'incoming_connections_count', 'white_peerlist_size', 'grey_peerlist_size', 'alt_blocks_count']);
		ask.Rpc('getblockcount', '{}');
		ask.Rpc('getcurrencyid', '{}');
		ask.Rpc('getlastblockheader', '{}');
		// последние восемь C++-узел не заполняет, и там что было в памяти
		ask.Rpc('get_blockchain_settings', '{}', ['P2P_DEFAULT_PORT', 'RPC_DEFAULT_PORT']);
		hashes:=nil;
		for i:=0 to count-1 do hashes:=hashes+[Field(ask.Rpc('getblockhash', Format('[%d]', [i])), ['result'])];
		// ошибки: номер и слова — тоже часть ответа
		ask.Rpc('getblockhash', Format('[%d]', [count]));
		ask.Rpc('getblockhash', '[]');
		ask.Rpc('getblockhash', '[1,2]');
		ask.Rpc('no_such_method', '{}');
		ask.Json('/json_rpc', '{"id":1}', []);
		ask.Json('/json_rpc', 'nonsense', []);
		ask.Json('/json_rpc', '{"method":"getblockcount","params":{}}', []);
		ask.Json('/json_rpc', '{"method":"getblockcount","params":{},"id":"a word"}', []);
		ask.Json('/no_such_page', '{}', []);
		ask.Rpc('getblockheaderbyheight', Format('{"height":%d}', [count]));
		ask.Rpc('getblockheaderbyhash', '{"hash":"12"}');
		ask.Rpc('getblockheaderbyhash', Format('{"hash":"%s"}', [StringOfChar('5', 64)]));
		ask.Rpc('block_json', Format('{"hash":"%s"}', [StringOfChar('5', 64)]));
		ask.Rpc('transaction_json', '{"hash":"zz"}');
		ask.Rpc('transaction_json', Format('{"hash":"%s"}', [StringOfChar('5', 64)]));
		ask.Rpc('blocks_list_json', Format('{"height":%d}', [count]));
		ask.Rpc('submitblock', '["zz"]');
		ask.Rpc('submitblock', '[]');
		ask.Rpc('submitblock', '["0102"]');
		ask.Rpc('getblocktemplate', '{"reserve_size":256,"wallet_address":""}');
		ask.Rpc('getblocktemplate', '{"reserve_size":10,"wallet_address":"nobody"}');
		ask.Json('/start_mining', '{"miner_address":"nobody","threads_count":1}', []);

		// каждый блок и каждый платёж
		txs:=nil;
		for i:=0 to count-1 do
			begin
				if i mod 7=0 then ask.Rpc('getblockheaderbyheight', Format('{"height":%d}', [i]));
				if i mod 11=0 then ask.Rpc('getblockheaderbyhash', Format('{"hash":"%s"}', [hashes[i]]));
				if (i mod 40=0) or (i=count-1) then ask.Rpc('blocks_list_json', Format('{"height":%d}', [i]));
				json:=TzJson.Parse(ask.Rpc('block_json', Format('{"hash":"%s"}', [hashes[i]])));
				list:=json.Find('result').Find('block').Find('transactions');
				for k:=0 to list.Count-1 do txs:=txs+[list[k].GetText('hash')];
				json.Free;
			end;
		// подписи C++-узел кладёт все под одно пустое имя, и остаётся последняя; мы не кладём
		for i:=0 to High(txs) do
			if (i mod 3=0) or (i<20) then ask.Rpc('transaction_json', Format('{"hash":"%s"}', [txs[i]]), ['']);
		ask.Json('/gettransactions', Format('{"txs_hashes":["%s","%s","%s"]}', [txs[0], StringOfChar('7', 64), txs[High(txs)]]), []);
		ask.Json('/gettransactions', '{"txs_hashes":[]}', []);
		ask.Json('/gettransactions', '{"txs_hashes":["12"]}', []);
		ask.Json('/sendrawtransaction', '{"tx_as_hex":"zz"}', []);
		ask.Json('/sendrawtransaction', '{"tx_as_hex":"0102"}', []);
		ask.Json('/sendrawtransaction', '{}', []);
		ask.Rpc('transactions_pool_json', '{}');

		// посылки
		for i:=0 to High(txs) do
			begin
				w.Clear;
				w.Hash('txid', TzHash.FromHex(txs[i]));
				ask.Bin('/get_o_indexes.bin', w.ToBytes);
			end;
		w.Clear;
		w.Hash('txid', RndHash);
		ask.Bin('/get_o_indexes.bin', w.ToBytes);
		ask.Bin('/get_o_indexes.bin', TBytes.Create(1, 2, 3));
		last:=StrToUInt64(Field(ask.Rpc('getlastblockheader', '{}'), ['result', 'block_header', 'timestamp']));
		for i:=0 to 40 do
			begin
				known:=nil;
				if i mod 4<>3 then known:=[TzHash.FromHex(hashes[Rnd(count)]), TzHash.FromHex(hashes[Rnd(count)])];
				if i mod 5=0 then known:=[RndHash]+known;
				if i<>20 then known:=known+[GenesisHash];
				since:=0;
				case i mod 4 of
					1: since:=StrToUInt64(Field(ask.Rpc('getblockheaderbyheight', Format('{"height":%d}', [Rnd(count)])), ['result', 'block_header', 'timestamp']));
					2: since:=last+Rnd(20000)-10000;
				end;
				w.Clear;
				w.Hashes('block_ids', known);
				ask.Bin('/getblocks.bin', w.ToBytes);
				w.Num64('timestamp', since);
				ask.Bin('/queryblocks.bin', w.ToBytes);
				ask.Bin('/queryblockslite.bin', w.ToBytes);
			end;
		w.Clear;
		w.Hash('tailBlockId', TzHash.FromHex(hashes[count-1]));
		w.Hashes('knownTxsIds', [RndHash]);
		ask.Bin('/get_pool_changes.bin', w.ToBytes);
		ask.Bin('/get_pool_changes_lite.bin', w.ToBytes);
		w.Clear;
		w.Hash('tailBlockId', TzHash.FromHex(hashes[1]));
		ask.Bin('/get_pool_changes_lite.bin', w.ToBytes);

		// монеты для колец: просим больше, чем есть, и тогда у обоих выходят все годные
		amounts:=nil;
		for text in txs do
			begin
				json:=TzJson.Parse(ask.Rpc('transaction_json', Format('{"hash":"%s"}', [text]), ['']));
				list:=json.Find('result').Find('tx').Find('vout');
				for i:=0 to list.Count-1 do
					if TArray.IndexOf<UInt64>(amounts, UInt64(list[i].GetInt('amount')))<0 then amounts:=amounts+[UInt64(list[i].GetInt('amount'))];
				json.Free;
				if Length(amounts)>60 then Break;
			end;
		amounts:=amounts+[UInt64(777)];
		w.Clear;
		w.Nums64('amounts', amounts);
		w.Num64('outs_count', 1000);
		AskHttp(_Theirs, '/getrandom_outs.bin', w.ToBytes, reply);
		parcel:=TzParcel.Read(reply);
		AskHttp(_Ours, '/getrandom_outs.bin', w.ToBytes, reply);
		other:=TzParcel.Read(reply);
		a:=parcel.Sections('outs');
		b:=other.Sections('outs');
		sums:=nil;
		Check((Length(a)=Length(amounts)) and (Length(b)=Length(amounts)), 'coins of all sums');
		k:=0;
		for i:=0 to High(a) do
			begin
				Check((a[i].Num('amount')=b[i].Num('amount')) and (SortedCoins(a[i].Bytes('outs'))=SortedCoins(b[i].Bytes('outs'))), Format('coins of %d', [amounts[i]]));
				Inc(k, Length(a[i].Bytes('outs')) div 40);
			end;
		other.Free;
		parcel.Free;
		Check(k>100, 'there were coins to compare: '+IntToStr(k));
		w.Clear;
		w.Nums64('amounts', amounts);
		w.Num64('outs_count', 1001);
		ask.Bin('/getrandom_outs.bin', w.ToBytes);
		Writeln('  questions ', ask.Count, ', blocks ', count, ', payments ', Length(txs), ', coins ', k);
	finally
		ask.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// ДВЕРЬ: чего только не присылают на порт, где ждут кошельков
//----------------------------------------------------------------------------------------------------------------------
procedure TestHttp;
var
	http: TzHttp;
	setup: TzHttpSetup;
	port: Word;
	place: TzPeerAddress;
	asked: Integer;
	text: string;
	//------------------------------------------------------------------------------------------------------------------
	// Послать как есть и прочесть всё, что ответят за _Ms
	function Send(const _Parts: array of string; _Ms: Integer = 400): string;
	var
		socket: TSocket;
		error, size: Integer;
		stop: Boolean;
		part: string;
		data, chunk: TBytes;
	begin
		stop:=False;
		Result:='';
		socket:=zTcpConnect(place.ToEndpoint, 3000, @stop, error);
		if socket=INVALID_SOCKET then Exit('nobody');
		for part in _Parts do
			begin
				data:=TEncoding.ANSI.GetBytes(part);
				if not zTcpSendAll(socket, data[0], Length(data), GetTickCount64+3000, @stop, error) then Break;
				Sleep(30);
			end;
		SetLength(chunk, 65536);
		repeat
			size:=zTcpRecv(socket, chunk[0], Length(chunk), GetTickCount64+UInt64(_Ms), @stop, error);
			if size>0 then Result:=Result+TEncoding.ANSI.GetString(chunk, 0, size);
		until size<=0;
		if error<>WSAETIMEDOUT then Result:=Result+'<closed>';
		closesocket(socket);
	end;
	//------------------------------------------------------------------------------------------------------------------
	function Ask(const _Path, _Body: string; const _More: string = ''): string;
	begin
		Result:=Format('POST %s HTTP/1.1'#13#10'Host: x'#13#10'%sContent-Length: %d'#13#10#13#10'%s', [_Path, _More, Length(_Body), _Body]);
	end;
	//------------------------------------------------------------------------------------------------------------------
	function CountOf(const _What, _Text: string): Integer;
	begin
		Result:=Length(_Text.Split([_What]))-1;
	end;
	//------------------------------------------------------------------------------------------------------------------
begin
	asked:=0;
	port:=Word(50000+GetCurrentProcessId mod 3000);
	place:=TzPeerAddress.FromV4(127, 0, 0, 1, port);
	setup:=Default(TzHttpSetup);
	setup.Listen:=[place];
	http:=TzHttp.Create(setup,
		function(const _Path: string; const _Body: TBytes): TzRpcReply
		begin
			Inc(asked);
			if _Path='/break' then raise Exception.Create('broken');
			Result.Code:=200;
			Result.IsJson:=True;
			Result.Data:=TEncoding.ANSI.GetBytes(_Path+' '+TEncoding.ANSI.GetString(_Body)+' '+IntToStr(Length(_Body)));
		end);
	try
		text:=Send([Ask('/one', 'body')]);
		Check(text.StartsWith('HTTP/1.1 200 OK'#13#10) and text.EndsWith(#13#10#13#10'/one body 4') and text.Contains('Content-Length: 11'#13#10) and text.Contains('application/json'), 'an ordinary question: '+text);
		Check(CountOf('200 OK', Send([Ask('/one', 'a')+Ask('/two', '')+Ask('/three', 'ccc')]))=3, 'three questions at once');
		Check(Send(['POST /sl', 'ow HTTP/1.1'#13, #10'Content-Le', 'ngth: 6'#13#10#13#10'abc', 'def']).EndsWith('/slow abcdef 6'), 'a question in pieces');
		text:=Send(['POST /wait HTTP/1.1'#13#10'Expect: 100-continue'#13#10'Content-Length: 3'#13#10#13#10, 'abc']);
		Check(text.StartsWith('HTTP/1.1 100 Continue'#13#10#13#10'HTTP/1.1 200 OK') and text.EndsWith('/wait abc 3'), 'who asks before sending: '+text);
		Check(Send([Ask('/break', '')]).StartsWith('HTTP/1.1 500'), 'an error inside is an answer too');
		Check(Send(['GET /get HTTP/1.1'#13#10#13#10]).EndsWith('/get  0'), 'no body at all');
		asked:=0;
		Check(Send(['nonsense'#13#10#13#10])='<closed>', 'not HTTP');
		Check(Send(['POST /x HTTP/1.1'#13#10'Content-Length: 99999999999'#13#10#13#10])='<closed>', 'a length that is no number');
		Check(Send(['POST /x HTTP/1.1'#13#10'Content-Length: -5'#13#10#13#10])='<closed>', 'a negative length');
		Check(Send(['POST /x HTTP/1.1'#13#10'Content-Length: 40000000'#13#10#13#10])='<closed>', 'a body that is too big');
		Check(Send(['POST /x HTTP/1.1'#13#10'Transfer-Encoding: chunked'#13#10#13#10'0'#13#10#13#10])='<closed>', 'pieces are not supported');
		Check(Send([StringOfChar('a', 100000)])='<closed>', 'a head without an end');
		Check(Send(['POST /x HTTP/1.1'#13#10'Content-Length: 10'#13#10#13#10'abc'])='', 'half a body is waited for');
		Check(asked=0, 'none of them has been asked');
		Check(Send([Ask('/x', '', 'Origin: http://evil.example'#13#10)]).StartsWith('HTTP/1.1 403') and (asked=0), 'a page of a stranger');
		Check(AskNode(place, '', '', '/path', 'word', 3000, text) and (text='/path word 4'), 'we can ask too: '+text);
		Check(not AskNode(place, '', '', '/break', '', 3000, text) and (text='broken'), 'and hear of an error: '+text);
		Check(not AskNode(TzPeerAddress.FromV4(127, 0, 0, 1, 1), '', '', '/x', '', 3000, text) and (text<>''), 'and that there is nobody: '+text);
	finally
		http.Free;
	end;
	setup.User:='me';
	setup.Password:='word';
	setup.Origin:='http://my.example';
	http:=TzHttp.Create(setup,
		function(const _Path: string; const _Body: TBytes): TzRpcReply
		begin
			Result:=Default(TzRpcReply);
			Result.Code:=404;
		end);
	try
		Check(Send([Ask('/x', '')]).StartsWith('HTTP/1.1 401'), 'no password');
		Check(not AskNode(place, 'me', 'ward', '/x', '', 3000, text) and (text='Authorization required'), 'we do not get in with a wrong one: '+text);
		Check(not AskNode(place, 'me', 'word', '/x', '', 3000, text) and (text='HTTP/1.1 404 Not Found'), 'and do with the right one: '+text);
		Check(Send([Ask('/x', '', 'Authorization: Basic bWU6d29yZQ=='#13#10)]).StartsWith('HTTP/1.1 401'), 'a wrong one');
		text:=Send([Ask('/x', '', 'AUTHORIZATION: Basic bWU6d29yZA=='#13#10'Origin: http://my.example'#13#10)]);
		Check(text.StartsWith('HTTP/1.1 404') and text.Contains('Access-Control-Allow-Origin: http://my.example'), 'the right one from the right page');
	finally
		http.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
type
	TSilentHost = class(TzRpcHost)
		function StartMining(const _Address: TzAddress; _Threads: Integer): Boolean; override;
		procedure StopMining; override;
		procedure StopAll; override;
		function Command(const _Line: string; out _Text: string): Integer; override;
	end;
	TSilentPhone = class(TzPhone)
		procedure Call(const _Address: TzPeerAddress; _Aim: TzAim); override;
	end;
//----------------------------------------------------------------------------------------------------------------------
function TSilentHost.Command(const _Line: string; out _Text: string): Integer;
begin
	_Text:='<'+_Line+'>';
	Result:=7;
end;
//----------------------------------------------------------------------------------------------------------------------
function TSilentHost.StartMining(const _Address: TzAddress; _Threads: Integer): Boolean;
begin
	Result:=True;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TSilentHost.StopMining;
begin
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TSilentHost.StopAll;
begin
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TSilentPhone.Call(const _Address: TzPeerAddress; _Aim: TzAim);
begin
end;
//----------------------------------------------------------------------------------------------------------------------
// Испорченные вопросы: ответом может быть отказ, но не ошибка внутри узла
procedure TestRpcDamage;
const
	BINARY: array[0..6] of string = ('/getblocks.bin', '/queryblocks.bin', '/queryblockslite.bin', '/get_o_indexes.bin', '/getrandom_outs.bin', '/get_pool_changes.bin', '/get_pool_changes_lite.bin');
	METHODS: array[0..12] of string = ('getblockcount', 'getblockhash', 'getblocktemplate', 'submitblock', 'getcurrencyid', 'getlastblockheader', 'getblockheaderbyhash', 'getblockheaderbyheight',
		'get_blockchain_settings', 'blocks_list_json', 'block_json', 'transaction_json', 'transactions_pool_json');
	PATHS: array[0..6] of string = ('/getinfo', '/getheight', '/gettransactions', '/sendrawtransaction', '/start_mining', '/stop_mining', '/stop_daemon');
	VALUES: array[0..11] of string = ('null', '0', '-1', '1', '5', '1e3', '99999999999999999999', '""', '"zz"', '[]', '{}', '["",7,null]');
	NAMES: array[0..9] of string = ('hash', 'height', 'reserve_size', 'wallet_address', 'tx_as_hex', 'txs_hashes', 'miner_address', 'threads_count', 'id', 'jsonrpc');
var
	lab: TzLab;
	chain: TzChain;
	node: TzNode;
	rpc, open: TzRpc;
	host: TSilentHost;
	phone: TSilentPhone;
	setup: TzNodeSetup;
	tip: TzLabBlock;
	i, k, inside: Integer;
	w: TzParcelWriter;
	reply: TzRpcReply;
	text, params, answers: string;
	sums: TArray<UInt64>;
	before: TzHash;
begin
	lab:=TzLab.Create(91);
	chain:=OpenLab(FORK_HEIGHT_MAIN, 'rpc');
	tip:=lab.Blocks[0];
	for i:=1 to 40 do
		begin
			tip:=lab.Make(tip, 200, 1, nil, lfNone);
			chain.Take(tip.Block, tip.Txs);
		end;
	phone:=TSilentPhone.Create;
	host:=TSilentHost.Create;
	setup:=TzNodeSetup.Usual;
	setup.IsLoneForbidden:=False;
	node:=TzNode.Create(chain, setup, phone, function: UInt64 begin Result:=GetTickCount64; end);
	rpc:=TzRpc.Create(node, host, False);
	open:=TzRpc.Create(node, host, True);
	try
		before:=chain.Tail.Hash;
		reply:=rpc.Answer('/getblocks.bin', nil);
		Check((reply.Code=500) and (TEncoding.ANSI.GetString(reply.Data)='Core is busy'), 'wallets wait till the node has caught up');
		Check(TEncoding.ANSI.GetString(rpc.Answer('/json_rpc', TEncoding.ANSI.GetBytes('{"method":"getlastblockheader"}')).Data).Contains('-9'), 'and so do the others');
		Check(rpc.Answer('/getinfo', TEncoding.ANSI.GetBytes('{}')).Code=200, 'but what about the node itself is told always');
		UseTestNetwork;                        // там отвечают сразу
		ForkHeight:=FORK_HEIGHT_MAIN;
		for text in ['/start_mining', '/stop_mining', '/stop_daemon'] do
			Check(TEncoding.ANSI.GetString(open.Answer(text, TEncoding.ANSI.GetBytes('{}')).Data).Contains('forbidden'), 'a public node is not ruled by strangers: '+text);
		// Ответы этого же кода сличены с C++-узлом (tools\net-test.ps1). Здесь — чтобы заметить, если они изменятся
		Seed:=606;
		answers:='';
		for i:=0 to 40 do
			begin
				text:=lab.Blocks[i].Hash.ToHex;
				for params in ['getblockhash [%d]', 'getblockheaderbyheight {"height":%d}', 'blocks_list_json {"height":%d}'] do
					answers:=answers+HashOf(rpc.Answer('/json_rpc', TEncoding.ANSI.GetBytes('{"id":1,"method":"'+params.Split([' '])[0]+'","params":'+Format(params.Split([' '])[1], [i])+'}')).Data).ToHex;
				answers:=answers+HashOf(rpc.Answer('/json_rpc', TEncoding.ANSI.GetBytes('{"id":1,"method":"block_json","params":{"hash":"'+text+'"}}')).Data).ToHex;
				answers:=answers+HashOf(rpc.Answer('/json_rpc', TEncoding.ANSI.GetBytes('{"id":1,"method":"transaction_json","params":{"hash":"'+chain.Store.ReadBlock(UInt32(i)).Txs[High(chain.Store.ReadBlock(UInt32(i)).Txs)].Tx.Hash.ToHex
					+'"}}')).Data).ToHex;
				w.Clear;
				w.Hashes('block_ids', [lab.Blocks[i].Hash, GenesisHash]);
				w.Num64('timestamp', lab.Blocks[Integer(Rnd(41))].Block.Time+Rnd(9000));
				w.Hash('txid', lab.Blocks[i].Block.Miner.Hash);
				w.Hash('tailBlockId', lab.Blocks[i].Hash);
				w.Hashes('knownTxsIds', [lab.Blocks[i].Hash]);
				for text in BINARY do
					if text<>'/getrandom_outs.bin' then answers:=answers+HashOf(rpc.Answer(text, w.ToBytes).Data).ToHex;
			end;
		answers:=HashOf(TEncoding.ANSI.GetBytes(answers)).ToHex;
		Check(answers=RPC_ETALON, 'the answers to wallets have changed, '+answers);
		w.Clear;
		SetLength(sums, 201);
		for i:=0 to High(sums) do sums[i]:=10000;
		w.Nums64('amounts', sums);
		w.Num64('outs_count', 500);
		Check(TEncoding.ANSI.GetString(rpc.Answer('/getrandom_outs.bin', w.ToBytes).Data).Contains('Failed'), 'too many coins at once');
		inside:=0;
		for i:=1 to 1500 do
			begin
				w.Clear;
				w.Hashes('block_ids', [lab.Blocks[Integer(Rnd(41))].Hash, GenesisHash]);
				w.Num64('timestamp', Rnd(3000000000));
				w.Hash('txid', lab.Blocks[Integer(Rnd(41))].Block.Miner.Hash);
				w.Hash('tailBlockId', RndHash);
				w.Nums64('amounts', [Rnd64, 10000]);
				w.Num64('outs_count', Rnd(1200));
				w.Hashes('knownTxsIds', [RndHash]);
				rpc.Answer(BINARY[Rnd(7)], Damage(w.ToBytes));
				params:='';
				for k:=0 to High(NAMES) do
					if Rnd(3)=0 then params:=params+','+Format('"%s":%s', [NAMES[k], VALUES[Rnd(12)]]);
				if Rnd(5)=0 then params:=VALUES[Rnd(12)] else params:='{'+Copy(params, 2)+'}';
				text:=Format('{"id":%s,"method":"%s","params":%s}', [VALUES[Rnd(12)], METHODS[Rnd(13)], params]);
				if Rnd(4)=0 then text:=TEncoding.ANSI.GetString(Damage(TEncoding.ANSI.GetBytes(text)));
				reply:=rpc.Answer('/json_rpc', TEncoding.ANSI.GetBytes(text));
				if TEncoding.ANSI.GetString(reply.Data).Contains('-32603')
				then
					begin
						Inc(inside);
						if inside<=3 then Writeln('    ', text, ' -> ', TEncoding.ANSI.GetString(reply.Data));
					end;
				rpc.Answer(PATHS[Rnd(7)], TEncoding.ANSI.GetBytes(params));
			end;
		Check(inside=0, Format('questions that broke something inside: %d', [inside]));
		Check(chain.Tail.Hash=before, 'the chain is the same');
	finally
		open.Free;
		rpc.Free;
		node.Free;
		host.Free;
		phone.Free;
		NetworkId[0]:=$24;
		CloseLab(chain);
		lab.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// Папка узла с готовой цепочкой пробной сети: tools\net-test.ps1 отдаёт её C++-узлу. Шаг в блоках большой, и сложность остаётся такой, что добыть можно сразу
procedure MakeTestChain(const _Folder: string; _Count: Integer);
var
	lab: TzLab;
	chain: TzChain;
	block: TzLabBlock;
	i, payments: Integer;
begin
	UseTestNetwork;
	ForgetCheckpoints;
	if TDirectory.Exists(_Folder) then raise Exception.Create('The folder is there already: '+_Folder);
	chain:=TzChain.Create(TzStore.Create(_Folder, ''));
	lab:=TzLab.Create(77);
	block:=lab.Blocks[0];
	payments:=0;
	for i:=1 to _Count do
		begin
			block:=lab.Make(block, 600+lab.Rnd(600), Integer(lab.Rnd(3)), nil, lfNone);
			Inc(payments, Length(block.Txs));
			if chain.Take(block.Block, block.Txs)<>vdAdded then raise Exception.Create(chain.Reason);
		end;
	Writeln(Format('blocks %u, payments %d, last %s', [chain.Tail.Height, payments, chain.Tail.Hash.ToHex]));
	chain.Store.Free;
	chain.Free;
	lab.Free;
end;
//----------------------------------------------------------------------------------------------------------------------
// Каждая череда — отдельной программой: высота перехода в ней одна на всю программу, а у черед она разная. Идут они рядом с остальными проверками
//----------------------------------------------------------------------------------------------------------------------
type
	TChild = record
		Args, What, Text: string;
		Code: Cardinal;
		IsDropped: Boolean;
	end;
var
	Children: TArray<TChild>;
	ChildrenPool: TThreadPool;
	ChildrenTask: ITask;
//----------------------------------------------------------------------------------------------------------------------
// Записная книжка
procedure TestPeers;
var
	book, again: TzPeerBook;
	home, world, six: TzPeerAddress;
	name: string;
	i: Integer;
	//------------------------------------------------------------------------------------------------------------------
	function Peer(const _Address: string; _Seen: UInt64): TzPeer;
	begin
		Check(TzPeerAddress.TryParse(_Address, Result.Address) and (Result.Address.ToString=_Address), 'an address there and back '+_Address);
		Result.Id:=_Seen+1;
		Result.Seen:=_Seen;
	end;
	//------------------------------------------------------------------------------------------------------------------
	function Text(const _Peers: TArray<TzPeer>): string;
	var
		one: TzPeer;
	begin
		Result:='';
		for one in _Peers do Result:=Result+one.Address.ToString+' ';
	end;
	//------------------------------------------------------------------------------------------------------------------
begin
	world:=Peer('8.8.8.8:1', 0).Address;
	home:=Peer('192.168.1.7:1', 0).Address;
	six:=Peer('[2001:db8::5]:33711', 0).Address;
	Check(not world.IsHome and home.IsHome and not six.IsHome and not six.IsV4 and home.IsV4, 'home and the world');
	Check(Peer('10.0.0.1:1', 0).Address.IsHome and Peer('172.31.0.1:1', 0).Address.IsHome and not Peer('172.32.0.1:1', 0).Address.IsHome and Peer('100.127.0.1:1', 0).Address.IsHome
		and not Peer('100.128.0.1:1', 0).Address.IsHome and Peer('169.254.1.1:1', 0).Address.IsHome and Peer('[fd00::1]:1', 0).Address.IsHome and Peer('[fe80::1]:1', 0).Address.IsHome
		and not Peer('[fec0::1]:1', 0).Address.IsHome, 'the edges of home');
	Check(Peer('127.0.0.1:1', 0).Address.IsLoopback and Peer('[::1]:1', 0).Address.IsLoopback and not home.IsLoopback, 'this computer');
	book:=TzPeerBook.Create;
	again:=TzPeerBook.Create;
	try
		book.Meet(Peer('1.1.1.1:33711', 50));
		book.Meet(Peer('192.168.1.5:33711', 70));
		book.Meet(Peer('127.0.0.1:33711', 90));
		book.Meet(Peer('[2001:db8::1]:33711', 60));
		book.Meet(Peer('1.1.1.2:33711', 0));
		Check(Text(book.Tell(world, 250))='[2001:db8::1]:33711 1.1.1.1:33711 ', 'what the world is told: '+Text(book.Tell(world, 250)));
		Check(Text(book.Tell(home, 250))='192.168.1.5:33711 [2001:db8::1]:33711 1.1.1.1:33711 ', 'what is told at home: '+Text(book.Tell(home, 250)));
		Check(Length(book.Tell(home, 2))=2, 'not all at once');
		book.Hear([Peer('2.2.2.2:33711', 10), Peer('10.0.0.9:33711', 11), Peer('1.1.1.1:33711', 99), Peer('[::1]:33711', 9)], world);
		Check(Text(book.Heard)='2.2.2.2:33711 ', 'what is believed to the world: '+Text(book.Heard));
		book.Hear([Peer('2.2.2.2:33711', 5), Peer('10.0.0.9:33711', 11)], home);
		Check((Text(book.Heard)='10.0.0.9:33711 2.2.2.2:33711 ') and (book.Heard[1].Seen=10), 'what is believed to the home: '+Text(book.Heard));
		Check(Text(book.Tell(home, 250)).IndexOf('2.2.2.2')<0, 'hearsay is not passed on');
		name:=TPath.Combine(LabFolder, 'book.txt');
		TDirectory.CreateDirectory(LabFolder);
		book.Save(name);
		book.Save(name);
		again.Load(name);
		Check((Text(again.Known)=Text(book.Known)) and (Text(again.Heard)=Text(book.Heard)) and (again.Known[0].Id=71), 'the book is kept');
		TFile.WriteAllText(name, 'known 3.3.3.3:1 zz 5'#13#10'known 4.4.4.4:1 00ff 5'#13#10#13#10'nonsense'#13#10);
		book.Load(name);
		Check(Text(book.Known).Contains('4.4.4.4:1') and not Text(book.Known).Contains('3.3.3.3'), 'a damaged line does no harm');
		TFile.Delete(name);
		book.Meet(Peer('2.2.2.2:33711', 100));
		Check(Text(book.Heard)='10.0.0.9:33711 ', 'who has answered is hearsay no more');
		book.Forget(Peer('2.2.2.2:33711', 0).Address);
		Check(not Text(book.Known).Contains('2.2.2.2'), 'forgotten');
		for i:=1 to 300 do book.Meet(Peer(Format('5.5.%d.%d:33711', [i div 200, 1+i mod 200]), UInt64(1000+i)));
		Check((Length(book.Known)=128) and (book.Known[127].Seen=1173), 'the freshest 128 stay');
		for i:=1 to 100 do book.Hear([Peer(Format('6.6.6.%d:33711', [i]), UInt64(1000+i))], world);
		Check((Length(book.Heard)=64) and (book.Heard[63].Seen=1037), 'and 64 of the others');
	finally
		again.Free;
		book.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure StartChains;
const
	OTHERS: array[0..13, 0..1] of string = (
		('adopt', 'the blocks of sldd'),
		('disk', 'a disk that fails'),
		('town', 'a town of nodes'),
		('fork', 'an old program next to a new one'),
		('crash', 'a node killed at any moment'),
		('storm 1', 'the first storm in the town'),
		('storm 2', 'the second storm in the town'),
		('strangers', 'strangers in the town'),
		('manners', 'manners of the town'),
		('payments', 'payments in the town'),
		('pool 0', 'payments that wait, as at the C++ node'),
		('pool 1', 'payments that wait, the fork at 40'),
		('pool 2', 'payments that wait, the fork at 12'),
		('sockets', 'nodes with real sockets'));
var
	i: Integer;
begin
	SetLength(Children, Length(LoadScripts(DataFile(CHAINS_FILE), True))+Length(OTHERS));
	// самые долгие — первыми
	for i:=0 to High(OTHERS) do
		begin
			Children[i].Args:=OTHERS[i, 0];
			Children[i].What:=OTHERS[i, 1];
		end;
	for i:=Length(OTHERS) to High(Children) do
		begin
			Children[i].Args:='chain '+IntToStr(i-Length(OTHERS));
			Children[i].What:=Format('chain %d is not as at the C++ node', [i-Length(OTHERS)]);
		end;
	ChildrenPool:=TThreadPool.Create;
	ChildrenPool.SetMaxWorkerThreads(4);
	ChildrenTask:=TTask.Run(
		procedure
		begin
			TParallel.For(0, High(Children),
				procedure(_Index: Integer)
				var
					done: TzExecResult;
				begin
					done:=xrStopped;
					if not IsEnough
					then
						done:=zExec(ParamStr(0), Children[_Index].Args, '', 180000, Children[_Index].Text, Children[_Index].Code,
							function: Boolean
							begin
								Result:=IsEnough;
							end);
					// брошенный из-за чужой неудачи сам ни в чём не виноват
					if done=xrStopped then Children[_Index].IsDropped:=True
					else if done<>xrDone then Children[_Index].Code:=1;
					if IsHasty and not Children[_Index].IsDropped and (Children[_Index].Code<>0) then IsEnough:=True;
				end, ChildrenPool);
		end);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure FinishChains;
var
	child: TChild;
	isRight: Boolean;
begin
	ChildrenTask.Wait;
	ChildrenPool.Free;
	for child in Children do
		begin
			if child.IsDropped then Continue;
			// утечку Delphi печатает уже после конца программы, и код выхода о ней не знает
			isRight:=(child.Code=0) and not child.Text.Contains('Memory Leak');
			if not isRight then Write(child.Text);
			Check(isRight, child.What);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
// ОБРЫВ. Узел принимает блоки настоящей цепочки и иногда откатывается, а его снимают в случайный миг. После каждого раза он обязан открыться с целой цепочкой
//----------------------------------------------------------------------------------------------------------------------
function CrashFolder: string;
begin
	Result:=TPath.Combine(LabFolder, 'crash');
end;
//----------------------------------------------------------------------------------------------------------------------
procedure CrashChild;
var
	chain: TzChain;
	source: TzChainFile;
	stored: TzStoredBlock;
	i: Integer;
	first: UInt32;
	start: UInt64;
begin
	start:=GetTickCount64;
	source:=TzChainFile.Create(CHAIN_FOLDER);
	// без старой папки: блоки пишутся в свой файл
	chain:=TzChain.Create(TzStore.Create(CrashFolder, ''));
	// с запасом назад: откат ниже 180 блоков за раз не уходит, но откатов бывает несколько
	first:=0;
	if chain.Store.Count>5000 then first:=chain.Store.Count-5000;
	source.Load(first, 100000);
	for i:=1 to 1000000 do
		begin
			// снимут раньше; а если снимать уже некому — уйти самому
			if GetTickCount64-start>10000 then Halt(4);
			stored:=source.ReadLoaded(chain.Store.Count);
			if chain.Take(stored.Block, PaymentsOf(stored))<>vdAdded then Halt(3);
			if i mod 41=0 then chain.Store.Commit;
			if i mod 1000=0 then chain.RollBack(chain.Store.Count-1-UInt32(i div 1000 mod 7)*30);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
// Снятая программа ещё мгновение держит файлы
procedure WaitForFile(const _Name: string);
var
	i: Integer;
begin
	for i:=1 to 100 do
		try
			TFileStream.Create(_Name, fmOpenReadWrite or fmShareExclusive).Free;
			Exit;
		except
			on EFOpenError do Sleep(50);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TestCrash;
var
	name: string;
	source: TzChainFile;
	chain: TzChain;
	text, blocksName: string;
	code: Cardinal;
	i: Integer;
	height: UInt32;
	isWhole, isGrown: Boolean;
	f: TFileStream;
	garbage: TBytes;
	//------------------------------------------------------------------------------------------------------------------
	function Opens: Boolean;
	begin
		Result:=True;
		try
			TzStore.Create(CrashFolder, '').Free;
		except
			on EzBroken do Result:=False;
		end;
	end;
	//------------------------------------------------------------------------------------------------------------------
begin
	if not TDirectory.Exists(CHAIN_FOLDER) then Exit;
	if TDirectory.Exists(CrashFolder) then TDirectory.Delete(CrashFolder, True);
	source:=TzChainFile.Create(CHAIN_FOLDER);
	isWhole:=True;
	isGrown:=True;
	height:=0;
	for i:=1 to 12 do
		begin
			Check(zExec(ParamStr(0), 'crashchild', '', 700+Cardinal(Rnd(900)), text, code)=xrTimeout, 'the node was to be killed, not to end '+text);
			// на занятой машине её могли снять раньше, чем она завела папку
			if not TDirectory.Exists(CrashFolder) then Continue;
			for name in TDirectory.GetFiles(CrashFolder) do WaitForFile(name);
			chain:=TzChain.Create(TzStore.Create(CrashFolder, ''));
			if chain.Tail.Hash<>source.ReadBlock(chain.Tail.Height-1).Block.Hash then isWhole:=False;
			if chain.Tail.Height+300<height then isGrown:=False;
			height:=chain.Tail.Height;
			chain.Store.Free;
			chain.Free;
		end;
	Check(isWhole, 'the chain is whole after each kill');
	Check(isGrown and (height>5000), 'the chain goes on after each kill: '+UIntToStr(height));

	chain:=TzChain.Create(TzStore.Create(CrashFolder, ''));
	chain.RollBack(4000);
	CheckSameAsFresh(chain, 'crash');
	chain.Store.Free;
	chain.Free;

	// блоки дописаны, а база о них не узнала: лишнее отрезается
	blocksName:=TPath.Combine(CrashFolder, 'blocks.data');
	f:=TFileStream.Create(blocksName, fmOpenReadWrite);
	f.Seek(0, soEnd);
	garbage:=RndBytes(777);
	f.WriteBuffer(garbage[0], Length(garbage));
	f.Free;
	Check(Opens, 'a tail after the last block does no harm');
	// часть блоков пропала: молчать об этом нельзя
	f:=TFileStream.Create(blocksName, fmOpenReadWrite);
	f.Size:=f.Size-1;
	f.Free;
	Check(not Opens, 'a file that is too short is noticed');
	source.Free;
	TDirectory.Delete(CrashFolder, True);
end;
//----------------------------------------------------------------------------------------------------------------------
// БЕДА С ДИСКОМ посреди блока, посреди сохранения и посреди перехода на другую ветку. Узел обязан остановиться и больше ничего не писать, а открытый заново — продолжить, будто беды не было
procedure TestDisk;
var
	lab: TzLab;
	blocks, side: TArray<TzLabBlock>;
	stopped: array[0..2] of Integer;       // сколько раз какая беда случилась
	i: Integer;
	//------------------------------------------------------------------------------------------------------------------
	// _Kind: 0 — кончилось место в базе, 1 — файл блоков не пишется, 2 — базу заперла другая программа. _When — через сколько блоков, _Pages — сколько места ещё есть
	procedure Try_(_Kind, _When, _Pages: Integer);
	var
		chain: TzChain;
		store: TzStore;
		name, reason: string;
		other: TFileStream;
		base: TzSqlite;
		over: TOverlapped;
		i, k, before: Integer;
	begin
		name:=Format('disk%d-%d-%d', [_Kind, _When, _Pages]);
		chain:=OpenLab(40, name);
		store:=chain.Store;
		other:=nil;
		base:=nil;
		reason:='';
		try
			for k:=1 to _When do chain.Take(blocks[k].Block, blocks[k].Txs);
			store.Commit;
			case _Kind of
				0: store.Base.Exec('pragma max_page_count='+IntToStr(store.Base.Scalar('select page_count from pragma_page_count()')+_Pages));
				1:
					begin
						other:=TFileStream.Create(TPath.Combine(store.Folder, 'blocks.data'), fmOpenRead or fmShareDenyNone);
						over:=Default(TOverlapped);
						over.Offset:=other.Size+_Pages*300;
						Check(LockFileEx(other.Handle, LOCKFILE_EXCLUSIVE_LOCK or LOCKFILE_FAIL_IMMEDIATELY, 0, 1000000, 0, over), 'the file is locked');
					end;
				2:
					begin
						store.Base.Exec('pragma busy_timeout=20');
						base:=TzSqlite.Create(TPath.Combine(store.Folder, 'node.db'));
						base.Exec('begin immediate');
					end;
			end;
			try
				for k:=_When+1 to High(blocks) do
					begin
						chain.Take(blocks[k].Block, blocks[k].Txs);
						// ветка от этого же места, работы в ней больше: переход
						if k=_When+3 then for i:=0 to High(side) do chain.Take(side[i].Block, side[i].Txs);
						if k mod 3=0 then store.Commit;
					end;
			except
				on e: EzDisk do reason:=e.Message;
			end;
			if reason=''
			then
				begin
					CheckSameAsFresh(chain, name);     // места хватило
					Exit;
				end;
			Inc(stopped[_Kind]);
			Check(store.IsSpoiled, name+': the store is closed');
			before:=0;
			try
				chain.Take(blocks[1].Block, blocks[1].Txs);        // знакомый блок ничего не пишет, и на него можно ответить
				chain.Take(blocks[High(blocks)].Block, blocks[High(blocks)].Txs);
				store.Commit;
			except
				on EzDisk do before:=1;
			end;
			Check(before=1, name+': nothing is written after that');
		finally
			other.Free;
			base.Free;
			if reason<>''
			then
				begin
					chain.Free;
					store.Free;
				end
			else CloseLab(chain);
		end;

		// новый запуск: последнее сохранённое цело, и цепочка идёт дальше
		chain:=TzChain.Create(TzStore.Create(TPath.Combine(LabFolder, name), ''));
		before:=chain.Tail.Height;
		Check(before>_When, name+': what has been saved is there');
		for k:=1 to High(blocks) do chain.Take(blocks[k].Block, blocks[k].Txs);
		for i:=0 to High(side) do chain.Take(side[i].Block, side[i].Txs);
		for k:=1 to High(blocks) do chain.Take(blocks[k].Block, blocks[k].Txs);
		Check(chain.Has(blocks[High(blocks)].Hash) or chain.Has(side[High(side)].Hash), name+': and it goes on');
		CheckSameAsFresh(chain, name);
		CloseLab(chain);
	end;
	//------------------------------------------------------------------------------------------------------------------
var
	when, pages: Integer;
	block: TzLabBlock;
begin
	ForgetCheckpoints;
	ForkHeight:=40;
	FillChar(stopped, SizeOf(stopped), 0);
	lab:=TzLab.Create(77);
	try
		block:=lab.Blocks[0];
		blocks:=[block];
		for i:=1 to 46 do
			begin
				block:=lab.Make(block, 200, 2*Ord(i>25), nil, lfNone);
				blocks:=blocks+[block];
			end;
		// от тридцать второго блока, быстрее и потому труднее
		side:=nil;
		block:=blocks[32];
		for i:=1 to 8 do
			begin
				block:=lab.Make(block, 1, Ord(i=2), nil, lfNone);
				side:=side+[block];
			end;
		for when:=30 to 33 do
			for pages:=0 to 5 do Try_(0, when, pages*pages);
		for when:=30 to 33 do
			for pages:=0 to 3 do Try_(1, when, pages*4);
		Try_(2, 31, 0);
	finally
		lab.Free;
	end;
	Check((stopped[0]>=8) and (stopped[1]>=8) and (stopped[2]=1), Format('the disk has failed %d, %d and %d times', [stopped[0], stopped[1], stopped[2]]));
end;
//----------------------------------------------------------------------------------------------------------------------
// Блоки прямо из chain.data у sldd: со снятыми блоками посередине, с обрывом, с чужим хвостом и с порчей
procedure TestAdoption;
const
	TAIL = 10*1000*1000;                   // столько с конца у работающего sldd не берут
var
	lab: TzLab;
	blocks, side: TArray<TzLabBlock>;
	block: TzLabBlock;
	chain, other: TzChain;
	theirs, said: string;
	note: TProc<string>;
	whole, head: TBytes;
	w: TzWriter;
	i, steps, all: Integer;
	height: UInt32;
	isRight: Boolean;
	neighbours: TzNeighbours;
	sync: TzSync;
	f: TFileStream;
	//------------------------------------------------------------------------------------------------------------------
	procedure Save(const _Data: TBytes; _IsOldKind: Boolean);
	begin
		if TDirectory.Exists(theirs) then TDirectory.Delete(theirs, True);
		TDirectory.CreateDirectory(theirs);
		TFile.WriteAllBytes(TPath.Combine(theirs, 'chain.data'), _Data);
		if _IsOldKind then TFile.WriteAllText(TPath.Combine(theirs, 'idx.data'), '');
	end;
	//------------------------------------------------------------------------------------------------------------------
	function Open(const _Name: string; _IsNew: Boolean = True): TzChain;
	var
		folder: string;
	begin
		folder:=TPath.Combine(LabFolder, _Name);
		if _IsNew and TDirectory.Exists(folder) then TDirectory.Delete(folder, True);
		Result:=TzChain.Create(TzStore.Create(folder, theirs));
	end;
	//------------------------------------------------------------------------------------------------------------------
	// Сколько шагов сделано
	function Adopt(_Chain: TzChain; _Most: Integer = 1000000): Integer;
	var
		adoption: TzAdoption;
	begin
		Result:=0;
		said:='';
		adoption:=TzAdoption.Create(_Chain, note);
		try
			while (Result<_Most) and adoption.Step do Inc(Result);
		finally
			adoption.Free;
		end;
	end;
	//------------------------------------------------------------------------------------------------------------------
	function Record_(_Chain: TzChain; _Height: UInt32): TBytes;
	begin
		w.Clear;
		_Chain.Store.ReadBlock(_Height).Write(w);
		Result:=w.ToBytes;
	end;
	//------------------------------------------------------------------------------------------------------------------
	function OwnBytes(_Chain: TzChain): Int64;
	begin
		_Chain.Store.Commit;
		Result:=_Chain.Store.Base.Scalar('select value from about where name=''end''');
	end;
	//------------------------------------------------------------------------------------------------------------------
begin
	note:=
		procedure(_Text: string)
		begin
			said:=said+_Text+#10;
		end;
	theirs:=TPath.Combine(LabFolder, 'theirs');
	lab:=TzLab.Create(78);
	try
		blocks:=[lab.Blocks[0]];
		block:=blocks[0];
		ForkHeight:=40;
		ForgetCheckpoints;
		for i:=1 to 50 do
			begin
				block:=lab.Make(block, 200, 2*Ord(i>25), nil, lfNone);
				blocks:=blocks+[block];
			end;
		side:=nil;
		block:=blocks[30];
		for i:=1 to 2 do
			begin
				block:=lab.Make(block, 200, 1, nil, lfNone);
				side:=side+[block];
			end;

		// так этот файл вырос бы у sldd: тридцать блоков, два, которые потом сняли, и все остальные
		chain:=OpenLab(40, 'adopt-source');
		whole:=Record_(chain, 0);
		for i:=1 to 30 do
			begin
				chain.Take(blocks[i].Block, blocks[i].Txs);
				whole:=whole+Record_(chain, i);
			end;
		for i:=0 to High(side) do
			begin
				chain.Take(side[i].Block, side[i].Txs);
				whole:=whole+Record_(chain, 31+i);
			end;
		chain.RollBack(30);
		for i:=31 to High(blocks) do
			begin
				if i=High(blocks)-2 then head:=Copy(whole);
				chain.Take(blocks[i].Block, blocks[i].Txs);
				whole:=whole+Record_(chain, i);
			end;
		all:=Length(blocks)+Length(side);

		Save(whole, True);
		other:=Open('adopt');
		Check(other.Store.IsOldWaiting, 'there are blocks to take');
		steps:=Adopt(other);
		Check((steps=all) and (other.Tail.Hash=chain.Tail.Hash), Format('the chain of sldd is taken, %d records', [steps]));
		Check(not other.Store.IsOldWaiting and said.Contains('blocks have been taken'), 'it is done once');
		// свой только первый блок: его программа знает и так
		Check(OwnBytes(other)=Length(Record_(chain, 0)), 'and nothing is written for the second time');
		CheckSameAsFresh(other, 'adopt');
		CloseLab(other);

		// обрыв после каждого блока, в том числе посреди снятых
		isRight:=True;
		for i in [1, 15, 30, 31, 32, 33, 34, 35, all-1] do
			begin
				other:=Open('adopt-stop');
				Adopt(other, i);
				other.Store.Commit;
				height:=other.Tail.Height;
				other.Store.Free;
				other.Free;
				other:=Open('adopt-stop', False);
				isRight:=isRight and other.Store.IsOldWaiting and (other.Tail.Height=height);
				steps:=Adopt(other);
				isRight:=isRight and (other.Tail.Hash=chain.Tail.Hash) and (steps<=all-i+4);
				if i=32 then CheckSameAsFresh(other, 'adopt-stop');
				other.Store.Free;
				other.Free;
			end;
		Check(isRight, 'interrupted after any block, it goes on from there');

		// sldd ещё работает: последние десять мегабайт не наши, хотя в них лежат такие же блоки. Конец выпадает посередине блока
		Save(whole+RndBytes(TAIL-(Length(whole)-Length(head))+100), False);
		other:=Open('adopt-live');
		Adopt(other);
		Check(other.Tail.Hash=blocks[High(blocks)-3].Hash, 'the end of a living file is left alone');
		for i:=High(blocks)-2 to High(blocks) do other.Take(blocks[i].Block, blocks[i].Txs);
		Check((other.Tail.Hash=chain.Tail.Hash) and not other.Store.IsSpoiled and (OwnBytes(other)=Length(Record_(chain, 0))+Length(whole)-Length(head)), 'and comes from the others, these blocks are written here');
		CheckSameAsFresh(other, 'adopt-live');
		CloseLab(other);
		Save(whole, False);
		other:=Open('adopt-live');
		Check((Adopt(other)=0) and (other.Tail.Height=1) and not other.Store.IsOldWaiting, 'a small one is left alone all');
		CloseLab(other);

		// дальше в файле мусор; дальше в файле блок, которому здесь не место
		Save(head+RndBytes(5000), True);
		other:=Open('adopt-rubbish');
		Adopt(other);
		Check((other.Tail.Hash=blocks[High(blocks)-3].Hash) and not other.Store.IsOldWaiting, 'rubbish ends it, what has been taken stays');
		CloseLab(other);
		Save(head+Record_(chain, High(blocks)-1), True);
		other:=Open('adopt-rubbish');
		Adopt(other);
		Check((other.Tail.Hash=blocks[High(blocks)-3].Hash) and said.Contains('previous one is not known'), 'so does a block out of place');
		CloseLab(other);

		// файл испортился потом: такой блок узел не отдаёт за настоящий
		Save(whole, True);
		other:=Open('adopt-spoiled');
		Adopt(other);
		f:=TFileStream.Create(TPath.Combine(theirs, 'chain.data'), fmOpenReadWrite or fmShareDenyNone);
		f.Position:=other.Store.Base.Scalar('select offset+bytes/2 from blocks where height=20 and place=1');
		f.WriteData(Byte(whole[f.Position] xor 1));
		f.Free;
		isRight:=False;
		try
			other.Store.ReadBlock(20);
		except
			on EzBroken do isRight:=True;
		end;
		Check(isRight and (other.Store.ReadBlock(19).Block.Hash=blocks[19].Hash), 'a block that has changed there is noticed');
		CloseLab(other);

		// узел делает это сам, и пока не кончил, за чужими блоками не идёт
		Save(whole, True);
		other:=Open('adopt-node');
		neighbours:=TzNeighbours.Create;
		sync:=TzSync.Create(other, neighbours, nil, note);
		Check(sync.IsBusy and sync.IsAdopting, 'a node begins with them');
		steps:=0;
		while sync.Work do Inc(steps);
		Check((steps=all+1) and not sync.IsBusy and sync.HasNews and (other.Tail.Hash=chain.Tail.Hash), 'takes them by itself and has news for the others');
		sync.Free;
		sync:=TzSync.Create(other, neighbours, nil, note);
		Check(not sync.IsBusy, 'and does not do it again');
		sync.Free;
		neighbours.Free;
		CloseLab(other);
		CloseLab(chain);
	finally
		lab.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// Тон едет внутри строки и не должен ни потеряться, ни попасть человеку на глаза
procedure TestTone;
var
	line, topic, text, part, all: string;
	tone: TzTone;
	at: Integer;
begin
	line:=Told(tnWarning, 'peer', 'it is left'#9'so');
	ReadTold(line, tone, topic, text);
	Check((tone=tnWarning) and (topic='peer') and (text='it is left'#9'so'), 'a line has a tone and a topic');
	ReadTold('just a line', tone, topic, text);
	Check((tone=tnPlain) and (topic='') and (text='just a line'), 'a line without them');
	ReadTold('', tone, topic, text);
	Check((tone=tnPlain) and (topic='') and (text=''), 'an empty line');
	line:='a'+Toned(tnGood, 'b')+'c'+Toned(tnError, '');
	Check((Untoned(line)='abc') and (Untoned(#1'9x'#1)='x'#1), 'nothing is left of the tones: '+Untoned(line));
	all:='';
	at:=1;
	tone:=tnPlain;
	while NextToned(line, at, tone, part) do all:=all+part+IntToStr(Ord(tone))+' ';
	Check(all='a0 b2 c0 ', 'pieces of one tone: '+all);
	line:=ScreenTable('Head'#13#10'  name          value'#13#10'  Miner: whoever knows it'#13#10'    in  two'#13#10);
	Check(line=Toned(tnStep, 'Head')+#13#10+Toned(tnLabel, '  name          ')+Toned(tnValue, 'value')+#13#10'  Miner: whoever knows it'#13#10'    in  two'#13#10, 'a table: '+line);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TestLog;
var
	log: TzNodeLog;
	folder, today: string;
	i: Integer;
begin
	folder:=TPath.Combine(LabFolder, 'log');
	if TDirectory.Exists(folder) then TDirectory.Delete(folder, True);
	TDirectory.CreateDirectory(folder);
	today:=FormatDateTime('yyyy-mm-dd', Date)+'.txt';
	for i:=1 to 40 do TFile.WriteAllText(TPath.Combine(folder, FormatDateTime('yyyy-mm-dd', Date-i)+'.txt'), 'x');
	TFile.WriteAllText(TPath.Combine(folder, '2001-01-01.old'), 'x');
	TFile.WriteAllText(TPath.Combine(folder, '2001-99-01.txt'), 'x');
	log:=TzNodeLog.Create(folder, False, 30);
	try
		log.Write(Told(tnError, 'disk', 'first'));
		log.Write('вторая');
	finally
		log.Free;
	end;
	Check(Length(TDirectory.GetFiles(folder))=33, 'thirty days, today and what is not ours');
	Check((Length(TFile.ReadAllLines(TPath.Combine(folder, today)))=2) and TFile.ReadAllText(TPath.Combine(folder, today), TEncoding.UTF8).EndsWith('  вторая'#13#10) and TFile.ReadAllText(TPath.Combine(folder, today), TEncoding.UTF8).Contains('  ERROR  disk   first'#13#10), 'two lines, and trouble is easy to find');
	TDirectory.Delete(folder, True);
end;
//----------------------------------------------------------------------------------------------------------------------
// Файл настроек. Ошибка в нём — это узел, который слушает не там или держит цепочку не там, и хозяин узнаёт об этом последним
procedure TestSettings;
var
	name: string;
	settings: TzSettings;
	words: TArray<string>;
	addresses: TArray<TzPeerAddress>;
	plain: TEncoding;

	procedure Open(const _Text: string; _Encoding: TEncoding = nil);
	begin
		settings.Free;
		settings:=nil;
		if _Encoding=nil then _Encoding:=TEncoding.ANSI;
		TFile.WriteAllBytes(name, _Encoding.GetPreamble+_Encoding.GetBytes(_Text));
		settings:=TzSettings.Create(name);
	end;

	function Fault(const _Section, _Name: string): string;
	begin
		Result:='';
		try
			settings.Addresses(_Section, _Name);
		except
			on e: Exception do Result:=e.Message;
		end;
	end;

begin
	TDirectory.CreateDirectory(LabFolder);
	name:=TPath.Combine(LabFolder, 'settings\made.ini');
	if TFile.Exists(name) then TFile.Delete(name);
	settings:=nil;
	try
		// готовый файл ничего не меняет, пока его не тронули
		settings:=TzSettings.Create(name);
		Check(settings.IsNew and TFile.Exists(name) and (settings.Unknown=nil), 'a new file of settings');
		Check((settings.Text('node', 'folder')='') and (settings.Addresses('net', 'listen')=nil) and not settings.Flag('net', 'testnet'), 'nothing is set in it');
		// а раскомментированный целиком — читается и знаком программе весь
		Open(TzSettings.Template.Replace(#10';', #10).Replace(#10' ', #10';'));
		Check(not settings.IsNew and (settings.Unknown=nil), 'every name in it is known '+string.Join(', ', settings.Unknown));
		Check((settings.Text('node', 'folder')='D:\Soldo\node1') and (settings.Text('chain', 'folder')='D:\Soldo\sldd') and settings.Flag('net', 'testnet') and (settings.Text('service', 'name')='sldn2'),
			'and every one works');
		addresses:=settings.Addresses('net', 'listen');
		Check((Length(addresses)=1) and (addresses[0].ToString='127.0.0.1:33711'), 'a port alone is a port of this computer');
		words:=settings.Places('net', 'friends', addresses);
		Check((Length(words)=1) and (words[0]='node.example:33711') and (Length(addresses)=2) and (addresses[0].Port=33721) and (addresses[1].ToString='[::1]:33731'), 'two friends');

		Open('[net]'#13#10'listen=33721;127.0.0.1:33722 , [::1]:33723'#13#10'lisen=5'#13#10'#only=1.2.3.4:5'#13#10'[ports]'#13#10'p2p=1'#13#10'[node]'#13#10'folder = "D:\my chain"');
		Check(Length(settings.Addresses('net', 'listen'))=3, 'three places to listen at');
		Check(string.Join(', ', settings.Unknown)='[net] lisen, [ports] p2p', 'names nobody knows: '+string.Join(', ', settings.Unknown));
		Check(settings.Text('node', 'folder')='D:\my chain', 'a folder in quotes');
		Open('[net]'#13#10'listen=0'#13#10'friends=65536'#13#10'only=here:port'#13#10'[rpc]'#13#10'listen=-1');
		Check((Pos('[net] listen=, not 0', Fault('net', 'listen'))>0) and (Fault('net', 'friends')<>'') and (Fault('net', 'only')<>'') and (Fault('rpc', 'listen')<>''), 'these are not ports');
		Check(Fault('net', 'listen').Contains(name), 'it is told which file is wrong');

		Open('[node]'#13#10'folder=D:\Цепочка', TEncoding.UTF8);
		Check(settings.Text('node', 'folder')='D:\Цепочка', 'UTF-8 with a mark');
		plain:=TUTF8Encoding.Create(False);
		try
			Open('[node]'#13#10'folder=D:\Цепочка', plain);
		finally
			plain.Free;
		end;
		Check(settings.Text('node', 'folder')='D:\Цепочка', 'UTF-8 without it');
		// в кодировке Windows русские буквы есть не на каждом компьютере
		if TEncoding.ANSI.GetString(TEncoding.ANSI.GetBytes('Ц'))='Ц'
		then
			begin
				Open('[node]'#13#10'folder=D:\Цепочка');
				Check(settings.Text('node', 'folder')='D:\Цепочка', 'the encoding of Windows');
			end;
	finally
		settings.Free;
	end;

	words:=['--config-file', 'a.ini', 'run'];
	Check((TzSettings.TakeFileName(words)='a.ini') and (string.Join(' ', words)='run'), 'a file before the command');
	words:=['service', 'install', '--Config-File=D:\b.ini'];
	Check((TzSettings.TakeFileName(words)='D:\b.ini') and (string.Join(' ', words)='service install'), 'a file after it');
	words:=['block', '5'];
	Check((TzSettings.TakeFileName(words)='') and (Length(words)=2), 'no file');
	words:=['run', '--config-file'];
	try
		TzSettings.TakeFileName(words);
		Check(False, 'a file that is not named');
	except
		on Exception do Check(True, 'a file that is not named');
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// Новый файл настроек там, где уже есть sldd.conf: узел обязан встать на те же порты и к тем же соседям, что и C++-узел
procedure TestConf;
var
	folder, name, before: string;
	settings: TzSettings;
	addresses: TArray<TzPeerAddress>;
	words: TArray<string>;

	procedure Open(const _Conf: string; _Encoding: TEncoding = nil);
	begin
		FreeAndNil(settings);
		if _Encoding=nil then _Encoding:=TEncoding.UTF8;
		TFile.WriteAllBytes(TPath.Combine(folder, 'sldd.conf'), _Encoding.GetPreamble+_Encoding.GetBytes(_Conf));
		if TFile.Exists(name) then TFile.Delete(name);
		settings:=TzSettings.Create(name);
	end;

	function All(const _Section: string; const _Names: TArray<string>): string;
	var
		name_: string;
	begin
		Result:='';
		for name_ in _Names do Result:=Result+'|'+settings.Text(_Section, name_);
	end;

begin
	folder:=TPath.Combine(LabFolder, 'conf');
	name:=TPath.Combine(folder, 'sldn.ini');
	TDirectory.CreateDirectory(folder);
	settings:=nil;
	try
		Open('data-dir = D:\Цепочка\   # здесь'#13#10'#p2p-bind-port = 1'#13#10'p2p-bind-port = 33721'#13#10'p2p-bind-ip=::1'#13#10'add-peer = node.example:33711'#13#10
			+'add-priority-node = [::1]:33731'#10'ADD-PEER = 127.0.0.1:33741'#13#10'add-exclusive-node = 127.0.0.1:33751'#13#10'seed-node = a.example:1'#13#10'seed-node = b.example:2'#13#10
			+'p2p-external-port = 40000'#13#10'hide-my-port'#13#10'no-firewall-rule = true'#13#10'testnet = yes'#13#10'rpc-bind-ip = 127.0.0.2'#13#10'rpc-bind-port = 33722'#13#10'rpc-user = one'#13#10'rpc-password = a=b;c'#13#10
			+'rpc-allow-origin = https://explorer.example'#13#10'public = true'#13#10'start-mining = address'#13#10'mining-threads = 2'#13#10'service-name = slddsvc2'#13#10'log-level = 2'#13#10'log-level = 3'#13#10'no-upnp');
		Check(settings.IsNew and (settings.Conf=TPath.Combine(folder, 'sldd.conf')) and (settings.Unknown=nil), 'a new file is made from sldd.conf');
		Check(All('node', ['folder'])='|D:\Цепочка\sldn', 'a folder of its own inside that one: '+settings.Text('node', 'folder'));
		Check(All('net', ['listen', 'friends', 'only', 'seeds'])='|[::1]:33721|node.example:33711, 127.0.0.1:33741, [::1]:33731|127.0.0.1:33751|a.example:1, b.example:2', 'the same nodes '+All('net', ['listen', 'friends', 'only', 'seeds']));
		Check(All('net', ['outside', 'hide', 'testnet', 'nofirewall'])='|40000|1|1|1', 'the rest of the network');
		Check(All('rpc', ['listen', 'user', 'password', 'origin', 'public'])='|127.0.0.2:33722|one|a=b;c|https://explorer.example|1', 'the same door for wallets '+All('rpc', ['listen', 'origin', 'public']));
		Check(All('mine', ['address', 'threads'])+All('service', ['name'])+All('chain', ['folder'])='|address|2||', 'mining is the same, and the name of the service is not taken');
		Check(string.Join(' ', settings.Left)='service-name log-level no-upnp', 'it is told what has no place here: '+string.Join(' ', settings.Left));
		words:=settings.Places('net', 'friends', addresses);
		Check((Length(words)=1) and (Length(addresses)=2) and (Length(settings.Addresses('net', 'listen'))=1) and (Length(settings.Addresses('rpc', 'listen'))=1), 'and all of it can be read');

		// второй запуск: файл уже есть, и sldd.conf больше никто не спрашивает
		TFile.WriteAllText(TPath.Combine(folder, 'sldd.conf'), 'p2p-bind-port = 5');
		settings.Free;
		settings:=nil;
		settings:=TzSettings.Create(name);
		Check(not settings.IsNew and (settings.Conf='') and (settings.Left=nil) and (settings.Text('net', 'listen')='[::1]:33721'), 'it is read only once');

		// цепочка sldd там уже есть: блоки — оттуда
		TFile.WriteAllText(TPath.Combine(folder, 'chain.data'), '');
		// короткий путь: в полном бывает «#», а за ним в sldd.conf — примечание
		before:=GetCurrentDir;
		SetCurrentDir(LabFolder);
		Open('data-dir = conf');
		SetCurrentDir(before);
		Check((settings.Text('node', 'folder')=folder+'\sldn') and (settings.Text('chain', 'folder')=folder), 'the chain that is there already is used: '+settings.Text('chain', 'folder'));
		TFile.Delete(TPath.Combine(folder, 'chain.data'));

		// sldd, которому ничего не сказали, работает на обычных портах — и этот тоже
		Open('# data-dir = D:\Soldo'#13#10'#public = true'#13#10#13#10'mining-threads = 0');
		Check((All('node', ['folder'])+All('net', ['listen', 'friends', 'only', 'seeds', 'outside', 'hide', 'testnet'])+All('rpc', ['listen', 'user', 'password', 'origin', 'public'])+All('mine', ['address', 'threads'])
			='||33711|||||||33712||||||') and (settings.Left=nil), 'nothing is said: the usual ports and nothing else');
		Open('public = off'#13#10'hide-my-port = 0'#13#10'rpc-bind-ip = 0.0.0.0'#13#10'p2p-bind-ip = 127.0.0.1'#13#10'data-dir = T:\');
		Check((All('rpc', ['listen', 'origin', 'public'])='|0.0.0.0:33712||') and (All('net', ['listen', 'hide'])='|127.0.0.1:33711|') and (settings.Text('node', 'folder')='T:\sldn'), 'what is off stays off');
		Open('public='#13#10);
		Check(All('rpc', ['origin', 'public'])='|*|1', 'an open node answers the pages of any site, as sldd does');
		if TEncoding.ANSI.GetString(TEncoding.ANSI.GetBytes('Ц'))='Ц'
		then
			begin
				Open('data-dir = D:\Цепочка', TEncoding.ANSI);
				Check(settings.Text('node', 'folder')='D:\Цепочка\sldn', 'sldd.conf in the encoding of Windows');
			end;
		Open('');
		Check(settings.Text('net', 'listen')='33711', 'an empty sldd.conf');
	finally
		settings.Free;
	end;
	Check(IsPortIn('33711', 33711) and not IsPortIn('33711', 3371) and IsPortIn('80, 33700-33720,RPC', 33711) and IsPortIn('*', 5) and IsPortIn('', 5) and not IsPortIn('RPC,33712-33720', 33711), 'the ports of a rule of the firewall');
end;
//----------------------------------------------------------------------------------------------------------------------
// Правила, которым нужны часы, и контрольные точки из файла
procedure TestClockAndPoints;
var
	hashAt: TFunc<UInt32, TzHash>;
	lab: TzLab;
	chain: TzChain;
	block, other: TzLabBlock;
	blocks: TArray<TzLabBlock>;
	judge: TzJudge;
	book: TzMemoryBook;
	tail: TzTail;
	faults, name, reason: string;
	now_: UInt64;
	i: Integer;
	//------------------------------------------------------------------------------------------------------------------
	function IsFuture(_Ahead: UInt64; _Height: UInt32): Boolean;
	begin
		faults:='';
		tail.Height:=_Height;
		judge.Now:=block.Block.Time-_Ahead;
		judge.Judge(tail, block.Block, block.Txs);
		Result:=faults.Contains('the time is too far in the future');
	end;
	//------------------------------------------------------------------------------------------------------------------
	function Loads(const _Text: string): Integer;
	begin
		TFile.WriteAllText(name, _Text);
		try
			Result:=LoadCheckpoints(name);
		except
			on Exception do Result:=-1;
		end;
	end;
	//------------------------------------------------------------------------------------------------------------------
	//------------------------------------------------------------------------------------------------------------------
	function IsOpened(const _Name: string; _Fork: UInt32): Boolean;
	begin
		ForkHeight:=_Fork;
		try
			TzStore.Create(TPath.Combine(LabFolder, _Name), '').Free;
			Result:=True;
		except
			on e: Exception do Result:=not e.Message.Contains('of another network');
		end;
	end;
	//------------------------------------------------------------------------------------------------------------------
var
	a, b: string;
	base: TzSqlite;
	pool: TzPool;
	ours: TzLabBlock;
begin
	// сколько секунд вперёд можно
	lab:=TzLab.Create(5);
	block:=lab.Make(lab.Blocks[0], 100, 0, nil, lfNone);
	book:=TzMemoryBook.Create;
	judge:=TzJudge.Create(book,
		procedure(const _Text, _Detail: string)
		begin
			faults:=faults+_Text+'; ';
		end);
	tail.Clear;
	Check(not IsFuture(7200, 1000) and IsFuture(7201, 1000), 'two hours ahead before the height 377 777');
	Check(not IsFuture(7200, 377776) and IsFuture(421, 377777) and not IsFuture(420, 377777), 'seven minutes ahead from it on');
	judge.Free;
	book.Free;

	// файл с точками
	ForgetCheckpoints;
	Check((LastCheckpoint=-1) and (CheckpointBelow(100)=0) and not HasCheckpoint(0) and IsCheckpointRight(5, TzHash.Zero), 'no checkpoints at all');
	name:=TPath.Combine(LabFolder, 'checkpoints.txt');
	TDirectory.CreateDirectory(LabFolder);
	a:=StringOfChar('a', 64);
	b:=StringOfChar('b', 64);
	Check(Loads('100 '+a)=1, 'a checkpoint from a file');
	Check(Loads('')=0, 'an empty file');
	Check(Loads('# remark'#13#10#13#10'  200 '+b+' # and one more'#13#10'100 '+a+#10'50'#9+a)=2, 'remarks and spaces');
	Check((LastCheckpoint=200) and (CheckpointBelow(199)=100) and (CheckpointBelow(200)=200) and (CheckpointBelow(49)=0) and HasCheckpoint(50)
		and not HasCheckpoint(51), 'the points are in order');
	Check(IsCheckpointRight(200, TzHash.FromHex(b)) and not IsCheckpointRight(200, TzHash.FromHex(a)) and IsCheckpointRight(201, TzHash.Zero), 'the points are looked up');
	Check((Loads('100 '+b)=-1) and (Loads('300 '+a+#10'300 '+b)=-1) and (Loads('300')=-1) and (Loads('300 '+a+'a')=-1) and (Loads('300 '+Copy(a, 2))=-1)
		and (Loads('300 '+a+' 400 '+b)=-1) and (Loads('-300 '+a)=-1) and (Loads('0 '+a)=-1) and (Loads('5000000000 '+a)=-1) and (Loads('20x '+a)=-1), 'wrong files');
	Check(LastCheckpoint=200, 'a wrong file adds nothing');
	// свои точки для других: известные и новые, но не ближе тысячи блоков к концу
	for i:=0 to 1 do
		begin
			if i=0 then ForgetCheckpoints;
			hashAt:=
				function(_Height: UInt32): TzHash
				begin
					Result:=HashOf(TBytes.Create(Byte(_Height div 5000)));
				end;
			Check(SaveCheckpoints(name, 11000, hashAt)=1+i, 'one checkpoint in eleven thousand blocks');
			Check(SaveCheckpoints(name, 11001, hashAt)=2, 'and two in one block more');
			Check((LoadCheckpoints(name)=2*Ord(i=0)) and (LastCheckpoint=10000) and IsCheckpointRight(5000, hashAt(5000)) and not IsCheckpointRight(5000, hashAt(10000)), 'the file is read back');
		end;

	// точка появилась позже блоков, и блок на её высоте другой: узел возвращается к последнему верному
	chain:=OpenLab(FORK_HEIGHT_MAIN, 'points');
	block:=lab.Blocks[0];
	blocks:=[block];
	for i:=1 to 12 do
		begin
			block:=lab.Make(block, 200, 0, nil, lfNone);
			blocks:=blocks+[block];
			Check(chain.Take(block.Block, block.Txs)=vdAdded, 'a block of the lab '+chain.Reason);
		end;
	name:=TPath.Combine(LabFolder, 'follow.txt');
	Check(Loads('4 '+blocks[4].Hash.ToHex+#10'9 '+b)=2, 'points of the lab');
	chain.Store.Free;
	chain.Free;
	chain:=TzChain.Create(TzStore.Create(TPath.Combine(LabFolder, 'points'), ''));
	// второй узел с той же папкой не должен даже дотронуться до базы
	reason:='';
	try
		TzStore.Create(TPath.Combine(LabFolder, 'points'), '').Free;
	except
		on e: Exception do reason:=e.Message;
	end;
	Check(reason.StartsWith('Another node is running'), 'two nodes with one folder: '+reason);
	Check((chain.Tail.Height=5) and (chain.Tail.Hash=blocks[4].Hash), 'back to the last right checkpoint');
	for i:=5 to 8 do Check(chain.Take(blocks[i].Block, blocks[i].Txs)=vdAdded, 'and on again');
	Check((chain.Take(blocks[9].Block, blocks[9].Txs)=vdRefused) and chain.Reason.Contains('checkpoints'), 'but not over the checkpoint');
	// под точкой за блок ручается её хеш: работу не проверяют
	Check(chain.Judge.WorksChecked=0, 'nobody looks at the work below the last checkpoint');
	CloseLab(chain);

	// первый блок над точкой проверяется уже весь
	ForgetCheckpoints;
	Check(Loads('3 '+blocks[3].Hash.ToHex)=1, 'the only point of the lab');
	chain:=TzChain.Create(TzStore.Create(TPath.Combine(LabFolder, 'above'), ''));
	for i:=1 to 4 do
		begin
			Check(chain.Take(blocks[i].Block, blocks[i].Txs)=vdAdded, 'around the checkpoint '+chain.Reason);
			Check(chain.Judge.WorksChecked=Ord(i=4), 'the work is looked at right above the checkpoint');
		end;
	CloseLab(chain);

	// точка на высоте, до которой цепочка ещё не дошла, веткам не мешает: иначе узел, стоящий на чужой ветке за один блок до точки, не ушёл бы с неё
	ForgetCheckpoints;
	chain:=OpenLab(FORK_HEIGHT_MAIN, 'before');
	for i:=1 to 8 do Check(chain.Take(blocks[i].Block, blocks[i].Txs)=vdAdded, 'a block before the point '+chain.Reason);
	Check(Loads('9 '+b)=1, 'a point one block ahead');
	other:=lab.Make(blocks[7], 300, 0, nil, lfNone);
	Check(chain.Take(other.Block, other.Txs)=vdBranch, 'a branch under a point we have not reached '+chain.Reason);
	Check(Loads('8 '+blocks[8].Hash.ToHex)=1, 'the point of our last block');
	other:=lab.Make(blocks[7], 400, 0, nil, lfNone);
	Check(chain.Take(other.Block, other.Txs)<>vdBranch, 'no branch under a point we have passed');
	CloseLab(chain);

	// точка велит перейти на ветку, хотя работы в ней меньше: наши блоки пропали, а платежи возвращаются в очередь
	ForgetCheckpoints;
	lab.Free;
	lab:=TzLab.Create(92);
	chain:=OpenLab(20, 'pushed');
	pool:=TzPool.Create(chain);
	block:=lab.Blocks[0];
	for i:=1 to 40 do
		begin
			other:=block;
			block:=lab.Make(block, 200, Ord(i>25), nil, lfNone);
			Check(chain.Take(block.Block, block.Txs)=vdAdded, 'a block before the point '+chain.Reason);
			if block.Txs<>nil then Break;
		end;
	ours:=block;
	Check((ours.Txs<>nil) and (pool.Count=0), 'a block with a payment');
	// наши блоки быстрые и трудные, у ветки — медленные и лёгкие: она длиннее, а работы в ней меньше
	for i:=1 to 8 do
		begin
			block:=lab.Make(block, 1, 0, nil, lfNone);
			Check(chain.Take(block.Block, block.Txs)=vdAdded, 'our side '+chain.Reason);
		end;
	for i:=1 to 10 do
		begin
			other:=lab.Make(other, 9000, 0, nil, lfNone);
			Check(chain.Take(other.Block, other.Txs)=vdBranch, Format('a branch without the payment, %u against %u: ', [other.Tail.Work, block.Tail.Work])+chain.Reason);
		end;
	other:=lab.Make(other, 9000, 0, nil, lfNone);
	Check((other.Tail.Work<block.Tail.Work) and (Loads(IntToStr(other.Tail.Height-1)+' '+other.Hash.ToHex)=1), 'a point that is not on our side');
	Check((chain.Take(other.Block, other.Txs)=vdSwitched) and (chain.Tail.Hash=other.Hash), 'the point is stronger than work '+chain.Reason);
	Check((pool.Count=1) and (pool.All[0].Hash=ours.Txs[0].Hash), 'the payment of the block that is gone waits again');
	pool.Free;
	CloseLab(chain);

	lab.Free;

	// блок из будущего ждёт своего часа
	ForgetCheckpoints;
	lab:=TzLab.Create(6);
	chain:=OpenLab(FORK_HEIGHT_MAIN, 'clock');
	block:=lab.Make(lab.Blocks[0], 100, 0, nil, lfNone);
	now_:=block.Block.Time-7201;
	chain.Clock:=
		function: UInt64
		begin
			Result:=now_;
		end;
	Check(chain.Take(block.Block, nil)=vdRefused, 'a block from the future waits');
	Inc(now_);
	Check(chain.Take(block.Block, nil)=vdAdded, 'and is taken a second later');

	// Монета, созданная платежом того же блока. C++-узел до сборки 786 на таком блоке спотыкался
	now_:=block.Block.Time+1000000;
	i:=0;
	repeat
		other:=lab.Make(block, 100, 1, nil, lfOwnCoin);
		if other.Fault=lfOwnCoin then Break;
		block:=lab.Make(block, 100, 0, nil, lfNone);
		Check(chain.Take(block.Block, block.Txs)=vdAdded, 'a block before the coin of its own '+chain.Reason);
		Inc(i);
	until i=60;
	Check((other.Fault=lfOwnCoin) and (chain.Take(other.Block, other.Txs)=vdRefused) and chain.Reason.Contains('does not exist yet'), 'a coin of the same block is not to be spent');
	// и узел после этого живёт дальше
	block:=lab.Make(block, 100, 1, nil, lfNone);
	Check(chain.Take(block.Block, block.Txs)=vdAdded, 'the next block is taken '+chain.Reason);
	CloseLab(chain);
	lab.Free;

	// база помнит, от какой она сети
	chain:=OpenLab(FORK_HEIGHT_TEST, 'network');
	chain.Store.Free;
	chain.Free;
	Check(IsOpened('network', FORK_HEIGHT_TEST), 'a base of the test network in the test network');
	Check(not IsOpened('network', FORK_HEIGHT_MAIN), 'and not in the live one');
	base:=TzSqlite.Create(TPath.Combine(LabFolder, 'network\node.db'));
	base.Exec('delete from about where name=''fork''');
	base.Free;
	Check(not IsOpened('network', FORK_HEIGHT_TEST), 'a base without the mark is of the live network');
	Check(IsOpened('network', FORK_HEIGHT_MAIN), 'and opens there');
	ForkHeight:=FORK_HEIGHT_MAIN;
	TDirectory.Delete(TPath.Combine(LabFolder, 'network'), True);
end;
//----------------------------------------------------------------------------------------------------------------------
// ОБРАЗЦЫ
//----------------------------------------------------------------------------------------------------------------------
procedure MakeSample;
const
	FIRST: array[0..22] of UInt32 = (0, 1, 2, 3, 4, 5, 6, 7, 10, 500, 1000, 1001, 1002, 5000, 24000, 377777, 740621, 740622, 740623, 5000000, 9500000, 14350000, 14365612);
	// отсюда ищем ближайший небольшой блок с платежом
	NEAR_: array[0..11] of UInt32 = (1500, 26000, 100000, 385000, 800000, 1500000, 2368889, 3806175, 6000000, 9000000, 12000000, 14360000);
	MAX_SIZE = 4000;
var
	chain: TzChainFile;
	f: TFileStream;
	height: UInt32;
	//------------------------------------------------------------------------------------------------------------------
	procedure Save(_Height: UInt32);
	var
		data: Pointer;
		size: NativeInt;
		size32: UInt32;
	begin
		chain.Load(_Height, 1);
		chain.Raw(_Height, data, size);
		size32:=size;
		f.WriteBuffer(_Height, 4);
		f.WriteBuffer(size32, 4);
		f.WriteBuffer(data^, size);
	end;
	//------------------------------------------------------------------------------------------------------------------
var
	h: UInt32;
	data: Pointer;
	size: NativeInt;
begin
	chain:=TzChainFile.Create(CHAIN_FOLDER);
	f:=TFileStream.Create(DataFile(SAMPLE_FILE), fmCreate);
	try
		for height in FIRST do Save(height);
		for height in NEAR_ do
			begin
				h:=height;
				repeat
					chain.Load(h, 1);
					chain.Raw(h, data, size);
					if (size<MAX_SIZE) and (Length(chain.ReadBlock(h).Txs)>1) then Break;
					Inc(h);
				until h-height>20000;
				Save(h);
			end;
		Writeln('Samples: ', f.Size, ' bytes');
	finally
		f.Free;
		chain.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
procedure Run;
var
	hash: string;
	i: Integer;
begin
	if ParamStr(1)='sample'
	then
		begin
			MakeSample;
			Exit;
		end;
	if ParamStr(1)='chains'
	then
		begin
			MakeChains(ParamStr(2));
			Exit;
		end;
	if ParamStr(1)='chain'
	then
		begin
			i:=StrToInt(ParamStr(2));
			i:=RunScript(LoadScripts(DataFile(CHAINS_FILE), True)[i], 'chain'+IntToStr(i));
			Check(i=0, 'answers that differ from the C++ node: '+IntToStr(i));
			Exit;
		end;
	if ParamStr(1)='crash'
	then
		begin
			Seed:=GetTickCount64;                  // каждый раз другие мгновения
			TestCrash;
			Exit;
		end;
	if ParamStr(1)='town'
	then
		begin
			TestTownGrows;
			Exit;
		end;
	if ParamStr(1)='fork'
	then
		begin
			TestTownFork;
			Exit;
		end;
	if ParamStr(1)='sockets'
	then
		begin
			ReportMemoryLeaksOnShutdown:=True;
			TestSockets;
			TestHttp;
			TestRpcDamage;
			Exit;
		end;
	if ParamStr(1)='rpc'
	then
		begin
			CompareRpc(Word(StrToInt(ParamStr(2))), Word(StrToInt(ParamStr(3))));
			Exit;
		end;
	if ParamStr(1)='testchain'
	then
		begin
			MakeTestChain(ParamStr(2), StrToInt(ParamStr(3)));
			Exit;
		end;
	if ParamStr(1)='storm'
	then
		begin
			TestTownStorm(StrToUInt64(ParamStr(2)));
			Exit;
		end;
	if ParamStr(1)='payments'
	then
		begin
			TestLone;
			TestTownPayments;
			Exit;
		end;
	if ParamStr(1)='manners'
	then
		begin
			TestTownManners;
			Exit;
		end;
	if ParamStr(1)='strangers'
	then
		begin
			TestTownStrangers;
			Exit;
		end;
	if ParamStr(1)='crashchild'
	then
		begin
			CrashChild;
			Exit;
		end;
	if ParamStr(1)='digest'
	then
		begin
			SetPriorityClass(GetCurrentProcess, IDLE_PRIORITY_CLASS);
			Writeln(StoreDigest(ParamStr(2), True));
			Exit;
		end;
	if ParamStr(1)='adopt'
	then
		begin
			TestAdoption;
			Exit;
		end;
	if ParamStr(1)='disk'
	then
		begin
			TestDisk;
			Exit;
		end;
	if ParamStr(1)='owncoin'
	then
		begin
			SaveScripts([MakeScript(77, 20, 120, 'own', lfOwnCoin)], ParamStr(2), False);
			Exit;
		end;
	if ParamStr(1)='pools'
	then
		begin
			MakePools(ParamStr(2));
			Exit;
		end;
	if ParamStr(1)='comparepools'
	then
		begin
			CompareChains(ParamStr(2), ParamStr(3), DataFile(POOLS_FILE));
			Exit;
		end;
	if ParamStr(1)='pool'
	then
		begin
			i:=StrToInt(ParamStr(2));
			i:=RunScript(LoadScripts(DataFile(POOLS_FILE), True)[i], 'pool'+IntToStr(i));
			Check(i=0, 'answers that differ from the C++ node: '+IntToStr(i));
			Exit;
		end;
	if ParamStr(1)='comparechains'
	then
		begin
			CompareChains(ParamStr(2), ParamStr(3), DataFile(CHAINS_FILE));
			Exit;
		end;
	LoadSamples;
	LoadSigned;
	Work:=TzWork.Create;
	CryptoNight:=TzCryptoNight.Create;
	Argon2:=TzArgon2.Create;
	MakeCases;
	if ParamStr(1)='cases' then WriteCases(ParamStr(2))
	else if ParamStr(1)='compare' then Compare(ParamStr(2))
	else
		begin
			StartChains;
			Writeln('Hashes, numbers, money');
			TestHashes;
			TestNumbers;
			TestMoney;
			Writeln('Blocks of the real chain, ', Length(Samples));
			TestSamples;
			Writeln('Rules');
			TestRules;
			TestImages;
			TestShared;
			Writeln('The curve');
			TestField;
			TestCurve;
			Writeln('The slow hashes');
			TestWork;
			Writeln('The same answers as the C++ node gives, ', CaseCount, ' questions');
			hash:=AnswersHash.ToHex;
			Check(hash=ETALON, 'the answers have changed, '+hash);
			// с испорченным медленным хешем добыча в пробной цепочке не кончилась бы никогда
			if not IsEnough
			then
				begin
					Writeln('Damaged chain');
					TestDamage;
					Writeln('Clocks and checkpoints');
					TestClockAndPoints;
					TestSettings;
					TestConf;
					TestLog;
					TestTone;
					TestPeers;
				end;
			Writeln('Branches as at the C++ node, a town of nodes, real sockets, and a node killed at any moment');
			FinishChains;
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
begin
	try
		Run;
		Writeln;
		if Failed=0 then Writeln('All right, checks: ', Passed) else Writeln('FAILED ', Failed, ' of ', Passed+Failed);
	except
		on e: Exception do
			begin
				Writeln(e.ClassName, ': ', e.Message);
				Inc(Failed);
			end;
	end;
	ExitCode:=Failed;
end.
//----------------------------------------------------------------------------------------------------------------------
