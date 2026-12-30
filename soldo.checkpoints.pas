//----------------------------------------------------------------------------------------------------------------------
// soldo.checkpoints — контрольные точки: блоки, хеш которых узел знает заранее
//----------------------------------------------------------------------------------------------------------------------
// Правило «верна та ветка, где больше работы» защищает, только пока у честных больше мощности. У маленькой сети её мало, и чужой с сильными
// машинами мог бы переписать прошлое. Поэтому хеши некоторых блоков записаны прямо в программу: цепочка, где на этой высоте стоит другой блок,
// не наша, сколько бы работы за ней ни было. Всё, что ниже, закрыто вместе с ним: каждый блок держит хеш предыдущего.
//
// Точки можно добавить, не меняя программы: файл checkpoints.txt, в каждой строке высота и хеш. Его делает C++-узел командой checkpoints. Файл с
// ошибкой или в споре с известными точками — отказ работать: молча выбрать одну из двух правд нельзя.
//
// Второе применение — скорость: ниже последней точки подписи и работу можно не проверять, хеш уже сказал, что это те самые блоки.
//----------------------------------------------------------------------------------------------------------------------
unit soldo.checkpoints;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils,
	soldo.hash;
//----------------------------------------------------------------------------------------------------------------------
type
	TzCheckpoint = record
		Height: UInt32;
		Hash: TzHash;
	end;
//----------------------------------------------------------------------------------------------------------------------
// по возрастанию высоты
function AllCheckpoints: TArray<TzCheckpoint>;
// Высота последней точки; −1 — точек нет вовсе
function LastCheckpoint: Int64;
// Последняя точка не выше этой высоты; нет такой — ноль
function CheckpointBelow(_Height: UInt32): UInt32;
function HasCheckpoint(_Height: UInt32): Boolean;
// Добавить точки из файла. Возвращает, сколько новых
function LoadCheckpoints(const _FileName: string): Integer;
// Записать все точки, какие знаем, и новые из этой цепочки: каждая пятитысячная высота, над которой уже есть тысяча блоков. Возвращает, сколько в файле.
// Вид файла — тот же, что у C++-узла, и файлы одного годятся другому
function SaveCheckpoints(const _FileName: string; _Count: UInt32; const _HashAt: TFunc<UInt32, TzHash>): Integer;
// В пробной сети своя цепочка, и точки настоящей ей чужие
procedure ForgetCheckpoints;
// False — на этой высоте есть точка, и хеш в ней другой
function IsCheckpointRight(_Height: UInt32; const _Hash: TzHash): Boolean;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
uses
	System.Classes,
	System.IOUtils,
	System.Generics.Collections,
	System.Generics.Defaults,
	soldo.checkpoints.data;
//----------------------------------------------------------------------------------------------------------------------
var
	Points: TArray<TzCheckpoint>;
//----------------------------------------------------------------------------------------------------------------------
procedure Load;
var
	i: Integer;
begin
	SetLength(Points, Length(CHECKPOINTS));
	for i:=0 to High(Points) do
		begin
			Points[i].Height:=CHECKPOINTS[i].Height;
			Points[i].Hash:=TzHash.FromHex(CHECKPOINTS[i].Hash);
			// ищем делением пополам, а оно верно только по порядку
			Assert((i=0) or (Points[i].Height>Points[i-1].Height), 'Checkpoints are out of order');
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
function AllCheckpoints: TArray<TzCheckpoint>;
begin
	Result:=Points;
end;
//----------------------------------------------------------------------------------------------------------------------
function LastCheckpoint: Int64;
begin
	if Points=nil then Result:=-1 else Result:=Points[High(Points)].Height;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure ForgetCheckpoints;
begin
	Points:=nil;
end;
//----------------------------------------------------------------------------------------------------------------------
// Номер последней точки не выше _Height; −1 — такой нет
function PlaceBelow(_Height: UInt32): Integer;
var
	low, high, middle: Integer;
begin
	low:=0;
	high:=Length(Points)-1;
	while low<=high do
		begin
			middle:=(low+high) div 2;
			if Points[middle].Height<=_Height then low:=middle+1 else high:=middle-1;
		end;
	Result:=high;
