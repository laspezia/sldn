//----------------------------------------------------------------------------------------------------------------------
// z.crypto.ed25519 — быстрый открытый ключ Ed25519 из seed (путь ref10), по одному и пачкой
//----------------------------------------------------------------------------------------------------------------------
// Зачем: подбор ключей Yggdrasil (AirMill) считает открытый ключ на каждом случайном seed — это почти вся его работа.
// z.cex.ed25519 (порт TweetNaCl) верен, но медленный: разряды по 16 бит, лесенка по всем 256 битам, обращение на каждый
// ключ. Здесь — путь ref10 (SUPERCOP): разряды по 25,5 бита в Int32, произведения в Int64 (128-битных целых в Delphi нет);
// таблица кратных базовой точки 32 × 8 и знаковые цифры по 4 бита — 64 сложения вместо 256 удвоений и сложений; пачкой —
// одно обращение на 64 ключа (приём Монтгомери). Только открытый ключ: подписи здесь нет.
//
// Таблицу не переписывали из ref10 (7680 чисел — опечатку не найти), а считают при загрузке модуля из базовой точки:
// это миллисекунды. Тела FeMul, FeMul2, FeSq развёрнуты генератором по правилу ref10 (множитель 2 у пары нечётных разрядов,
// 19 — за переносом через 2^255), а не набраны руками.
//
// НЕ ПОСТОЯННОЕ ВРЕМЯ: выбор из таблицы — прямым индексом, нулевая цифра пропускается, время и кэш зависят от закрытого
// ключа. Для подбора на своей машине это приемлемо — кто может мерить кэш этого процесса, тот прочтёт и его вывод; для
// подписи на чужом сервере — нет, там z.cex.ed25519.
//
// Сверка — пробник AirMill tests\edtest: SHA-512 против System.Hash, примеры RFC 8032, бит в бит с z.cex.ed25519 на
// 10 000 случайных seed, пачки разной длины против одиночного пути.
//----------------------------------------------------------------------------------------------------------------------
unit z.crypto.ed25519;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
type
	TzEdKey = array[0..31] of Byte;          // seed (закрытый ключ) или открытый ключ
	TzEdDigest = array[0..63] of Byte;
//----------------------------------------------------------------------------------------------------------------------
procedure zEdPublic(const _Seed: TzEdKey; out _Public: TzEdKey);
// много сразу: обращение одно на 64 ключа — так подбор быстрее раза в полтора. _Publics не короче _Seeds
procedure zEdPublicBatch(const _Seeds: array of TzEdKey; var _Publics: array of TzEdKey);
// SHA-512 ровно 32 байт, без кучи: System.Hash заводит массивы на каждый вызов
procedure zEdSha512(const _Message: TzEdKey; out _Digest: TzEdDigest);
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
// переполнение и выход за диапазон здесь — часть арифметики по модулю, в отладочной сборке проверки её бы ломали
{$Q-}
{$R-}
// скорость — смысл модуля: отладочная сборка проекта (Optimization off) замедлила бы его в разы
{$O+}
//----------------------------------------------------------------------------------------------------------------------
type
	// элемент поля 2^255−19: разряд i весит 2^⌈25,5·i⌉ — чётные по 26 бит, нечётные по 25
	TFe = array[0..9] of Int32;
	TGeP2 = record
		X, Y, Z: TFe;
	end;
	PGeP2 = ^TGeP2;
	TGeP3 = record                         // x = X/Z, y = Y/Z, xy = T/Z
		X, Y, Z, T: TFe;
	end;
	TGeP1P1 = record                       // x = X/Z, y = Y/T
		X, Y, Z, T: TFe;
	end;
	TGePrecomp = record                    // аффинная точка таблицы
		YPlusX, YMinusX, XY2D: TFe;
	end;
	TGeCached = record
		YPlusX, YMinusX, Z, T2D: TFe;
	end;
