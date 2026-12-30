//----------------------------------------------------------------------------------------------------------------------
// soldo.messages — что узлы говорят друг другу
//----------------------------------------------------------------------------------------------------------------------
// Посылок десять, и делятся они на два разговора.
//
// О СЕБЕ (номера с 1001)
//
//	знакомство		«я такой-то, у меня столько блоков, последний вот этот». Ответ — то же о себе и адреса других узлов. До него не говорят ни о чём
//	сверка			раз в пять минут: сколько блоков теперь. Ответ — тоже с адресами
//	ты здесь?		«да» и номер узла. Так проверяют, что до узла можно достучаться снаружи
//
// О ЦЕПОЧКЕ (номера с 2001). Ответа здесь формально не ждут: на вопрос отвечают отдельным сообщением
//
//	новый блок		и все его платежи
//	новые платежи
//	дай блоки		хеши тех, что нужны
//	вот блоки		и сколько блоков у отвечающего всего
//	что у тебя дальше	хеши нескольких наших блоков, от конца к началу всё реже: 1, 2, 4, 8…
//	вот что дальше	первый общий блок и хеши всех за ним, до десяти тысяч
//	что в пуле		хеши платежей, которые мы уже видели
//
// Поле, которого в посылке нет, — ноль или пусто: так новые узлы понимают старых. Read — из байтов посылки, негодная — EzBroken; Write — обратно.
//----------------------------------------------------------------------------------------------------------------------
unit soldo.messages;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils,
	soldo.hash,
	soldo.params,
	soldo.tx,
	soldo.block,
	soldo.parcel,
	soldo.peers;
//----------------------------------------------------------------------------------------------------------------------
const
	MSG_HELLO = 1001;
	MSG_COMPARE = 1002;
	MSG_PING = 1003;
	MSG_NEW_BLOCK = 2001;
	MSG_NEW_TXS = 2002;
	MSG_ASK_BLOCKS = 2003;
	MSG_BLOCKS = 2004;
	MSG_ASK_CHAIN = 2006;                  // 2005 когда-то был, и номер не занимают
	MSG_CHAIN = 2007;
	MSG_ASK_POOL = 2008;

	PING_ANSWER = 'OK';
//----------------------------------------------------------------------------------------------------------------------
type
	// Конец чьей-то цепочки
	TzTip = record
		Count: UInt32;                     // сколько блоков вместе с первым
		Top: TzHash;                       // хеш последнего
		procedure Read(_Parcel: TzParcel);
		procedure Write(var _W: TzParcelWriter);
	end;
//----------------------------------------------------------------------------------------------------------------------
	// Визитка
	TzCard = record
		Network: TzNetworkId;              // у каждой монеты свой: похожих узлов много, а порты у них часто те же
		Version: Byte;                     // с первой умеют говорить о пуле
		Id: UInt64;
		Time: UInt64;                      // который у него час
		Port: UInt32;                      // где он принимает гостей; ноль — просит не искать
		procedure Read(_Parcel: TzParcel);
		procedure Write(var _W: TzParcelWriter);
	end;
//----------------------------------------------------------------------------------------------------------------------
	TzHello = record
		Card: TzCard;
		Tip: TzTip;
		class function Read(const _Data: TBytes): TzHello; static;
		function Write: TBytes;
	end;
	TzHelloAnswer = record
		Card: TzCard;
		Tip: TzTip;
		Peers: TArray<TzPeer>;
		class function Read(const _Data: TBytes): TzHelloAnswer; static;
		function Write: TBytes;
	end;
	TzCompare = record
		Tip: TzTip;
		class function Read(const _Data: TBytes): TzCompare; static;
		function Write: TBytes;
	end;
	TzCompareAnswer = record
		Time: UInt64;
		Tip: TzTip;
		Peers: TArray<TzPeer>;
		class function Read(const _Data: TBytes): TzCompareAnswer; static;
		function Write: TBytes;
	end;
	TzPingAnswer = record
		Status: AnsiString;
		Id: UInt64;
		class function Read(const _Data: TBytes): TzPingAnswer; static;
		function Write: TBytes;
	end;