end;
//----------------------------------------------------------------------------------------------------------------------
function CheckpointBelow(_Height: UInt32): UInt32;
var
	i: Integer;
begin
	i:=PlaceBelow(_Height);
	if i<0 then Result:=0 else Result:=Points[i].Height;
end;
//----------------------------------------------------------------------------------------------------------------------
function HasCheckpoint(_Height: UInt32): Boolean;
begin
	Result:=(PlaceBelow(_Height)>=0) and (CheckpointBelow(_Height)=_Height);
end;
//----------------------------------------------------------------------------------------------------------------------
function IsCheckpointRight(_Height: UInt32; const _Hash: TzHash): Boolean;
var
	i: Integer;
begin
	i:=PlaceBelow(_Height);
	Result:=(i<0) or (Points[i].Height<>_Height) or (Points[i].Hash=_Hash);
end;
//----------------------------------------------------------------------------------------------------------------------
function LoadCheckpoints(const _FileName: string): Integer;
var
	line, text: string;
	words: TArray<string>;
	number: Integer;
	height: Int64;
	point: TzCheckpoint;
	fresh: TArray<TzCheckpoint>;
begin
	fresh:=Copy(Points);
	Result:=0;
	number:=0;
	for line in TFile.ReadAllLines(_FileName) do
		begin
			Inc(number);
			text:=line;
			// после решётки — пояснение
			if text.Contains('#') then text:=text.Substring(0, text.IndexOf('#'));
			words:=text.Split([' ', #9], TStringSplitOptions.ExcludeEmpty);
			if words=nil then Continue;
			if (Length(words)<>2) or not TryStrToInt64(words[0], height) or (height<1) or (height>High(UInt32))
				or not TzHash.TryFromHex(words[1], point.Hash)
			then
				raise Exception.CreateFmt('%s, line %d: not a height and a hash', [_FileName, number]);
			point.Height:=UInt32(height);
			if HasCheckpoint(point.Height)
			then
				begin
					if not IsCheckpointRight(point.Height, point.Hash)
					then
						raise Exception.CreateFmt('%s, line %d: another block is known at the height %d', [_FileName, number, height]);
					Continue;
				end;
			fresh:=fresh+[point];
			Inc(Result);
		end;
	TArray.Sort<TzCheckpoint>(fresh, TComparer<TzCheckpoint>.Construct(
		function(const _A, _B: TzCheckpoint): Integer
		begin
			Result:=Ord(_A.Height>_B.Height)-Ord(_A.Height<_B.Height);
		end));
	for number:=1 to High(fresh) do
		if fresh[number].Height=fresh[number-1].Height
		then
			raise Exception.CreateFmt('%s: the height %d is named twice', [_FileName, fresh[number].Height]);
	Points:=fresh;
end;
//----------------------------------------------------------------------------------------------------------------------
function SaveCheckpoints(const _FileName: string; _Count: UInt32; const _HashAt: TFunc<UInt32, TzHash>): Integer;
const
	STEP = 5000;
	DEPTH = 1000;
var
	lines: TStringList;
	point: TzCheckpoint;
	height: UInt64;
begin
	lines:=TStringList.Create;
	try
		lines.Add('# Blocks of the Soldo chain that are known to be right: height and hash.');
		lines.Add('# The file lies in the folder of the node and is read when it starts. Take it only from somebody you trust.');
		for point in Points do lines.Add(UIntToStr(point.Height)+' '+point.Hash.ToHex);
		height:=0;
		if Points<>nil then height:=Points[High(Points)].Height;
		height:=(height div STEP+1)*STEP;
		while height+DEPTH<_Count do
			begin
				lines.Add(UIntToStr(height)+' '+_HashAt(UInt32(height)).ToHex);
				Inc(height, STEP);
			end;
		Result:=lines.Count-2;
		lines.SaveToFile(_FileName+'.new');
		if TFile.Exists(_FileName) then TFile.Delete(_FileName);
		TFile.Move(_FileName+'.new', _FileName);
	finally
		lines.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
initialization
	Load;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