//----------------------------------------------------------------------------------------------------------------------
const
	// перенос в ref10 — арифметический сдвиг, а shr у Int64 в Delphi логический. Сдвигаем h+2^62: число неотрицательно
	// (|h| < 2^61 по оценкам ref10), и floor((h+2^62)/2^n) = floor(h/2^n) + 2^(62−n) — остаётся вычесть K
	B26 = Int64($4000000002000000);        // 2^62 + 2^25: смещение и округление
	K26 = Int64($0000001000000000);        // 2^36
	B25 = Int64($4000000001000000);        // 2^62 + 2^24
	K25 = Int64($0000002000000000);        // 2^37
	LIMB_OFFSET: array[0..9] of Integer = (0, 26, 51, 77, 102, 128, 153, 179, 204, 230);
	LIMB_BITS: array[0..9] of Integer = (26, 25, 26, 25, 26, 25, 26, 25, 26, 25);
	// базовая точка B, младший байт первым: y = 4/5
	BASE_X: TzEdKey = ($1A, $D5, $25, $8F, $60, $2D, $56, $C9, $B2, $A7, $25, $95, $60, $C7, $2C, $69,
		$5C, $DC, $D6, $FD, $31, $E2, $A4, $C0, $FE, $53, $6E, $CD, $D3, $36, $69, $21);
	BASE_Y: TzEdKey = ($58, $66, $66, $66, $66, $66, $66, $66, $66, $66, $66, $66, $66, $66, $66, $66,
		$66, $66, $66, $66, $66, $66, $66, $66, $66, $66, $66, $66, $66, $66, $66, $66);
	// SHA-512 (FIPS 180-4): дробные части кубических корней первых 80 простых и квадратных — первых 8. Посчитаны
	// из определения (BigInteger), а не переписаны
	SHA_K: array[0..79] of UInt64 = (
		$428A2F98D728AE22, $7137449123EF65CD, $B5C0FBCFEC4D3B2F, $E9B5DBA58189DBBC,
		$3956C25BF348B538, $59F111F1B605D019, $923F82A4AF194F9B, $AB1C5ED5DA6D8118,
		$D807AA98A3030242, $12835B0145706FBE, $243185BE4EE4B28C, $550C7DC3D5FFB4E2,
		$72BE5D74F27B896F, $80DEB1FE3B1696B1, $9BDC06A725C71235, $C19BF174CF692694,
		$E49B69C19EF14AD2, $EFBE4786384F25E3, $0FC19DC68B8CD5B5, $240CA1CC77AC9C65,
		$2DE92C6F592B0275, $4A7484AA6EA6E483, $5CB0A9DCBD41FBD4, $76F988DA831153B5,
		$983E5152EE66DFAB, $A831C66D2DB43210, $B00327C898FB213F, $BF597FC7BEEF0EE4,
		$C6E00BF33DA88FC2, $D5A79147930AA725, $06CA6351E003826F, $142929670A0E6E70,
		$27B70A8546D22FFC, $2E1B21385C26C926, $4D2C6DFC5AC42AED, $53380D139D95B3DF,
		$650A73548BAF63DE, $766A0ABB3C77B2A8, $81C2C92E47EDAEE6, $92722C851482353B,
		$A2BFE8A14CF10364, $A81A664BBC423001, $C24B8B70D0F89791, $C76C51A30654BE30,
		$D192E819D6EF5218, $D69906245565A910, $F40E35855771202A, $106AA07032BBD1B8,
		$19A4C116B8D2D0C8, $1E376C085141AB53, $2748774CDF8EEB99, $34B0BCB5E19B48A8,
		$391C0CB3C5C95A63, $4ED8AA4AE3418ACB, $5B9CCA4F7763E373, $682E6FF3D6B2B8A3,
		$748F82EE5DEFB2FC, $78A5636F43172F60, $84C87814A1F0AB72, $8CC702081A6439EC,
		$90BEFFFA23631E28, $A4506CEBDE82BDE9, $BEF9A3F7B2C67915, $C67178F2E372532B,
		$CA273ECEEA26619C, $D186B8C721C0C207, $EADA7DD6CDE0EB1E, $F57D4F7FEE6ED178,
		$06F067AA72176FBA, $0A637DC5A2C898A6, $113F9804BEF90DAE, $1B710B35131C471B,
		$28DB77F523047D84, $32CAAB7B40C72493, $3C9EBE0A15C9BEBC, $431D67C49C100D4C,
		$4CC5D4BECB3E42B6, $597F299CFC657E2A, $5FCB6FAB3AD6FAEC, $6C44198C4A475817
	);
	SHA_IV: array[0..7] of UInt64 = (
		$6A09E667F3BCC908, $BB67AE8584CAA73B, $3C6EF372FE94F82B, $A54FF53A5F1D36F1,
		$510E527FADE682D1, $9B05688C2B3E6C1F, $1F83D9ABFB41BD6B, $5BE0CD19137E2179
	);
	BATCH_CHUNK = 64;
//----------------------------------------------------------------------------------------------------------------------
var
	FeD2: TFe;                                        // 2d, d = −121665/121666
	BaseTable: array[0..31, 0..7] of TGePrecomp;      // [i, j] = (j+1)·256^i·B
//----------------------------------------------------------------------------------------------------------------------
// SHA-512
//----------------------------------------------------------------------------------------------------------------------
function Ror(_X: UInt64; _N: Integer): UInt64; inline;
begin
	Result:=(_X shr _N) or (_X shl (64-_N));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure zEdSha512(const _Message: TzEdKey; out _Digest: TzEdDigest);
var
	w: array[0..79] of UInt64;
	s: array[0..7] of UInt64;
	a, b, c, d, e, f, g, h, t1, t2, v: UInt64;
	i, j: Integer;
begin
	for i:=0 to 3 do
		begin
			v:=0;
			for j:=0 to 7 do v:=(v shl 8) or _Message[i*8+j];
			w[i]:=v;
		end;
	// 32 байта — один блок: за сообщением бит 1, нули, в конце длина в битах
	w[4]:=UInt64(1) shl 63;
	for i:=5 to 14 do w[i]:=0;
	w[15]:=256;
	for i:=16 to 79 do
		w[i]:=(Ror(w[i-2], 19) xor Ror(w[i-2], 61) xor (w[i-2] shr 6))+w[i-7]
			+(Ror(w[i-15], 1) xor Ror(w[i-15], 8) xor (w[i-15] shr 7))+w[i-16];
	a:=SHA_IV[0];
	b:=SHA_IV[1];
	c:=SHA_IV[2];
	d:=SHA_IV[3];
	e:=SHA_IV[4];
	f:=SHA_IV[5];
	g:=SHA_IV[6];
	h:=SHA_IV[7];
	for i:=0 to 79 do
		begin
			t1:=h+(Ror(e, 14) xor Ror(e, 18) xor Ror(e, 41))+((e and f) xor ((not e) and g))+SHA_K[i]+w[i];
			t2:=(Ror(a, 28) xor Ror(a, 34) xor Ror(a, 39))+((a and b) xor (a and c) xor (b and c));
			h:=g;
			g:=f;
			f:=e;
			e:=d+t1;
			d:=c;
			c:=b;
			b:=a;
			a:=t1+t2;
		end;
	s[0]:=SHA_IV[0]+a;
	s[1]:=SHA_IV[1]+b;
	s[2]:=SHA_IV[2]+c;
	s[3]:=SHA_IV[3]+d;
	s[4]:=SHA_IV[4]+e;
	s[5]:=SHA_IV[5]+f;
	s[6]:=SHA_IV[6]+g;
	s[7]:=SHA_IV[7]+h;
	for i:=0 to 7 do
		for j:=0 to 7 do _Digest[i*8+j]:=Byte(s[i] shr (56-8*j));
