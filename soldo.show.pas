//----------------------------------------------------------------------------------------------------------------------
// soldo.show — блок и платёж человеческим языком
//----------------------------------------------------------------------------------------------------------------------
// Здесь видно, что цепочка рассказывает всем, а что скрывает. Суммы, номера монет и кольца — на виду. Кто добыл блок, кто кому заплатил и какая
// монета в кольце настоящая, не узнать: адресов в цепочке нет, есть только одноразовые ключи, по которым хозяин узнаёт себя сам.
//----------------------------------------------------------------------------------------------------------------------
unit soldo.show;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils,
	soldo.hash,
	soldo.work,
	soldo.store,
	soldo.chainfile;
//----------------------------------------------------------------------------------------------------------------------
type
	// блок и то, без чего о нём не рассказать: работа и монеты предыдущего
	TzBlockView = record
		Stored: TzStoredBlock;
		WorkBefore: UInt64;
		GeneratedBefore: UInt64;
		class function Load(_Chain: TzBlockSource; _Height: UInt32): TzBlockView; static;
		function Difficulty: UInt64;
	end;
//----------------------------------------------------------------------------------------------------------------------
function ShowChain(_Chain: TzBlockSource): string;
// _Work — считать медленный хеш; nil — не показывать его
function ShowBlock(const _View: TzBlockView; _Work: TzWork): string;
// одна строка на блок, для списка; над списком — ShowListHead
function ShowListHead: string;
function ShowListLine(const _View: TzBlockView): string;
// _Index 0 — платёж майнера
function ShowTransaction(const _View: TzBlockView; _Index: Integer): string;
// из каких блоков монеты колец этого платежа
function ShowRings(const _View: TzBlockView; _Index: Integer; _Book: TzStoreBook): string;
function TimeToText(_Time: UInt64): string;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
uses
	System.DateUtils,
	System.Generics.Collections,
	soldo.params,
	soldo.tx,
	soldo.block,
	soldo.extra,
	soldo.money,
	soldo.checkpoints;
//----------------------------------------------------------------------------------------------------------------------
resourcestring
	S_CHAIN_IN = 'Chain in ';
	S_BLOCKS = 'blocks';
	S_ON_DISK = 'on the disk';
	S_LAST_BLOCK = 'last block';
	S_ITS_HASH = 'its hash';
	S_ALL_COINS = 'all coins';
	S_DIFFICULTY = 'difficulty';
	S_CHECKPOINTS = 'checkpoints';
	S_CHECKPOINTS_TEXT = '%d, the last one at %s';
	S_LIST_HEAD = '    height  time (UTC)           payments       size        reward, SLD  lottery  hash';
	S_FROM_1970 = ' s from 1970';
	S_BYTE = 'byte';
	S_BYTES = 'bytes';
	S_AT_ONCE = 'at once';
	S_FROM_BLOCK = 'from block ';
	S_FROM_TIME = 'from ';
	S_NOT_HIDDEN = ', not hidden';
	S_THE_COIN = 'the coin';
	S_ONE_OF = 'one of %d:%s';
	S_AND_MORE = '         ... and %d more';
	S_IN_MINED = '     in  new coins and the fees of the block';
	S_IN_COIN = '     in  %s SLD, %s';
	S_KEY_IMAGE = '           key image ';
	S_IN_SHARED = '     in  %s SLD, the shared coin #%u';
	S_OUT_COIN = '    out  %s SLD, the coin%s for the key %s';
	S_OUT_SHARED = '    out  %s SLD, the shared coin%s: any %d of %d keys';
	S_ITS_KEY = '   its key';
	S_ITS_KEY_TEXT = ', the owner finds the coins by it';
	S_EXTRA = '   extra';
	S_EXTRA_TEXT = ' of the miner or the wallet';
	S_MESSAGE = '   message';
	S_MESSAGE_TEXT = ', only the receiver can read it';
	S_VALID = '   valid';
	S_VALID_TEXT = 'in the pool until ';
	S_ORDER = '   order';
	S_ORDER_TEXT = ', the payment id';
	S_EXTRA_BROKEN = 'is broken somewhere, nobody minds';
	S_NO_TRANSACTION = 'There is no transaction %d in the block, the last one is %d';
	S_TRANSACTION = 'Transaction %d of the block %s';
	S_HASH = 'hash';
	S_SIZE = 'size';
	S_FEE = 'fee';
	S_SPENDABLE = 'spendable';
	S_WITH_FEES = ', with the fees of ';
	S_REWARD = 'reward';
	S_PREMINE = 'the premine, made before anybody could mine';
	S_NO_LOTTERY = 'nothing this time';
	S_LOTTERY_TEXT = '%d equal digits in the hash of the previous block, the reward is %s times bigger';
	S_LOTTERY = 'lottery';
	S_BLOCK = 'Block ';
	S_AS_CHECKPOINT = ', as in the checkpoint';
	S_NOT_CHECKPOINT = ', NOT THE ONE FROM THE CHECKPOINT';
	S_PREVIOUS = 'previous';
	S_ROOT_TEXT = ', the work was done for the root block of version ';
	S_VERSION = 'version';
	S_DIFFICULTY_TEXT = '%s, about %s hashes a second in the whole network';
	S_NONCE = 'nonce';
	S_NONCE_TEXT = ', the miner has found it';
	S_WORK = 'work';
	S_WORK_ENOUGH = 'the slow hash, a number read from its end: %.2f times better than the difficulty asks';
	S_WORK_WRONG = 'the slow hash, a number read from its end: NOT ENOUGH, %.2f of what the difficulty asks';
	S_COINS_TEXT = ' SLD exist after this block';
	S_MINER = '  Miner: whoever knows the secret of the key, there are no addresses in the chain';
	S_NO_PAYMENTS = '  No payments';
	S_PAYMENT = 'payment';
	S_PAYMENTS = 'payments';
	S_TX_TEXT = '     %s, %s in, %s out, fee %s SLD';
	S_COIN = 'coin';
	S_COINS = 'coins';
	S_RINGS_HEAD = '  The coins of the rings were made in the blocks';
