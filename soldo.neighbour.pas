//----------------------------------------------------------------------------------------------------------------------
// soldo.neighbour — сосед: другой узел, с которым мы сейчас соединены
//----------------------------------------------------------------------------------------------------------------------
// Всё, что о соседе известно, и три способа ему сказать: сообщить, спросить, ответить. Решает, что говорить, не он: о себе — soldo.node, о цепочке — soldo.sync.
//
// ПРОВОД (TzWire) — то, по чему идут байты. Здесь он только назван: настоящий, на сокетах Windows, — в sldn.net, а проверки (tests\soldotown.pas) соединяют десяток
// узлов в памяти, без сети вовсе. Узел разницы не видит.
//----------------------------------------------------------------------------------------------------------------------
unit soldo.neighbour;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils,
	soldo.levin,
	soldo.messages,
	soldo.peers;
//----------------------------------------------------------------------------------------------------------------------
type
	TzWire = class abstract
	public
		// Не ждёт: положить в очередь и вернуться. Узел думает одним потоком, и медленный сосед не должен его задержать
		procedure Send(const _Data: TBytes); virtual; abstract;
		// Проститься. Уже положенное ещё можно отправить
		procedure Hang; virtual; abstract;
	end;
//----------------------------------------------------------------------------------------------------------------------
	TzAim = (
		aimTalk,                           // быть соседями
		aimPing                            // только узнать, отвечает ли там узел
	);
	TzNeighbour = class
	private
		FWire: TzWire;
		FAddress: TzPeerAddress;
		FIsGuest: Boolean;
		FAim: TzAim;
		FFrames: TzFrameReader;
		function LimitOf(_Command: UInt32): Int64;
	public
		Id: UInt64;                        // номер узла, из визитки
		Version: Byte;
		Tip: TzTip;                        // конец его цепочки, насколько мы знаем
		IsIntroduced: Boolean;
		WrongTxs: Integer;                 // сколько негодных платежей прислал
		IsGone: Boolean;                   // простились; ждём, пока провод уберут
		Opened: UInt64;                    // когда соединились и когда от него последний раз что-то пришло, мс
		LastHeard: UInt64;
		constructor Create(_Wire: TzWire; const _Address: TzPeerAddress; _IsGuest: Boolean; _Aim: TzAim);
		destructor Destroy; override;
		procedure Tell(_Command: UInt32; const _Data: TBytes);
		procedure Ask(_Command: UInt32; const _Data: TBytes);
		procedure Answer(_Command: UInt32; const _Data: TBytes; _Code: Int32);
		procedure Hang;
		// имя для журнала
		function ToString: string; override;
		property Address: TzPeerAddress read FAddress;
		property IsGuest: Boolean read FIsGuest;        // он пришёл к нам, а не мы к нему
		property Aim: TzAim read FAim;
		property Frames: TzFrameReader read FFrames;
	end;
//----------------------------------------------------------------------------------------------------------------------
	// Как расстаёмся. От этого зависит, когда поговорим снова
	TzParting = (
		paQuiet,                           // бывает: молчит, ушёл, занят
		paWrong,                           // нарушил правила: десять минут с этим адресом не разговариваем
		paOtherBranch,                     // у него другая ветка, и перейти на неё нельзя. Он не виноват, но говорить не о чем
		paOldRules                         // старая программа: о переходе не знает и строит свою цепочку. Запоминаем её номер, а не адрес: на той же машине часто стоит и новая
	);
	TzPartProc = reference to procedure(_Neighbour: TzNeighbour; const _Reason: string; _Parting: TzParting);
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
const
	LIMIT_STRANGER = 256*1024;
	LIMIT_USUAL = 4*1024*1024;
	LIMIT_BLOCKS = 100*1000*1000;
//----------------------------------------------------------------------------------------------------------------------
constructor TzNeighbour.Create(_Wire: TzWire; const _Address: TzPeerAddress; _IsGuest: Boolean; _Aim: TzAim);
begin
	inherited Create;
	FWire:=_Wire;
	FAddress:=_Address;
	FIsGuest:=_IsGuest;
	FAim:=_Aim;
	FFrames:=TzFrameReader.Create(LimitOf);
end;
//----------------------------------------------------------------------------------------------------------------------
destructor TzNeighbour.Destroy;
begin
	FFrames.Free;
	inherited;
end;
//----------------------------------------------------------------------------------------------------------------------
// Кто не представился, много не пришлёт. Большими бывают только посылки с блоками и чужой пул
function TzNeighbour.LimitOf(_Command: UInt32): Int64;
begin
	if not IsIntroduced then Exit(LIMIT_STRANGER);
	case _Command of
		MSG_NEW_BLOCK, MSG_NEW_TXS, MSG_BLOCKS: Result:=LIMIT_BLOCKS;
	else
		Result:=LIMIT_USUAL;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNeighbour.Tell(_Command: UInt32; const _Data: TBytes);
begin
	if not IsGone then FWire.Send(TzFrame.Create(fkNotice, _Command, _Data).ToBytes);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNeighbour.Ask(_Command: UInt32; const _Data: TBytes);
begin
	if not IsGone then FWire.Send(TzFrame.Create(fkQuestion, _Command, _Data).ToBytes);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNeighbour.Answer(_Command: UInt32; const _Data: TBytes; _Code: Int32);
begin
	if not IsGone then FWire.Send(TzFrame.Create(fkAnswer, _Command, _Data, _Code).ToBytes);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzNeighbour.Hang;
begin
	if IsGone then Exit;
	IsGone:=True;
	FWire.Hang;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzNeighbour.ToString: string;
begin
	Result:=FAddress.ToString;
	if FIsGuest then Result:=Result+' (came to us)';
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