end;
//----------------------------------------------------------------------------------------------------------------------
// ПОЛЕ
//----------------------------------------------------------------------------------------------------------------------
// сдвиг со знаком для |_V| < 2^62 — тем же смещением, что B26/B25; только вне горячего пути
function Sar(_V: Int64; _Bits: Integer): Int64; inline;
begin
	Result:=Int64(UInt64(_V+$4000000000000000) shr _Bits)-($4000000000000000 shr _Bits);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure Fe0(var _H: TFe);
begin
	FillChar(_H, SizeOf(_H), 0);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure Fe1(var _H: TFe);
begin
	FillChar(_H, SizeOf(_H), 0);
	_H[0]:=1;
end;
//----------------------------------------------------------------------------------------------------------------------
// сумма и разность без переноса: следующий FeMul выдерживает до 1,65·2^26 в разряде (оценки ref10)
procedure FeAdd(var _H: TFe; const _F, _G: TFe); inline;
begin
	_H[0]:=_F[0]+_G[0];
	_H[1]:=_F[1]+_G[1];
	_H[2]:=_F[2]+_G[2];
	_H[3]:=_F[3]+_G[3];
	_H[4]:=_F[4]+_G[4];
	_H[5]:=_F[5]+_G[5];
	_H[6]:=_F[6]+_G[6];
	_H[7]:=_F[7]+_G[7];
	_H[8]:=_F[8]+_G[8];
	_H[9]:=_F[9]+_G[9];
end;
//----------------------------------------------------------------------------------------------------------------------
procedure FeSub(var _H: TFe; const _F, _G: TFe); inline;
begin
	_H[0]:=_F[0]-_G[0];
	_H[1]:=_F[1]-_G[1];
	_H[2]:=_F[2]-_G[2];
	_H[3]:=_F[3]-_G[3];
	_H[4]:=_F[4]-_G[4];
	_H[5]:=_F[5]-_G[5];
	_H[6]:=_F[6]-_G[6];
	_H[7]:=_F[7]-_G[7];
	_H[8]:=_F[8]-_G[8];
	_H[9]:=_F[9]-_G[9];
end;
//----------------------------------------------------------------------------------------------------------------------
// _H = fg. _H может совпадать с _F и _G: пишем в него, только когда всё прочитано
procedure FeMul(var _H: TFe; const _F, _G: TFe);
var
	f0, f1, f2, f3, f4, f5, f6, f7, f8, f9: Int64;
	g0, g1, g2, g3, g4, g5, g6, g7, g8, g9: Int64;
	f1_2, f3_2, f5_2, f7_2, f9_2: Int64;
	g1_19, g2_19, g3_19, g4_19, g5_19, g6_19, g7_19, g8_19, g9_19: Int64;
	h0, h1, h2, h3, h4, h5, h6, h7, h8, h9, c: Int64;
begin
	f0:=_F[0];
	f1:=_F[1];
	f2:=_F[2];
	f3:=_F[3];
	f4:=_F[4];
	f5:=_F[5];
	f6:=_F[6];
	f7:=_F[7];
	f8:=_F[8];
	f9:=_F[9];
	g0:=_G[0];
	g1:=_G[1];
	g2:=_G[2];
	g3:=_G[3];
	g4:=_G[4];
	g5:=_G[5];
	g6:=_G[6];
	g7:=_G[7];
	g8:=_G[8];
	g9:=_G[9];
	f1_2:=2*f1;
	f3_2:=2*f3;
	f5_2:=2*f5;
	f7_2:=2*f7;
	f9_2:=2*f9;
	g1_19:=19*g1;
	g2_19:=19*g2;
	g3_19:=19*g3;
	g4_19:=19*g4;
	g5_19:=19*g5;
	g6_19:=19*g6;
	g7_19:=19*g7;
	g8_19:=19*g8;
	g9_19:=19*g9;
	h0:=f0*g0+f1_2*g9_19+f2*g8_19+f3_2*g7_19+f4*g6_19+f5_2*g5_19+f6*g4_19+f7_2*g3_19+f8*g2_19+f9_2*g1_19;
	h1:=f0*g1+f1*g0+f2*g9_19+f3*g8_19+f4*g7_19+f5*g6_19+f6*g5_19+f7*g4_19+f8*g3_19+f9*g2_19;
	h2:=f0*g2+f1_2*g1+f2*g0+f3_2*g9_19+f4*g8_19+f5_2*g7_19+f6*g6_19+f7_2*g5_19+f8*g4_19+f9_2*g3_19;
	h3:=f0*g3+f1*g2+f2*g1+f3*g0+f4*g9_19+f5*g8_19+f6*g7_19+f7*g6_19+f8*g5_19+f9*g4_19;
	h4:=f0*g4+f1_2*g3+f2*g2+f3_2*g1+f4*g0+f5_2*g9_19+f6*g8_19+f7_2*g7_19+f8*g6_19+f9_2*g5_19;
	h5:=f0*g5+f1*g4+f2*g3+f3*g2+f4*g1+f5*g0+f6*g9_19+f7*g8_19+f8*g7_19+f9*g6_19;
	h6:=f0*g6+f1_2*g5+f2*g4+f3_2*g3+f4*g2+f5_2*g1+f6*g0+f7_2*g9_19+f8*g8_19+f9_2*g7_19;
	h7:=f0*g7+f1*g6+f2*g5+f3*g4+f4*g3+f5*g2+f6*g1+f7*g0+f8*g9_19+f9*g8_19;
	h8:=f0*g8+f1_2*g7+f2*g6+f3_2*g5+f4*g4+f5_2*g3+f6*g2+f7_2*g1+f8*g0+f9_2*g9_19;
	h9:=f0*g9+f1*g8+f2*g7+f3*g6+f4*g5+f5*g4+f6*g3+f7*g2+f8*g1+f9*g0;
	c:=Int64(UInt64(h0+B26) shr 26)-K26;
	h1:=h1+c;
	h0:=h0-(c shl 26);
	c:=Int64(UInt64(h4+B26) shr 26)-K26;
	h5:=h5+c;
	h4:=h4-(c shl 26);
	c:=Int64(UInt64(h1+B25) shr 25)-K25;
	h2:=h2+c;
	h1:=h1-(c shl 25);
	c:=Int64(UInt64(h5+B25) shr 25)-K25;
	h6:=h6+c;
	h5:=h5-(c shl 25);
	c:=Int64(UInt64(h2+B26) shr 26)-K26;
	h3:=h3+c;
	h2:=h2-(c shl 26);
	c:=Int64(UInt64(h6+B26) shr 26)-K26;
	h7:=h7+c;
	h6:=h6-(c shl 26);
	c:=Int64(UInt64(h3+B25) shr 25)-K25;
	h4:=h4+c;
	h3:=h3-(c shl 25);
	c:=Int64(UInt64(h7+B25) shr 25)-K25;
	h8:=h8+c;
	h7:=h7-(c shl 25);
	c:=Int64(UInt64(h4+B26) shr 26)-K26;
	h5:=h5+c;
	h4:=h4-(c shl 26);
	c:=Int64(UInt64(h8+B26) shr 26)-K26;
	h9:=h9+c;
	h8:=h8-(c shl 26);
	c:=Int64(UInt64(h9+B25) shr 25)-K25;
	h0:=h0+c*19;
	h9:=h9-(c shl 25);
	c:=Int64(UInt64(h0+B26) shr 26)-K26;
	h1:=h1+c;
	h0:=h0-(c shl 26);
	_H[0]:=Int32(h0);
	_H[1]:=Int32(h1);
	_H[2]:=Int32(h2);
	_H[3]:=Int32(h3);
	_H[4]:=Int32(h4);
	_H[5]:=Int32(h5);
	_H[6]:=Int32(h6);
	_H[7]:=Int32(h7);
	_H[8]:=Int32(h8);
	_H[9]:=Int32(h9);