//----------------------------------------------------------------------------------------------------------------------
type
	TLines = class(TStringBuilder)
		procedure Row(const _Name, _Text: string);
		procedure Line(const _Text: string = '');
	end;
//----------------------------------------------------------------------------------------------------------------------
procedure TLines.Row(const _Name, _Text: string);
begin
	Append('  ').Append(_Name.PadRight(14)).Append(_Text).AppendLine;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TLines.Line(const _Text: string);
begin
	Append(_Text).AppendLine;
end;
//----------------------------------------------------------------------------------------------------------------------
function TimeToText(_Time: UInt64): string;
begin
	// чужое время бывает любым, а календарь Delphi кончается на 9999 году
	if _Time>High(UInt32) then Exit(UIntToStr(_Time)+S_FROM_1970);
	Result:=FormatDateTime('yyyy-mm-dd hh:nn:ss', UnixToDateTime(Int64(_Time)))+' UTC';
end;
//----------------------------------------------------------------------------------------------------------------------
function Plural(_Count: UInt64; const _One, _Many: string): string;
begin
	if _Count=1 then Result:='1 '+_One else Result:=NumberToStr(_Count)+' '+_Many;
end;
//----------------------------------------------------------------------------------------------------------------------
function SizeToText(_Size: UInt64): string;
begin
	Result:=Plural(_Size, S_BYTE, S_BYTES);
end;
//----------------------------------------------------------------------------------------------------------------------
function UnlockToText(_Unlock: UInt64): string;
begin
	if _Unlock=0 then Result:=S_AT_ONCE
	else if _Unlock<LOCK_IS_TIME then Result:=S_FROM_BLOCK+NumberToStr(_Unlock)
	else Result:=S_FROM_TIME+TimeToText(_Unlock);
end;
//----------------------------------------------------------------------------------------------------------------------
// TzBlockView
//----------------------------------------------------------------------------------------------------------------------
class function TzBlockView.Load(_Chain: TzBlockSource; _Height: UInt32): TzBlockView;
var
	before: TzStoredBlock;
begin
	Result:=Default(TzBlockView);
	if _Height>0
	then
		begin
			before:=_Chain.ReadBlock(_Height-1);
			Result.WorkBefore:=before.Work;
			Result.GeneratedBefore:=before.Generated;
		end;
	Result.Stored:=_Chain.ReadBlock(_Height);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzBlockView.Difficulty: UInt64;
begin
	Result:=Stored.Work-WorkBefore;
end;
//----------------------------------------------------------------------------------------------------------------------
// ЦЕПОЧКА
//----------------------------------------------------------------------------------------------------------------------
function ShowChain(_Chain: TzBlockSource): string;
var
	lines: TLines;
	last: TzBlockView;
