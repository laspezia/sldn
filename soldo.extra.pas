//----------------------------------------------------------------------------------------------------------------------
// soldo.extra — «разное» в конце платежа: ключ, по которому получатель узнаёт свои монеты, номер заказа, записка
//----------------------------------------------------------------------------------------------------------------------
// Платёж кончается куском байтов, который узел почти не толкует. Внутри — поля одно за другим, перед каждым метка:
//
//	00  набивка, одни нули до самого конца
//	01  открытый ключ платежа. Без него получатель не узнает свои монеты: по нему и по своему закрытому ключу он проверяет каждый выход
//	02  до 255 байт на любое дело. Начинаются с 00 и ещё 32 байт — это номер заказа (payment id), по нему биржа различает покупателей.
//	    Майнер кладёт сюда что угодно, лишь бы хеш вышел другим
//	03  метка внешнего блока: хеш нашего блока внутри чужого (soldo.root)
//	04  записка, зашифрованная для получателя
//	05  до какого времени платёж может ждать в пуле
//
// Неизвестную метку узел пропускает как один байт и читает дальше — так вёл себя первый узел сети, и так теперь должны все: от того, найдётся ли
// метка 03, зависит, годен ли блок. По той же причине ошибка в середине не отменяет поля, прочитанные до неё.
//----------------------------------------------------------------------------------------------------------------------
unit soldo.extra;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils,
	soldo.hash,
	soldo.bytes;
//----------------------------------------------------------------------------------------------------------------------
type
	TzExtraKind = (ekPadding, ekKey, ekNonce, ekMergeMark, ekMessage, ekLifetime);
	TzExtraField = record
		Kind: TzExtraKind;
		Hash: TzHash;                  // ekKey: ключ; ekMergeMark: корень дерева
		Data: TBytes;                  // ekNonce, ekMessage
		Number: UInt64;                // ekPadding: сколько нулей; ekMergeMark: высота дерева; ekLifetime: время
	end;
//----------------------------------------------------------------------------------------------------------------------
	TzExtra = record
		Fields: TArray<TzExtraField>;
		IsWhole: Boolean;              // дочитано до конца без ошибок
		class function Parse(const _Data: TBytes): TzExtra; static;
		// первое поле этого вида; False — нет
		function Find(_Kind: TzExtraKind; out _Field: TzExtraField): Boolean;
		function FindPaymentId(out _Id: TzHash): Boolean;
	end;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
{$O+}
//----------------------------------------------------------------------------------------------------------------------
const
	MAX_PADDING = 255;
	NONCE_PAYMENT_ID = $00;
//----------------------------------------------------------------------------------------------------------------------
// False — набивка неправильная: слишком длинная или не из нулей
function ReadPadding(var _R: TzReader; out _Field: TzExtraField): Boolean;
begin
	_Field.Kind:=ekPadding;
	_Field.Number:=1;                      // сама метка — тоже ноль
	while not _R.IsEnd and (_Field.Number<=MAX_PADDING) do
		begin
			if _R.Tag<>0 then Exit(False);
			Inc(_Field.Number);
		end;
	Result:=_Field.Number<=MAX_PADDING;
end;
//----------------------------------------------------------------------------------------------------------------------
// Метка внешнего блока лежит посылкой с длиной. Что в посылке после корня, никто не смотрит
procedure ReadMergeMark(var _R: TzReader; out _Field: TzExtraField);
var
	inner: TzReader;
begin
	_Field.Kind:=ekMergeMark;
	_Field.Data:=_R.Blob;
	inner:=TzReader.Create(_Field.Data);
	_Field.Number:=inner.Num64;
	_Field.Hash:=inner.Hash;
end;
//----------------------------------------------------------------------------------------------------------------------
class function TzExtra.Parse(const _Data: TBytes): TzExtra;
var
	r: TzReader;
	field: TzExtraField;
	isKnown: Boolean;
begin
	Result.Fields:=nil;
	Result.IsWhole:=False;
	r:=TzReader.Create(_Data);
	try
		while not r.IsEnd do
			begin
				field:=Default(TzExtraField);
				isKnown:=True;
				case r.Tag of
					$00: if not ReadPadding(r, field) then Exit;
					$01:
						begin
							field.Kind:=ekKey;
							field.Hash:=r.Hash;
						end;
					$02:
						begin
							field.Kind:=ekNonce;
							SetLength(field.Data, r.Tag);  // здесь длина — просто байт
							r.Raw(Pointer(field.Data), Length(field.Data));
						end;
					$03: ReadMergeMark(r, field);
					$04:
						begin
							field.Kind:=ekMessage;
							field.Data:=r.Blob;
						end;
					$05:
						begin
							field.Kind:=ekLifetime;
							r.Num8;                        // длина, и тоже никому не нужна
							field.Number:=r.Num64;
						end;
				else
					isKnown:=False;
				end;
				if isKnown then Result.Fields:=Result.Fields+[field];
			end;
		Result.IsWhole:=True;
	except
		on EzBroken do ;                       // остаётся то, что прочитали до ошибки
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzExtra.Find(_Kind: TzExtraKind; out _Field: TzExtraField): Boolean;
var
	i: Integer;
begin
	for i:=0 to High(Fields) do
		if Fields[i].Kind=_Kind
		then
			begin
				_Field:=Fields[i];
				Exit(True);
			end;
	Result:=False;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzExtra.FindPaymentId(out _Id: TzHash): Boolean;
var
	field: TzExtraField;
begin
	Result:=Find(ekNonce, field) and (Length(field.Data)=1+SizeOf(TzHash)) and (field.Data[0]=NONCE_PAYMENT_ID);
	if Result then Move(field.Data[1], _Id, SizeOf(_Id));
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