end;
//----------------------------------------------------------------------------------------------------------------------
// _H = 2fg: удвоение до переноса — после переноса разряды вышли бы за границы, которые держит FeMul
procedure FeMul2(var _H: TFe; const _F, _G: TFe);
var
	f0, f1, f2, f3, f4, f5, f6, f7, f8, f9: Int64;
	g0, g1, g2, g3, g4, g5, g6, g7, g8, g9: Int64;
	f1_2, f3_2, f5_2, f7_2, f9_2: Int64;
	g1_19, g2_19, g3_19, g4_19, g5_19, g6_19, g7_19, g8_19, g9_19: Int64;
	h0, h1, h2, h3, h4, h5, h6, h7, h8, h9, c: Int64;
begin
	f0:=_F[0];
	f1:=_F[1];
	f2:=_F[2];
	f3:=_F[3];
	f4:=_F[4];
	f5:=_F[5];
	f6:=_F[6];
	f7:=_F[7];
	f8:=_F[8];
	f9:=_F[9];
	g0:=_G[0];
	g1:=_G[1];
	g2:=_G[2];
	g3:=_G[3];
	g4:=_G[4];
	g5:=_G[5];
	g6:=_G[6];
	g7:=_G[7];
	g8:=_G[8];
	g9:=_G[9];
	f1_2:=2*f1;
	f3_2:=2*f3;
	f5_2:=2*f5;
	f7_2:=2*f7;
	f9_2:=2*f9;
	g1_19:=19*g1;
	g2_19:=19*g2;
	g3_19:=19*g3;
	g4_19:=19*g4;
	g5_19:=19*g5;
	g6_19:=19*g6;
	g7_19:=19*g7;
	g8_19:=19*g8;
	g9_19:=19*g9;
	h0:=f0*g0+f1_2*g9_19+f2*g8_19+f3_2*g7_19+f4*g6_19+f5_2*g5_19+f6*g4_19+f7_2*g3_19+f8*g2_19+f9_2*g1_19;
	h1:=f0*g1+f1*g0+f2*g9_19+f3*g8_19+f4*g7_19+f5*g6_19+f6*g5_19+f7*g4_19+f8*g3_19+f9*g2_19;
	h2:=f0*g2+f1_2*g1+f2*g0+f3_2*g9_19+f4*g8_19+f5_2*g7_19+f6*g6_19+f7_2*g5_19+f8*g4_19+f9_2*g3_19;
	h3:=f0*g3+f1*g2+f2*g1+f3*g0+f4*g9_19+f5*g8_19+f6*g7_19+f7*g6_19+f8*g5_19+f9*g4_19;
	h4:=f0*g4+f1_2*g3+f2*g2+f3_2*g1+f4*g0+f5_2*g9_19+f6*g8_19+f7_2*g7_19+f8*g6_19+f9_2*g5_19;
	h5:=f0*g5+f1*g4+f2*g3+f3*g2+f4*g1+f5*g0+f6*g9_19+f7*g8_19+f8*g7_19+f9*g6_19;
	h6:=f0*g6+f1_2*g5+f2*g4+f3_2*g3+f4*g2+f5_2*g1+f6*g0+f7_2*g9_19+f8*g8_19+f9_2*g7_19;
	h7:=f0*g7+f1*g6+f2*g5+f3*g4+f4*g3+f5*g2+f6*g1+f7*g0+f8*g9_19+f9*g8_19;
	h8:=f0*g8+f1_2*g7+f2*g6+f3_2*g5+f4*g4+f5_2*g3+f6*g2+f7_2*g1+f8*g0+f9_2*g9_19;
	h9:=f0*g9+f1*g8+f2*g7+f3*g6+f4*g5+f5*g4+f6*g3+f7*g2+f8*g1+f9*g0;
	h0:=h0+h0;
	h1:=h1+h1;
	h2:=h2+h2;
	h3:=h3+h3;
	h4:=h4+h4;
	h5:=h5+h5;
	h6:=h6+h6;
	h7:=h7+h7;
	h8:=h8+h8;
	h9:=h9+h9;
	c:=Int64(UInt64(h0+B26) shr 26)-K26;
	h1:=h1+c;
	h0:=h0-(c shl 26);
	c:=Int64(UInt64(h4+B26) shr 26)-K26;
	h5:=h5+c;
	h4:=h4-(c shl 26);
	c:=Int64(UInt64(h1+B25) shr 25)-K25;
	h2:=h2+c;
	h1:=h1-(c shl 25);
	c:=Int64(UInt64(h5+B25) shr 25)-K25;
	h6:=h6+c;
	h5:=h5-(c shl 25);
	c:=Int64(UInt64(h2+B26) shr 26)-K26;
	h3:=h3+c;
	h2:=h2-(c shl 26);
	c:=Int64(UInt64(h6+B26) shr 26)-K26;
	h7:=h7+c;
	h6:=h6-(c shl 26);
	c:=Int64(UInt64(h3+B25) shr 25)-K25;
	h4:=h4+c;
	h3:=h3-(c shl 25);
	c:=Int64(UInt64(h7+B25) shr 25)-K25;
	h8:=h8+c;
	h7:=h7-(c shl 25);
	c:=Int64(UInt64(h4+B26) shr 26)-K26;
	h5:=h5+c;
	h4:=h4-(c shl 26);
	c:=Int64(UInt64(h8+B26) shr 26)-K26;
	h9:=h9+c;
	h8:=h8-(c shl 26);
	c:=Int64(UInt64(h9+B25) shr 25)-K25;
	h0:=h0+c*19;
	h9:=h9-(c shl 25);
	c:=Int64(UInt64(h0+B26) shr 26)-K26;
	h1:=h1+c;
	h0:=h0-(c shl 26);
	_H[0]:=Int32(h0);
	_H[1]:=Int32(h1);
	_H[2]:=Int32(h2);
	_H[3]:=Int32(h3);
	_H[4]:=Int32(h4);
	_H[5]:=Int32(h5);
	_H[6]:=Int32(h6);
	_H[7]:=Int32(h7);
	_H[8]:=Int32(h8);
	_H[9]:=Int32(h9);