begin
	lines:=TLines.Create;
	try
		lines.Line(S_CHAIN_IN+_Chain.Folder);
		lines.Row(S_BLOCKS, NumberToStr(_Chain.Count));
		lines.Row(S_ON_DISK, NumberToStr(_Chain.Size div 1000000)+' MB');
		if _Chain.Count>0
		then
			begin
				last:=TzBlockView.Load(_Chain, _Chain.Count-1);
				lines.Row(S_LAST_BLOCK, NumberToStr(_Chain.Count-1)+', '+TimeToText(last.Stored.Block.Time));
				lines.Row(S_ITS_HASH, last.Stored.Block.Hash.ToHex);
				lines.Row(S_ALL_COINS, MoneyToStr(last.Stored.Generated)+' SLD');
				lines.Row(S_DIFFICULTY, NumberToStr(last.Difficulty));
				lines.Row(S_CHECKPOINTS, Format(S_CHECKPOINTS_TEXT, [Length(AllCheckpoints), NumberToStr(CheckpointBelow(High(UInt32)))]));
			end;
		Result:=lines.ToString;
	finally
		lines.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// СПИСОК
//----------------------------------------------------------------------------------------------------------------------
function ShowListHead: string;
begin
	Result:=S_LIST_HEAD;
end;
//----------------------------------------------------------------------------------------------------------------------
function ShowListLine(const _View: TzBlockView): string;
begin
	Result:=Format('%10u  %s  %8d  %9s  %17s  %7s  %s', [_View.Stored.Height,
		FormatDateTime('yyyy-mm-dd hh:nn:ss', UnixToDateTime(Int64(_View.Stored.Block.Time and High(UInt32)))),
		Length(_View.Stored.Block.TxHashes), NumberToStr(_View.Stored.Size), MoneyToStr(_View.Stored.Block.Miner.OutputSum),
		'x'+UIntToStr(LotteryFactor(LotteryLevel(_View.Stored.Block.Previous))), _View.Stored.Block.Hash.Short]);
end;
//----------------------------------------------------------------------------------------------------------------------
// ПЛАТЁЖ
//----------------------------------------------------------------------------------------------------------------------
// Много одинаковых строк ничего не говорят: у сборки мелочи бывает тысяча входов
const
	SHOWN_INPUTS = 12;
	SHOWN_OUTPUTS = 30;
//----------------------------------------------------------------------------------------------------------------------
function RingToText(const _Input: TzInput): string;
var
	number: UInt32;
begin
	Result:='';
	for number in _Input.Ring do Result:=Result+' #'+UIntToStr(number);
	if Length(_Input.Steps)=1 then Result:=S_THE_COIN+Result+S_NOT_HIDDEN
	else Result:=Format(S_ONE_OF, [Length(_Input.Steps), Result]);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure AddInputs(_Lines: TLines; const _Tx: TzTx; _Limit: Integer);
var
	i: Integer;
begin
	for i:=0 to High(_Tx.Inputs) do
		begin
			if i>=_Limit
			then
				begin
					_Lines.Line(Format(S_AND_MORE, [Length(_Tx.Inputs)-i]));
					Exit;
				end;
			case _Tx.Inputs[i].Kind of
				ikMined: _Lines.Line(S_IN_MINED);
				ikCoin:
					begin
						_Lines.Line(Format(S_IN_COIN, [MoneyToStr(_Tx.Inputs[i].Amount), RingToText(_Tx.Inputs[i])]));
						_Lines.Line(S_KEY_IMAGE+_Tx.Inputs[i].KeyImage.ToHex);
					end;
				ikShared: _Lines.Line(Format(S_IN_SHARED, [MoneyToStr(_Tx.Inputs[i].Amount), _Tx.Inputs[i].Index]));
			end;
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure AddOutputs(_Lines: TLines; const _Stored: TzStoredTx; _Limit: Integer);
var
	i: Integer;
	name: string;