//----------------------------------------------------------------------------------------------------------------------
	// Блок с платежами, как он ездит по сети: ещё не прочитанные байты
	TzBlockBytes = record
		Block: TBytes;
		Txs: TArray<TBytes>;               // без платежа майнера: он внутри блока
		class function Create(const _Block: TzBlock; const _Txs: TArray<TzTx>): TzBlockBytes; static;
		class function BytesOf(const _Tx: TzTx): TBytes; static;
		procedure Read(_Parcel: TzParcel);
		procedure Write(var _W: TzParcelWriter);
		function Size: Int64;
	end;
	TzNewBlock = record
		Block: TzBlockBytes;
		Count: UInt32;                     // сколько блоков у приславшего
		Hop: UInt32;                       // через сколько узлов прошёл
		class function Read(const _Data: TBytes): TzNewBlock; static;
		function Write: TBytes;
	end;
	TzNewTxs = record
		Txs: TArray<TBytes>;
		class function Read(const _Data: TBytes): TzNewTxs; static;
		function Write: TBytes;
	end;
	TzAskBlocks = record
		Txs: TArray<TzHash>;
		Blocks: TArray<TzHash>;
		class function Read(const _Data: TBytes): TzAskBlocks; static;
		function Write: TBytes;
	end;
	TzBlocks = record
		Txs: TArray<TBytes>;
		Blocks: TArray<TzBlockBytes>;
		Missed: TArray<TzHash>;            // таких не нашлось
		Count: UInt32;
		class function Read(const _Data: TBytes): TzBlocks; static;
		function Write: TBytes;
	end;
	TzAskChain = record
		Hashes: TArray<TzHash>;
		class function Read(const _Data: TBytes): TzAskChain; static;
		function Write: TBytes;
	end;
	TzChainPart = record
		Start: UInt32;                     // высота первого из хешей; он есть у обоих
		Count: UInt32;                     // сколько блоков у отвечающего
		Hashes: TArray<TzHash>;
		class function Read(const _Data: TBytes): TzChainPart; static;
		function Write: TBytes;
	end;
	TzAskPool = record
		Txs: TArray<TzHash>;
		class function Read(const _Data: TBytes): TzAskPool; static;
		function Write: TBytes;
	end;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
uses
	soldo.bytes;
//----------------------------------------------------------------------------------------------------------------------
const
	MAX_PEERS = 1000;                      // честный узел рассказывает о двухстах пятидесяти
//----------------------------------------------------------------------------------------------------------------------
type
	// Как адрес лежит в посылке. IPv6 появился позже и едет отдельным полем: старые узлы его не спросят
	TWireV4 = packed record
		Ip: array[0..3] of Byte;
		Port: UInt32;
		Id: UInt64;
		Seen: UInt64;
	end;
	TWireV6 = packed record
		Ip: array[0..15] of Byte;
		Port: UInt32;
		Id: UInt64;
		Seen: UInt64;
	end;
//----------------------------------------------------------------------------------------------------------------------
procedure WritePeers(var _W: TzParcelWriter; const _Peers: TArray<TzPeer>);
var
	v4: TArray<TWireV4>;
	v6: TArray<TWireV6>;
	peer: TzPeer;
	a: TWireV4;
	b: TWireV6;
begin
	v4:=nil;
	v6:=nil;
	for peer in _Peers do
		if peer.Address.IsV4
		then
			begin
				Move(peer.Address.Ip[12], a.Ip, SizeOf(a.Ip));
				a.Port:=peer.Address.Port;
				a.Id:=peer.Id;
				a.Seen:=peer.Seen;
				v4:=v4+[a];
			end
		else
			begin
				Move(peer.Address.Ip, b.Ip, SizeOf(b.Ip));
				b.Port:=peer.Address.Port;
				b.Id:=peer.Id;
				b.Seen:=peer.Seen;
				v6:=v6+[b];
			end;
	_W.Raw('local_peerlist', Pointer(v4), Length(v4)*SizeOf(TWireV4));
	_W.Raw('local_peerlist_v6', Pointer(v6), Length(v6)*SizeOf(TWireV6));