end;
//----------------------------------------------------------------------------------------------------------------------
// _H = f². Половина произведений из FeMul: f_i·f_j и f_j·f_i — одно слагаемое с удвоением
procedure FeSq(var _H: TFe; const _F: TFe);
var
	f0, f1, f2, f3, f4, f5, f6, f7, f8, f9: Int64;
	f0_2, f1_2, f2_2, f3_2, f4_2, f5_2, f6_2, f7_2, f8_2: Int64;
	f6_19, f7_19, f8_19, f9_19: Int64;
	f5_38, f7_38, f9_38: Int64;
	h0, h1, h2, h3, h4, h5, h6, h7, h8, h9, c: Int64;
begin
	f0:=_F[0];
	f1:=_F[1];
	f2:=_F[2];
	f3:=_F[3];
	f4:=_F[4];
	f5:=_F[5];
	f6:=_F[6];
	f7:=_F[7];
	f8:=_F[8];
	f9:=_F[9];
	f0_2:=2*f0;
	f1_2:=2*f1;
	f2_2:=2*f2;
	f3_2:=2*f3;
	f4_2:=2*f4;
	f5_2:=2*f5;
	f6_2:=2*f6;
	f7_2:=2*f7;
	f8_2:=2*f8;
	f6_19:=19*f6;
	f7_19:=19*f7;
	f8_19:=19*f8;
	f9_19:=19*f9;
	f5_38:=38*f5;
	f7_38:=38*f7;
	f9_38:=38*f9;
	h0:=f0*f0+f1_2*f9_38+f2_2*f8_19+f3_2*f7_38+f4_2*f6_19+f5*f5_38;
	h1:=f0_2*f1+f2_2*f9_19+f3_2*f8_19+f4_2*f7_19+f5_2*f6_19;
	h2:=f0_2*f2+f1*f1_2+f3_2*f9_38+f4_2*f8_19+f5_2*f7_38+f6*f6_19;
	h3:=f0_2*f3+f1_2*f2+f4_2*f9_19+f5_2*f8_19+f6_2*f7_19;
	h4:=f0_2*f4+f1_2*f3_2+f2*f2+f5_2*f9_38+f6_2*f8_19+f7*f7_38;
	h5:=f0_2*f5+f1_2*f4+f2_2*f3+f6_2*f9_19+f7_2*f8_19;
	h6:=f0_2*f6+f1_2*f5_2+f2_2*f4+f3*f3_2+f7_2*f9_38+f8*f8_19;
	h7:=f0_2*f7+f1_2*f6+f2_2*f5+f3_2*f4+f8_2*f9_19;
	h8:=f0_2*f8+f1_2*f7_2+f2_2*f6+f3_2*f5_2+f4*f4+f9*f9_38;
	h9:=f0_2*f9+f1_2*f8+f2_2*f7+f3_2*f6+f4_2*f5;
	c:=Int64(UInt64(h0+B26) shr 26)-K26;
	h1:=h1+c;
	h0:=h0-(c shl 26);
	c:=Int64(UInt64(h4+B26) shr 26)-K26;
	h5:=h5+c;
	h4:=h4-(c shl 26);
	c:=Int64(UInt64(h1+B25) shr 25)-K25;
	h2:=h2+c;
	h1:=h1-(c shl 25);
	c:=Int64(UInt64(h5+B25) shr 25)-K25;
	h6:=h6+c;
	h5:=h5-(c shl 25);
	c:=Int64(UInt64(h2+B26) shr 26)-K26;
	h3:=h3+c;
	h2:=h2-(c shl 26);
	c:=Int64(UInt64(h6+B26) shr 26)-K26;
	h7:=h7+c;
	h6:=h6-(c shl 26);
	c:=Int64(UInt64(h3+B25) shr 25)-K25;
	h4:=h4+c;
	h3:=h3-(c shl 25);
	c:=Int64(UInt64(h7+B25) shr 25)-K25;
	h8:=h8+c;
	h7:=h7-(c shl 25);
	c:=Int64(UInt64(h4+B26) shr 26)-K26;
	h5:=h5+c;
	h4:=h4-(c shl 26);
	c:=Int64(UInt64(h8+B26) shr 26)-K26;
	h9:=h9+c;
	h8:=h8-(c shl 26);
	c:=Int64(UInt64(h9+B25) shr 25)-K25;
	h0:=h0+c*19;
	h9:=h9-(c shl 25);
	c:=Int64(UInt64(h0+B26) shr 26)-K26;
	h1:=h1+c;
	h0:=h0-(c shl 26);
	_H[0]:=Int32(h0);
	_H[1]:=Int32(h1);
	_H[2]:=Int32(h2);
	_H[3]:=Int32(h3);
	_H[4]:=Int32(h4);
	_H[5]:=Int32(h5);
	_H[6]:=Int32(h6);
	_H[7]:=Int32(h7);
	_H[8]:=Int32(h8);
	_H[9]:=Int32(h9);