begin
	for i:=0 to High(_Stored.Tx.Outputs) do
		begin
			if i>=_Limit
			then
				begin
					_Lines.Line(Format(S_AND_MORE, [Length(_Stored.Tx.Outputs)-i]));
					Exit;
				end;
			name:='';
			if i<=High(_Stored.Numbers) then name:=' #'+UIntToStr(_Stored.Numbers[i]);
			case _Stored.Tx.Outputs[i].Kind of
				okCoin: _Lines.Line(Format(S_OUT_COIN,
					[MoneyToStr(_Stored.Tx.Outputs[i].Amount), name, _Stored.Tx.Outputs[i].Key.ToHex]));
				okShared: _Lines.Line(Format(S_OUT_SHARED,
					[MoneyToStr(_Stored.Tx.Outputs[i].Amount), name, _Stored.Tx.Outputs[i].Needed, Length(_Stored.Tx.Outputs[i].Keys)]));
			end;
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure AddExtra(_Lines: TLines; const _Tx: TzTx);
var
	extra: TzExtra;
	field: TzExtraField;
	id: TzHash;
begin
	extra:=TzExtra.Parse(_Tx.Extra);
	for field in extra.Fields do
		case field.Kind of
			ekKey: _Lines.Row(S_ITS_KEY, field.Hash.ToHex+S_ITS_KEY_TEXT);
			ekNonce: if not extra.FindPaymentId(id) then _Lines.Row(S_EXTRA, SizeToText(Length(field.Data))+S_EXTRA_TEXT);
			ekMessage: _Lines.Row(S_MESSAGE, SizeToText(Length(field.Data))+S_MESSAGE_TEXT);
			ekLifetime: _Lines.Row(S_VALID, S_VALID_TEXT+TimeToText(field.Number));
		end;
	if extra.FindPaymentId(id) then _Lines.Row(S_ORDER, id.ToHex+S_ORDER_TEXT);
	if not extra.IsWhole then _Lines.Row(S_EXTRA, S_EXTRA_BROKEN);
end;
//----------------------------------------------------------------------------------------------------------------------
function ShowTransaction(const _View: TzBlockView; _Index: Integer): string;
var
	lines: TLines;
	tx: TzTx;
begin
	if (_Index<0) or (_Index>High(_View.Stored.Txs))
	then
		raise Exception.CreateFmt(S_NO_TRANSACTION, [_Index, High(_View.Stored.Txs)]);
	tx:=_View.Stored.Txs[_Index].Tx;
	lines:=TLines.Create;
	try
		lines.Line(Format(S_TRANSACTION, [_Index, NumberToStr(_View.Stored.Height)]));
		lines.Row(S_HASH, tx.Hash.ToHex);
		lines.Row(S_SIZE, SizeToText(tx.Size));
		if _Index>0 then lines.Row(S_FEE, MoneyToStr(tx.InputSum-tx.OutputSum)+' SLD');
		lines.Row(S_SPENDABLE, UnlockToText(tx.Unlock));
		AddExtra(lines, tx);
		AddInputs(lines, tx, MaxInt);
		AddOutputs(lines, _View.Stored.Txs[_Index], MaxInt);
		Result:=lines.ToString;
	finally
		lines.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// Одна из монет кольца своя, остальные — для отвода глаз. По возрасту видно, хорошо ли она спрятана: свежая среди древних бросается в глаза
function ShowRings(const _View: TzBlockView; _Index: Integer; _Book: TzStoreBook): string;
var
	lines: TLines;
	input: TzInput;
	number, height: UInt32;
	text: string;
begin
	lines:=TLines.Create;
	try
		for input in _View.Stored.Txs[_Index].Tx.Inputs do
			begin
				if input.Kind<>ikCoin then Continue;
				text:='';
				for number in input.Ring do
					if _Book.FindHeight(input.Amount, number, height) then text:=text+' '+UIntToStr(height) else text:=text+' ?';
				if lines.Length=0 then lines.Line(S_RINGS_HEAD);
				lines.Line(Format('    %s:%s', [MoneyToStr(input.Amount), text]));
			end;
		Result:=lines.ToString;
	finally
		lines.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// БЛОК
//----------------------------------------------------------------------------------------------------------------------
procedure AddReward(_Lines: TLines; const _View: TzBlockView; _Fees: UInt64);
var
	stored: TzStoredBlock;
	level: Integer;
	text: string;
begin
	stored:=_View.Stored;
	text:=MoneyToStr(stored.Block.Miner.OutputSum)+' SLD';
	if _Fees>0 then text:=text+S_WITH_FEES+MoneyToStr(_Fees);
	_Lines.Row(S_REWARD, text);
	if stored.Height<=PREMINE_HEIGHT
	then
		begin
			if stored.Height=PREMINE_HEIGHT then _Lines.Row('', S_PREMINE);
			Exit;
		end;
	level:=LotteryLevel(stored.Block.Previous);
	if LotteryFactor(level)=1 then text:=S_NO_LOTTERY
	else text:=Format(S_LOTTERY_TEXT,
		[level, NumberToStr(LotteryFactor(level))]);
	_Lines.Row(S_LOTTERY, text);
	_Lines.Row(S_SPENDABLE, UnlockToText(stored.Block.Miner.Unlock));