end;
//----------------------------------------------------------------------------------------------------------------------
function ReadPeers(_Parcel: TzParcel): TArray<TzPeer>;
var
	v4, v6: TBytes;
	i, count: Integer;
	a: TWireV4;
	b: TWireV6;
	//------------------------------------------------------------------------------------------------------------------
	procedure Add(const _Address: TzPeerAddress; _Port: UInt32; _Id, _Seen: UInt64);
	begin
		if (_Port=0) or (_Port>High(Word)) then Exit;
		Result[count].Address:=_Address;
		Result[count].Address.Port:=Word(_Port);
		Result[count].Id:=_Id;
		Result[count].Seen:=_Seen;
		Inc(count);
	end;
	//------------------------------------------------------------------------------------------------------------------
var
	address: TzPeerAddress;
begin
	v4:=_Parcel.Bytes('local_peerlist');
	v6:=_Parcel.Bytes('local_peerlist_v6');
	if (Length(v4) mod SizeOf(a)<>0) or (Length(v6) mod SizeOf(b)<>0) then raise EzBroken.Create('A list of nodes has a wrong size');
	if Length(v4) div SizeOf(a)+Length(v6) div SizeOf(b)>MAX_PEERS then raise EzBroken.Create('Too many nodes in one message');
	SetLength(Result, Length(v4) div SizeOf(a)+Length(v6) div SizeOf(b));
	count:=0;
	for i:=0 to Length(v4) div SizeOf(a)-1 do
		begin
			Move(v4[i*SizeOf(a)], a, SizeOf(a));
			Add(TzPeerAddress.FromV4(a.Ip[0], a.Ip[1], a.Ip[2], a.Ip[3], 0), a.Port, a.Id, a.Seen);
		end;
	for i:=0 to Length(v6) div SizeOf(b)-1 do
		begin
			Move(v6[i*SizeOf(b)], b, SizeOf(b));
			Move(b.Ip, address.Ip, SizeOf(b.Ip));
			Add(address, b.Port, b.Id, b.Seen);
		end;
	SetLength(Result, count);
end;
//----------------------------------------------------------------------------------------------------------------------
// О СЕБЕ
//----------------------------------------------------------------------------------------------------------------------
procedure TzTip.Read(_Parcel: TzParcel);
var
	section: TzParcel;
begin
	Self:=Default(TzTip);
	section:=_Parcel.Section('payload_data');
	if section=nil then Exit;
	Count:=UInt32(section.Num('current_height'));
	Top:=section.Hash('top_id');
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzTip.Write(var _W: TzParcelWriter);
var
	section: TzParcelWriter;
begin
	section.Clear;
	section.Num32('current_height', Count);
	section.Hash('top_id', Top);
	_W.Section('payload_data', section);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzCard.Read(_Parcel: TzParcel);
var
	section: TzParcel;
begin
	Self:=Default(TzCard);
	section:=_Parcel.Section('node_data');
	if section=nil then Exit;
	section.Raw('network_id', @Network, SizeOf(Network));
	Version:=Byte(section.Num('version'));
	Id:=section.Num('peer_id');
	Time:=section.Num('local_time');
	Port:=UInt32(section.Num('my_port'));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzCard.Write(var _W: TzParcelWriter);
var
	section: TzParcelWriter;
begin
	section.Clear;
	section.Raw('network_id', @Network, SizeOf(Network));
	section.Num8('version', Version);
	section.Num64('peer_id', Id);
	section.Num64('local_time', Time);
	section.Num32('my_port', Port);
	_W.Section('node_data', section);
end;
//----------------------------------------------------------------------------------------------------------------------
class function TzHello.Read(const _Data: TBytes): TzHello;
var
	p: TzParcel;
begin
	p:=TzParcel.Read(_Data);
	try
		Result.Card.Read(p);
		Result.Tip.Read(p);
	finally
		p.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzHello.Write: TBytes;
var
	w: TzParcelWriter;
begin
	w.Clear;
	Card.Write(w);
	Tip.Write(w);
	Result:=w.ToBytes;
end;
//----------------------------------------------------------------------------------------------------------------------
class function TzHelloAnswer.Read(const _Data: TBytes): TzHelloAnswer;
var
	p: TzParcel;