end;
//----------------------------------------------------------------------------------------------------------------------
// z^(p−2) = 1/z: цепочка ref10, 254 квадрата и 11 умножений
procedure FeInvert(var _Out: TFe; const _Z: TFe);
var
	t0, t1, t2, t3: TFe;
	i: Integer;
begin
	FeSq(t0, _Z);
	FeSq(t1, t0);
	FeSq(t1, t1);
	FeMul(t1, _Z, t1);
	FeMul(t0, t0, t1);
	FeSq(t2, t0);
	FeMul(t1, t1, t2);
	FeSq(t2, t1);
	for i:=1 to 4 do FeSq(t2, t2);
	FeMul(t1, t2, t1);
	FeSq(t2, t1);
	for i:=1 to 9 do FeSq(t2, t2);
	FeMul(t2, t2, t1);
	FeSq(t3, t2);
	for i:=1 to 19 do FeSq(t3, t3);
	FeMul(t2, t3, t2);
	FeSq(t2, t2);
	for i:=1 to 9 do FeSq(t2, t2);
	FeMul(t1, t2, t1);
	FeSq(t2, t1);
	for i:=1 to 49 do FeSq(t2, t2);
	FeMul(t2, t2, t1);
	FeSq(t3, t2);
	for i:=1 to 99 do FeSq(t3, t3);
	FeMul(t2, t3, t2);
	FeSq(t2, t2);
	for i:=1 to 49 do FeSq(t2, t2);
	FeMul(t1, t2, t1);
	FeSq(t1, t1);
	for i:=1 to 4 do FeSq(t1, t1);
	FeMul(_Out, t1, t0);
end;
//----------------------------------------------------------------------------------------------------------------------
// полное приведение по модулю p (fe_tobytes из ref10) и упаковка 255 бит, младший байт первым
procedure FeToBytes(out _S: TzEdKey; const _H: TFe);
var
	h: array[0..9] of Int64;
	q, c, acc: Int64;
	i, bits, k: Integer;
begin
	for i:=0 to 9 do h[i]:=_H[i];
	// q — сколько раз p входит в h (0 или 1): по старшим разрядам с учётом 19 от переноса через 2^255
	q:=Sar(19*h[9]+(1 shl 24), 25);
	for i:=0 to 9 do q:=Sar(h[i]+q, LIMB_BITS[i]);
	h[0]:=h[0]+19*q;
	for i:=0 to 8 do
		begin
			c:=Sar(h[i], LIMB_BITS[i]);
			h[i+1]:=h[i+1]+c;
			h[i]:=h[i]-(c shl LIMB_BITS[i]);
		end;
	c:=Sar(h[9], 25);
	h[9]:=h[9]-(c shl 25);
	// разряды теперь неотрицательны и не шире своих 26/25 бит — сложить биты подряд
	acc:=0;
	bits:=0;
	k:=0;
	for i:=0 to 9 do
		begin
			acc:=acc or (h[i] shl bits);
			Inc(bits, LIMB_BITS[i]);
			while bits>=8 do
				begin
					_S[k]:=Byte(acc and $FF);
					acc:=acc shr 8;
					Dec(bits, 8);
					Inc(k);
				end;
		end;
	_S[k]:=Byte(acc);
end;
//----------------------------------------------------------------------------------------------------------------------
// только при загрузке: старший бит отбрасывается
procedure FeFromBytes(out _H: TFe; const _S: TzEdKey);
var
	i, b, bit: Integer;
	v: Int64;
begin
	for i:=0 to 9 do
		begin
			v:=0;
			for b:=LIMB_BITS[i]-1 downto 0 do
				begin
					bit:=LIMB_OFFSET[i]+b;
					v:=(v shl 1) or ((_S[bit shr 3] shr (bit and 7)) and 1);
				end;
			_H[i]:=Int32(v);
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
// к виду, в котором ref10 держит таблицу: разряды приведены, как после разбора байтов
procedure FeNormalize(var _H: TFe);
var
	s: TzEdKey;
begin
	FeToBytes(s, _H);
	FeFromBytes(_H, s);
end;
//----------------------------------------------------------------------------------------------------------------------
// ТОЧКИ КРИВОЙ (ref10)
//----------------------------------------------------------------------------------------------------------------------
procedure GeP3Zero(out _H: TGeP3);
begin
	Fe0(_H.X);
	Fe1(_H.Y);
	Fe1(_H.Z);
	Fe0(_H.T);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure GeP1P1ToP2(out _R: TGeP2; const _P: TGeP1P1);