end;
//----------------------------------------------------------------------------------------------------------------------
// Во сколько раз хеш лучше, чем требовала сложность. Меньше единицы — работы не хватило
function Luck(const _Hash: TzHash; _Difficulty: UInt64): Double;
var
	i: Integer;
begin
	// хеш как доля от 2^256: старшие байты — последние
	Result:=0;
	for i:=0 to 31 do Result:=(Result+_Hash.Bytes[i])/256;
	if (Result>0) and (_Difficulty>0) then Result:=1/(Result*_Difficulty);
end;
//----------------------------------------------------------------------------------------------------------------------
function ShowBlock(const _View: TzBlockView; _Work: TzWork): string;
var
	lines: TLines;
	stored: TzStoredBlock;
	hash: TzHash;
	fees: UInt64;
	i: Integer;
	text: string;
begin
	stored:=_View.Stored;
	hash:=stored.Block.Hash;
	fees:=0;
	for i:=1 to High(stored.Txs) do Inc(fees, stored.Txs[i].Tx.InputSum-stored.Txs[i].Tx.OutputSum);

	lines:=TLines.Create;
	try
		lines.Line(S_BLOCK+NumberToStr(stored.Height)+', '+TimeToText(stored.Block.Time));
		text:=hash.ToHex;
		for i:=0 to High(AllCheckpoints) do
			if AllCheckpoints[i].Height=stored.Height
			then
				if AllCheckpoints[i].Hash=hash then text:=text+S_AS_CHECKPOINT else text:=text+S_NOT_CHECKPOINT;
		lines.Row(S_HASH, text);
		lines.Row(S_PREVIOUS, stored.Block.Previous.ToHex);
		text:=IntToStr(stored.Block.Major);
		if stored.Block.HasRoot then text:=text+S_ROOT_TEXT+IntToStr(stored.Block.Root.Major);
		lines.Row(S_VERSION, text);
		lines.Row(S_DIFFICULTY, Format(S_DIFFICULTY_TEXT,
			[NumberToStr(_View.Difficulty), NumberToStr(_View.Difficulty div BlockSeconds(stored.Height))]));
		lines.Row(S_NONCE, UIntToStr(stored.Block.Nonce)+S_NONCE_TEXT);
		if (_Work<>nil) and (stored.Height>0)
		then
			begin
				if _Work.IsDone(stored.Block, _View.Difficulty, hash) then text:=S_WORK_ENOUGH else text:=S_WORK_WRONG;
				lines.Row(S_WORK, hash.ToHex);
				lines.Row('', Format(text, [Luck(hash, _View.Difficulty)], TFormatSettings.Invariant));
			end;
		lines.Row(S_SIZE, SizeToText(stored.Size));
		lines.Row(S_ALL_COINS, MoneyToStr(stored.Generated)+S_COINS_TEXT);
		lines.Line;
		lines.Line(S_MINER);
		AddReward(lines, _View, fees);
		if stored.Txs<>nil then AddOutputs(lines, stored.Txs[0], SHOWN_OUTPUTS);

		lines.Line;
		if Length(stored.Txs)<2 then lines.Line(S_NO_PAYMENTS)
		else lines.Line('  '+Plural(Length(stored.Txs)-1, S_PAYMENT, S_PAYMENTS));
		for i:=1 to High(stored.Txs) do
			begin
				lines.Line;
				lines.Line(Format('  %d. %s', [i, stored.Txs[i].Tx.Hash.ToHex]));
				lines.Line(Format(S_TX_TEXT, [SizeToText(stored.Txs[i].Tx.Size),
					Plural(Length(stored.Txs[i].Tx.Inputs), S_COIN, S_COINS), Plural(Length(stored.Txs[i].Tx.Outputs), S_COIN, S_COINS),
					MoneyToStr(stored.Txs[i].Tx.InputSum-stored.Txs[i].Tx.OutputSum)]));
				AddInputs(lines, stored.Txs[i].Tx, SHOWN_INPUTS);
				AddOutputs(lines, stored.Txs[i], SHOWN_OUTPUTS);
			end;
		Result:=lines.ToString;
	finally
		lines.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