begin
	p:=TzParcel.Read(_Data);
	try
		Result.Card.Read(p);
		Result.Tip.Read(p);
		Result.Peers:=ReadPeers(p);
	finally
		p.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzHelloAnswer.Write: TBytes;
var
	w: TzParcelWriter;
begin
	w.Clear;
	Card.Write(w);
	Tip.Write(w);
	WritePeers(w, Peers);
	Result:=w.ToBytes;
end;
//----------------------------------------------------------------------------------------------------------------------
class function TzCompare.Read(const _Data: TBytes): TzCompare;
var
	p: TzParcel;
begin
	p:=TzParcel.Read(_Data);
	try
		Result.Tip.Read(p);
	finally
		p.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzCompare.Write: TBytes;
var
	w: TzParcelWriter;
begin
	w.Clear;
	Tip.Write(w);
	Result:=w.ToBytes;
end;
//----------------------------------------------------------------------------------------------------------------------
class function TzCompareAnswer.Read(const _Data: TBytes): TzCompareAnswer;
var
	p: TzParcel;
begin
	p:=TzParcel.Read(_Data);
	try
		Result.Time:=p.Num('local_time');
		Result.Tip.Read(p);
		Result.Peers:=ReadPeers(p);
	finally
		p.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzCompareAnswer.Write: TBytes;
var
	w: TzParcelWriter;
begin
	w.Clear;
	w.Num64('local_time', Time);
	Tip.Write(w);
	WritePeers(w, Peers);
	Result:=w.ToBytes;
end;
//----------------------------------------------------------------------------------------------------------------------
class function TzPingAnswer.Read(const _Data: TBytes): TzPingAnswer;
var
	p: TzParcel;
	data: TBytes;
begin
	p:=TzParcel.Read(_Data);
	try
		data:=p.Bytes('status');
		SetString(Result.Status, PAnsiChar(data), Length(data));
		Result.Id:=p.Num('peer_id');
	finally
		p.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzPingAnswer.Write: TBytes;
var
	w: TzParcelWriter;
begin
	w.Clear;
	w.Bytes('status', BytesOf(Status));
	w.Num64('peer_id', Id);
	Result:=w.ToBytes;
end;
//----------------------------------------------------------------------------------------------------------------------
// О ЦЕПОЧКЕ
//----------------------------------------------------------------------------------------------------------------------
class function TzBlockBytes.BytesOf(const _Tx: TzTx): TBytes;
var
	w: TzWriter;
begin
	w.Clear;
	_Tx.Write(w);
	Result:=w.ToBytes;
end;
//----------------------------------------------------------------------------------------------------------------------
class function TzBlockBytes.Create(const _Block: TzBlock; const _Txs: TArray<TzTx>): TzBlockBytes;
var
	w: TzWriter;
	i: Integer;
begin
	w.Clear;
	_Block.Write(w);
	Result.Block:=w.ToBytes;
	SetLength(Result.Txs, Length(_Txs));
	for i:=0 to High(_Txs) do Result.Txs[i]:=BytesOf(_Txs[i]);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzBlockBytes.Read(_Parcel: TzParcel);
begin
	Self:=Default(TzBlockBytes);
	if _Parcel=nil then Exit;
	Block:=_Parcel.Bytes('block');
	Txs:=_Parcel.List('txs');
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzBlockBytes.Write(var _W: TzParcelWriter);
begin
	_W.Clear;
	_W.Bytes('block', Block);
	_W.List('txs', Txs);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzBlockBytes.Size: Int64;
var
	tx: TBytes;
begin
	Result:=Length(Block);
	for tx in Txs do Inc(Result, Length(tx));
end;
//----------------------------------------------------------------------------------------------------------------------
class function TzNewBlock.Read(const _Data: TBytes): TzNewBlock;
var
	p: TzParcel;
begin
	p:=TzParcel.Read(_Data);
	try
		Result.Block.Read(p.Section('b'));
		Result.Count:=UInt32(p.Num('current_blockchain_height'));
		Result.Hop:=UInt32(p.Num('hop'));
	finally
		p.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzNewBlock.Write: TBytes;