begin
	FeMul(_R.X, _P.X, _P.T);
	FeMul(_R.Y, _P.Y, _P.Z);
	FeMul(_R.Z, _P.Z, _P.T);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure GeP1P1ToP3(out _R: TGeP3; const _P: TGeP1P1);
begin
	FeMul(_R.X, _P.X, _P.T);
	FeMul(_R.Y, _P.Y, _P.Z);
	FeMul(_R.Z, _P.Z, _P.T);
	FeMul(_R.T, _P.X, _P.Y);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure GeP2Dbl(out _R: TGeP1P1; const _P: TGeP2);
var
	t0: TFe;
begin
	FeSq(_R.X, _P.X);
	FeSq(_R.Z, _P.Y);
	FeMul2(_R.T, _P.Z, _P.Z);
	FeAdd(_R.Y, _P.X, _P.Y);
	FeSq(t0, _R.Y);
	FeAdd(_R.Y, _R.Z, _R.X);
	FeSub(_R.Z, _R.Z, _R.X);
	FeSub(_R.X, t0, _R.Y);
	FeSub(_R.T, _R.T, _R.Z);
end;
//----------------------------------------------------------------------------------------------------------------------
// у P3 первые три поля — те же X, Y, Z, что у P2: удвоение их и читает
procedure GeP3Dbl(out _R: TGeP1P1; const _P: TGeP3);
begin
	GeP2Dbl(_R, PGeP2(@_P)^);
end;
//----------------------------------------------------------------------------------------------------------------------
// _P + _Q, где _Q — точка таблицы
procedure GeMAdd(out _R: TGeP1P1; const _P: TGeP3; const _Q: TGePrecomp);
var
	t0: TFe;
begin
	FeAdd(_R.X, _P.Y, _P.X);
	FeSub(_R.Y, _P.Y, _P.X);
	FeMul(_R.Z, _R.X, _Q.YPlusX);
	FeMul(_R.Y, _R.Y, _Q.YMinusX);
	FeMul(_R.T, _Q.XY2D, _P.T);
	FeAdd(t0, _P.Z, _P.Z);
	FeSub(_R.X, _R.Z, _R.Y);
	FeAdd(_R.Y, _R.Z, _R.Y);
	FeAdd(_R.Z, t0, _R.T);
	FeSub(_R.T, t0, _R.T);
end;
//----------------------------------------------------------------------------------------------------------------------
// _P − _Q: у −Q переставлены y+x и y−x и сменён знак 2dxy — без копии точки таблицы
procedure GeMSub(out _R: TGeP1P1; const _P: TGeP3; const _Q: TGePrecomp);
var
	t0: TFe;
begin
	FeAdd(_R.X, _P.Y, _P.X);
	FeSub(_R.Y, _P.Y, _P.X);
	FeMul(_R.Z, _R.X, _Q.YMinusX);
	FeMul(_R.Y, _R.Y, _Q.YPlusX);
	FeMul(_R.T, _Q.XY2D, _P.T);
	FeAdd(t0, _P.Z, _P.Z);
	FeSub(_R.X, _R.Z, _R.Y);
	FeAdd(_R.Y, _R.Z, _R.Y);
	FeSub(_R.Z, t0, _R.T);
	FeAdd(_R.T, t0, _R.T);
end;
//----------------------------------------------------------------------------------------------------------------------
// только при загрузке: общее сложение для таблицы
procedure GeP3ToCached(out _R: TGeCached; const _P: TGeP3);
begin
	FeAdd(_R.YPlusX, _P.Y, _P.X);
	FeSub(_R.YMinusX, _P.Y, _P.X);
	_R.Z:=_P.Z;
	FeMul(_R.T2D, _P.T, FeD2);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure GeAdd(out _R: TGeP1P1; const _P: TGeP3; const _Q: TGeCached);
var
	t0: TFe;
begin
	FeAdd(_R.X, _P.Y, _P.X);
	FeSub(_R.Y, _P.Y, _P.X);
	FeMul(_R.Z, _R.X, _Q.YPlusX);
	FeMul(_R.Y, _R.Y, _Q.YMinusX);
	FeMul(_R.T, _Q.T2D, _P.T);
	FeMul(_R.X, _P.Z, _Q.Z);
	FeAdd(t0, _R.X, _R.X);
	FeSub(_R.X, _R.Z, _R.Y);
	FeAdd(_R.Y, _R.Z, _R.Y);
	FeAdd(_R.Z, t0, _R.T);
	FeSub(_R.T, t0, _R.T);
end;
//----------------------------------------------------------------------------------------------------------------------
// ТАБЛИЦА И УМНОЖЕНИЕ БАЗОВОЙ ТОЧКИ
//----------------------------------------------------------------------------------------------------------------------
procedure BuildTable;
var
	d, t, zi, x, y: TFe;
	p, q: TGeP3;
	r: TGeP1P1;
	c: TGeCached;
	i, j, k: Integer;
begin
	// d = −121665/121666 — посчитать, а не переписать
	Fe0(t);
	t[0]:=121666;
	FeInvert(t, t);
	Fe0(d);
	d[0]:=-121665;
	FeMul(d, d, t);
	FeAdd(FeD2, d, d);
	FeNormalize(FeD2);
	FeFromBytes(p.X, BASE_X);
	FeFromBytes(p.Y, BASE_Y);
	Fe1(p.Z);
	FeMul(p.T, p.X, p.Y);
	for i:=0 to 31 do
		begin
			GeP3ToCached(c, p);
			q:=p;
			for j:=0 to 7 do
				begin
					FeInvert(zi, q.Z);
					FeMul(x, q.X, zi);
					FeMul(y, q.Y, zi);
					FeAdd(BaseTable[i, j].YPlusX, y, x);
					FeSub(BaseTable[i, j].YMinusX, y, x);
					FeMul(t, x, y);
					FeMul(BaseTable[i, j].XY2D, t, FeD2);
					FeNormalize(BaseTable[i, j].YPlusX);
					FeNormalize(BaseTable[i, j].YMinusX);
					FeNormalize(BaseTable[i, j].XY2D);
					GeAdd(r, q, c);
					GeP1P1ToP3(q, r);
				end;
			// следующая строка — от 256^(i+1)·B: восемь удвоений
			for k:=1 to 8 do
				begin
					GeP3Dbl(r, p);
					GeP1P1ToP3(p, r);
				end;
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
// _H := _H + _Digit·16^(2·_Pos)·B, _Digit от −8 до 8; ноль пропускается (см. «не постоянное время» в шапке)
procedure AddDigit(var _H: TGeP3; _Pos, _Digit: Integer); inline;
var
	r: TGeP1P1;
