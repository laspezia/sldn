//----------------------------------------------------------------------------------------------------------------------
// soldo.levin — конверт: где в потоке байтов кончается одна посылка и начинается другая
//----------------------------------------------------------------------------------------------------------------------
// TCP отдаёт байты сплошной рекой: что отправлено двумя кусками, может прийти одним или пятью. Поэтому перед каждой посылкой едут 33 байта:
//
//	примета			8	одна и та же; не та — на том конце не узел
//	размер			8	сколько байтов посылки за конвертом
//	ждут ли ответа	1
//	номер			4	о чём посылка (soldo.messages)
//	код				4	у ответа: всё ли хорошо
//	вопрос, ответ	4	1 или 2
//	версия			4
//
// Способ этот называется Levin, по имени того, кто писал первый узел CryptoNote; примету автор назвал «кошмаром Бендера».
//
// Размер назвал тот, кто прислал, и верить ему нельзя: пока он не представился, посылка больше 256 КБ — уже повод проститься, а место в памяти даётся
// под то, что пришло.
//----------------------------------------------------------------------------------------------------------------------
unit soldo.levin;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils;
//----------------------------------------------------------------------------------------------------------------------
type
	TzFrameKind = (
		fkNotice,                      // сообщение: ответа не ждут
		fkQuestion,                    // вопрос
		fkAnswer                       // ответ на вопрос с тем же номером
	);
	TzFrame = record
		Kind: TzFrameKind;
		Command: UInt32;
		Code: Int32;
		Data: TBytes;
		class function Create(_Kind: TzFrameKind; _Command: UInt32; const _Data: TBytes; _Code: Int32 = 0): TzFrame; static;
		function ToBytes: TBytes;
	end;
//----------------------------------------------------------------------------------------------------------------------
	// Копит байты и отдаёт посылки целиком
	TzFrameReader = class
	private
		FHead: array[0..32] of Byte;
		FHeadSize: Integer;            // сколько байтов конверта уже есть
		FData: TBytes;
		FDataSize: Int64;              // сколько байтов посылки уже есть
		FPromised: Int64;
		FLimit: TFunc<UInt32, Int64>;
	public
		// _Limit — сколько байтов может быть в посылке с таким номером
		constructor Create(const _Limit: TFunc<UInt32, Int64>);
		// Взять из _Data сколько нужно, с места _At. True — посылка готова, и надо звать ещё: в остатке может быть следующая. Не конверт — EzBroken
		function Take(const _Data: TBytes; var _At: Integer; out _Frame: TzFrame): Boolean;
	end;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
uses
	soldo.bytes;
//----------------------------------------------------------------------------------------------------------------------
type
	THead = packed record
		Sign: UInt64;
		Size: UInt64;
		IsAnswerWanted: Byte;
		Command: UInt32;
		Code: Int32;
		Flags: UInt32;
		Version: UInt32;
	end;
//----------------------------------------------------------------------------------------------------------------------
const
	SIGN = $0101010101012101;
	FLAG_QUESTION = 1;
	FLAG_ANSWER = 2;
	VERSION = 1;
	PORTION = 1024*1024;
//----------------------------------------------------------------------------------------------------------------------
class function TzFrame.Create(_Kind: TzFrameKind; _Command: UInt32; const _Data: TBytes; _Code: Int32): TzFrame;
begin
	Result.Kind:=_Kind;
	Result.Command:=_Command;
	Result.Data:=_Data;
	Result.Code:=_Code;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzFrame.ToBytes: TBytes;
var
	head: THead;
begin
	head.Sign:=SIGN;
	head.Size:=UInt64(Length(Data));
	head.IsAnswerWanted:=Ord(Kind=fkQuestion);
	head.Command:=Command;
	head.Code:=Code;
	// сообщение у них тоже «вопрос», только без просьбы ответить
	if Kind=fkAnswer then head.Flags:=FLAG_ANSWER else head.Flags:=FLAG_QUESTION;
	head.Version:=VERSION;
	SetLength(Result, SizeOf(head)+Length(Data));
	Move(head, Result[0], SizeOf(head));
	Move(Pointer(Data)^, (PByte(Result)+SizeOf(head))^, Length(Data));
end;
//----------------------------------------------------------------------------------------------------------------------
constructor TzFrameReader.Create(const _Limit: TFunc<UInt32, Int64>);
begin
	inherited Create;
	Assert(SizeOf(THead)=SizeOf(FHead));
	FLimit:=_Limit;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzFrameReader.Take(const _Data: TBytes; var _At: Integer; out _Frame: TzFrame): Boolean;
var
	head: THead;
	size, room: Int64;
begin
	// конверт
	if FHeadSize<SizeOf(FHead)
	then
		begin
			size:=SizeOf(FHead)-FHeadSize;
			if size>Length(_Data)-_At then size:=Length(_Data)-_At;
			if size<=0 then Exit(False);
			Move(_Data[_At], FHead[FHeadSize], size);
			Inc(FHeadSize, size);
			Inc(_At, size);
			if FHeadSize<SizeOf(FHead) then Exit(False);
			Move(FHead, head, SizeOf(head));
			if head.Sign<>SIGN then raise EzBroken.Create('it does not talk like a node');
			if head.Size>UInt64(FLimit(head.Command)) then raise EzBroken.CreateFmt('the message %u is too big, %u bytes', [head.Command, head.Size]);
			FPromised:=Int64(head.Size);
			FDataSize:=0;
			FData:=nil;
		end;

	// посылка
	size:=FPromised-FDataSize;
	if size>Length(_Data)-_At then size:=Length(_Data)-_At;
	if size>0
	then
		begin
			if FDataSize+size>Length(FData)
			then
				begin
					room:=2*(FDataSize+size)+PORTION;
					if room>FPromised then room:=FPromised;
					SetLength(FData, room);
				end;
			Move(_Data[_At], FData[FDataSize], size);
			Inc(FDataSize, size);
			Inc(_At, size);
		end;
	if FDataSize<FPromised then Exit(False);

	Move(FHead, head, SizeOf(head));
	if head.Flags and FLAG_ANSWER<>0 then _Frame.Kind:=fkAnswer
	else if head.IsAnswerWanted<>0 then _Frame.Kind:=fkQuestion
	else _Frame.Kind:=fkNotice;
	_Frame.Command:=head.Command;
	_Frame.Code:=head.Code;
	_Frame.Data:=FData;
	FData:=nil;
	FHeadSize:=0;
	Result:=True;
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