var
	w, section: TzParcelWriter;
begin
	w.Clear;
	Block.Write(section);
	w.Section('b', section);
	w.Num32('current_blockchain_height', Count);
	w.Num32('hop', Hop);
	Result:=w.ToBytes;
end;
//----------------------------------------------------------------------------------------------------------------------
class function TzNewTxs.Read(const _Data: TBytes): TzNewTxs;
var
	p: TzParcel;
begin
	p:=TzParcel.Read(_Data);
	try
		Result.Txs:=p.List('txs');
	finally
		p.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzNewTxs.Write: TBytes;
var
	w: TzParcelWriter;
begin
	w.Clear;
	w.List('txs', Txs);
	Result:=w.ToBytes;
end;
//----------------------------------------------------------------------------------------------------------------------
class function TzAskBlocks.Read(const _Data: TBytes): TzAskBlocks;
var
	p: TzParcel;
begin
	p:=TzParcel.Read(_Data);
	try
		Result.Txs:=p.Hashes('txs');
		Result.Blocks:=p.Hashes('blocks');
	finally
		p.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzAskBlocks.Write: TBytes;
var
	w: TzParcelWriter;
begin
	w.Clear;
	w.Hashes('txs', Txs);
	w.Hashes('blocks', Blocks);
	Result:=w.ToBytes;
end;
//----------------------------------------------------------------------------------------------------------------------
class function TzBlocks.Read(const _Data: TBytes): TzBlocks;
var
	p: TzParcel;
	items: TArray<TzParcel>;
	i: Integer;
begin
	p:=TzParcel.Read(_Data);
	try
		Result.Txs:=p.List('txs');
		items:=p.Sections('blocks');
		SetLength(Result.Blocks, Length(items));
		for i:=0 to High(items) do Result.Blocks[i].Read(items[i]);
		Result.Missed:=p.Hashes('missed_ids');
		Result.Count:=UInt32(p.Num('current_blockchain_height'));
	finally
		p.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzBlocks.Write: TBytes;
var
	w: TzParcelWriter;
	items: TArray<TzParcelWriter>;
	i: Integer;
begin
	w.Clear;
	w.List('txs', Txs);
	SetLength(items, Length(Blocks));
	for i:=0 to High(items) do Blocks[i].Write(items[i]);
	w.Sections('blocks', items);
	w.Hashes('missed_ids', Missed);
	w.Num32('current_blockchain_height', Count);
	Result:=w.ToBytes;
end;
//----------------------------------------------------------------------------------------------------------------------
class function TzAskChain.Read(const _Data: TBytes): TzAskChain;
var
	p: TzParcel;
begin
	p:=TzParcel.Read(_Data);
	try
		Result.Hashes:=p.Hashes('block_ids');
	finally
		p.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzAskChain.Write: TBytes;
var
	w: TzParcelWriter;
begin
	w.Clear;
	w.Hashes('block_ids', Hashes);
	Result:=w.ToBytes;
end;
//----------------------------------------------------------------------------------------------------------------------
class function TzChainPart.Read(const _Data: TBytes): TzChainPart;
var
	p: TzParcel;
begin
	p:=TzParcel.Read(_Data);
	try
		Result.Start:=UInt32(p.Num('start_height'));
		Result.Count:=UInt32(p.Num('total_height'));
		Result.Hashes:=p.Hashes('m_block_ids');
	finally
		p.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzChainPart.Write: TBytes;
var
	w: TzParcelWriter;
begin
	w.Clear;
	w.Num32('start_height', Start);
	w.Num32('total_height', Count);
	w.Hashes('m_block_ids', Hashes);
	Result:=w.ToBytes;
end;
//----------------------------------------------------------------------------------------------------------------------
class function TzAskPool.Read(const _Data: TBytes): TzAskPool;
var
	p: TzParcel;
begin
	p:=TzParcel.Read(_Data);
	try
		Result.Txs:=p.Hashes('txs');
	finally
		p.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzAskPool.Write: TBytes;
var
	w: TzParcelWriter;
begin
	w.Clear;
	w.Hashes('txs', Txs);
	Result:=w.ToBytes;
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
