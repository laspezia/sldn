//----------------------------------------------------------------------------------------------------------------------
// soldo.signature — подпись: доказательство, что платит хозяин, без единого слова о том, который
//----------------------------------------------------------------------------------------------------------------------
// ОБЫЧНАЯ ПОДПИСЬ (Шнорра) — это два числа, c и r. Подписать — значит:
//
//	взять случайное k и точку k·B;
//	c = хеш(сообщение, ключ A, точка k·B);
//	r = k − c·a, где a — закрытый ключ.
//
// Проверяющий считает c·A + r·B. Если r честное, это c·a·B + k·B − c·a·B = k·B, та самая точка, и хеш от неё снова даст c. Подобрать r без a не
// выйдет: c известно только после того, как точка выбрана. Замкнуть круг может лишь тот, кто знает a.
//
// КОЛЬЦО — тот же круг, но через всех сразу. На каждую монету кольца своя пара (c, r). Для чужих монет их берут наугад, а своей достаётся такое c,
// чтобы сумма всех c равнялась хешу. Проверяющий видит одинаковые пары и верную сумму: кто-то один замкнул круг честно, но место шва не видно.
//
// ОБРАЗ КЛЮЧА входит в тот же круг. Образ — это I = a·H(A), где H(A) — точка из хеша ключа. Для каждой монеты проверяют две точки:
//
//	L = c·A + r·B			хозяин знает a
//	R = c·I + r·H(A)		и образ сделан из того же самого a
//
// Поэтому подсунуть чужой или выдуманный образ нельзя, а у одной монеты он всегда один.
//
// Сообщение — хеш платежа без подписей (TzTx.PrefixHash): изменишь в платеже хоть байт, и все подписи неверны.
//----------------------------------------------------------------------------------------------------------------------
unit soldo.signature;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	soldo.hash,
	soldo.tx;
//----------------------------------------------------------------------------------------------------------------------
// _Keys — ключи монет кольца по порядку, _Signatures — столько же пар
function IsRingRight(const _Message, _KeyImage: TzHash; const _Keys: TArray<TzHash>; const _Signatures: TArray<TzSignature>): Boolean;
// обычная подпись: ими тратят общие монеты
function IsSignatureRight(const _Message, _Key: TzHash; const _Signature: TzSignature): Boolean;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
{$O+}
//----------------------------------------------------------------------------------------------------------------------
uses
	soldo.bytes,
	soldo.scalar,
	soldo.curve;
//----------------------------------------------------------------------------------------------------------------------
type
	TPair = packed record              // подпись по частям
		C, R: TzHash;
	end;
//----------------------------------------------------------------------------------------------------------------------
function IsRingRight(const _Message, _KeyImage: TzHash; const _Keys: TArray<TzHash>; const _Signatures: TArray<TzSignature>): Boolean;
var
	i: Integer;
	pair: TPair;
	key, image: TzPoint;
	imageTable, base: TzMultiples;
	sum: TzHash;
	circle: TzWriter;
begin
	Result:=False;
	if (_Keys=nil) or (Length(_Keys)<>Length(_Signatures)) then Exit;
	if not ReadPoint(_KeyImage, image) then Exit;
	imageTable:=MultiplesOf(image);
	base:=BaseMultiples;
	sum:=TzHash.Zero;
	circle.Clear;
	circle.Hash(_Message);
	for i:=0 to High(_Keys) do
		begin
			pair:=TPair(_Signatures[i]);
			if not IsScalar(pair.C) or not IsScalar(pair.R) then Exit;
			if not ReadPoint(_Keys[i], key) then Exit;
			circle.Hash(WritePoint(TwoProducts(pair.C, MultiplesOf(key), pair.R, base)));
			circle.Hash(WritePoint(TwoProducts(pair.C, imageTable, pair.R, MultiplesOf(HashToPoint(_Keys[i])))));
			sum:=ScalarAdd(sum, pair.C);
		end;
	Result:=ScalarOf(circle.ToHash)=sum;
end;
//----------------------------------------------------------------------------------------------------------------------
function IsSignatureRight(const _Message, _Key: TzHash; const _Signature: TzSignature): Boolean;
var
	pair: TPair;
	key: TzPoint;
	circle: TzWriter;
begin
	pair:=TPair(_Signature);
	Result:=IsScalar(pair.C) and IsScalar(pair.R) and ReadPoint(_Key, key);
	if not Result then Exit;
	circle.Clear;
	circle.Hash(_Message);
	circle.Hash(_Key);
	circle.Hash(WritePoint(TwoProducts(pair.C, MultiplesOf(key), pair.R, BaseMultiples)));
	Result:=ScalarOf(circle.ToHash)=pair.C;
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