begin
	if _Digit>0
	then
		begin
			GeMAdd(r, _H, BaseTable[_Pos, _Digit-1]);
			GeP1P1ToP3(_H, r);
		end
	else
		if _Digit<0 then
			begin
				GeMSub(r, _H, BaseTable[_Pos, -_Digit-1]);
				GeP1P1ToP3(_H, r);
			end;
end;
//----------------------------------------------------------------------------------------------------------------------
// _A·B в проективных координатах; _A — скаляр, младший байт первым, старший бит — ноль
procedure ScalarBase(var _X, _Y, _Z: TFe; const _A: TzEdKey);
var
	e: array[0..63] of Integer;
	i, carry: Integer;
	h: TGeP3;
	r: TGeP1P1;
	s: TGeP2;
begin
	for i:=0 to 31 do
		begin
			e[2*i]:=_A[i] and 15;
			e[2*i+1]:=_A[i] shr 4;
		end;
	// цифры от −8 до 8: в таблице хватает кратных 1..8, а знак — перестановка y+x и y−x
	carry:=0;
	for i:=0 to 62 do
		begin
			Inc(e[i], carry);
			carry:=(e[i]+8) shr 4;
			Dec(e[i], carry shl 4);
		end;
	Inc(e[63], carry);
	// нечётные цифры, ·16, чётные: таблица на 32 строки служит всем 64 цифрам
	GeP3Zero(h);
	i:=1;
	while i<64 do
		begin
			AddDigit(h, i shr 1, e[i]);
			Inc(i, 2);
		end;
	GeP3Dbl(r, h);
	GeP1P1ToP2(s, r);
	GeP2Dbl(r, s);
	GeP1P1ToP2(s, r);
	GeP2Dbl(r, s);
	GeP1P1ToP2(s, r);
	GeP2Dbl(r, s);
	GeP1P1ToP3(h, r);
	i:=0;
	while i<64 do
		begin
			AddDigit(h, i shr 1, e[i]);
			Inc(i, 2);
		end;
	_X:=h.X;
	_Y:=h.Y;
	_Z:=h.Z;
end;
//----------------------------------------------------------------------------------------------------------------------
// скаляр из seed, как ed25519.NewKeyFromSeed: первые 32 байта SHA-512 с обрезкой битов
procedure SecretScalar(out _A: TzEdKey; const _Seed: TzEdKey);
var
	dg: TzEdDigest;
begin
	zEdSha512(_Seed, dg);
	Move(dg, _A, SizeOf(_A));
	_A[0]:=_A[0] and 248;
	_A[31]:=(_A[31] and 127) or 64;
end;
//----------------------------------------------------------------------------------------------------------------------
// y с битом знака x в старшем бите — запись открытого ключа Ed25519
procedure Encode(out _Public: TzEdKey; const _X, _Y, _ZInv: TFe);
var
	x, y: TFe;
	sx: TzEdKey;
begin
	FeMul(x, _X, _ZInv);
	FeMul(y, _Y, _ZInv);
	FeToBytes(_Public, y);
	FeToBytes(sx, x);
	_Public[31]:=_Public[31] xor ((sx[0] and 1) shl 7);
end;
//----------------------------------------------------------------------------------------------------------------------
// НАРУЖУ
//----------------------------------------------------------------------------------------------------------------------
procedure zEdPublic(const _Seed: TzEdKey; out _Public: TzEdKey);
var
	a: TzEdKey;
	x, y, z, zi: TFe;
begin
	SecretScalar(a, _Seed);
	ScalarBase(x, y, z, a);
	FeInvert(zi, z);
	Encode(_Public, x, y, zi);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure zEdPublicBatch(const _Seeds: array of TzEdKey; var _Publics: array of TzEdKey);
var
	xs, ys, zs, acc: array[0..BATCH_CHUNK-1] of TFe;
	a: TzEdKey;
	inv, zi: TFe;
	base, n, k: Integer;
begin
	Assert(Length(_Publics)>=Length(_Seeds));
	base:=0;
	while base<Length(_Seeds) do
		begin
			n:=Length(_Seeds)-base;
			if n>BATCH_CHUNK then n:=BATCH_CHUNK;
			// сначала все точки куска, потом запись: _Seeds и _Publics могут быть одним массивом
			for k:=0 to n-1 do
				begin
					SecretScalar(a, _Seeds[base+k]);
					ScalarBase(xs[k], ys[k], zs[k], a);
				end;
			// приём Монтгомери: acc[k] = z0·…·zk, одно обращение, назад — каждое 1/zk двумя умножениями
			acc[0]:=zs[0];
			for k:=1 to n-1 do FeMul(acc[k], acc[k-1], zs[k]);
			FeInvert(inv, acc[n-1]);
			for k:=n-1 downto 1 do
				begin
					FeMul(zi, inv, acc[k-1]);
					FeMul(inv, inv, zs[k]);
					Encode(_Publics[base+k], xs[k], ys[k], zi);
				end;
			Encode(_Publics[base], xs[0], ys[0], inv);
			Inc(base, n);
		end;
	FillChar(a, SizeOf(a), 0);
end;
//----------------------------------------------------------------------------------------------------------------------
initialization
	BuildTable;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
