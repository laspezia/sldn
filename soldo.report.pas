//----------------------------------------------------------------------------------------------------------------------
// soldo.report — что нашёл прогон: сколько раз, где в первый и в последний
//----------------------------------------------------------------------------------------------------------------------
// Одна ошибка в правилах даёт миллионы одинаковых жалоб. Поэтому первые несколько каждого вида показывают сразу, остальные считают.
//----------------------------------------------------------------------------------------------------------------------
unit soldo.report;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils,
	System.Generics.Collections;
//----------------------------------------------------------------------------------------------------------------------
type
	TzFindingKind = (
		fkBroken,                      // правило нарушено
		fkNoted                        // правила разрешают, но знать полезно
	);
	TzReport = class
	private const
		SHOWN = 5;
	private type
		TEntry = record
			Text: string;
			Kind: TzFindingKind;
			Count: UInt64;
			First, Last: UInt32;
		end;
	private
		FEntries: TList<TEntry>;
		FOnFound: TProc<string>;
	public
		constructor Create(const _OnFound: TProc<string>);
		destructor Destroy; override;
		procedure Add(_Height: UInt32; _Kind: TzFindingKind; const _Text: string; const _Detail: string = '');
		function BrokenCount: UInt64;
		function NotedCount: UInt64;
		function ToLines: TArray<string>;
	end;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
const
	MARKS: array[TzFindingKind] of string = ('BROKEN', 'noted');
//----------------------------------------------------------------------------------------------------------------------
constructor TzReport.Create(const _OnFound: TProc<string>);
begin
	inherited Create;
	FEntries:=TList<TEntry>.Create;
	FOnFound:=_OnFound;
end;
//----------------------------------------------------------------------------------------------------------------------
destructor TzReport.Destroy;
begin
	FEntries.Free;
	inherited;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzReport.Add(_Height: UInt32; _Kind: TzFindingKind; const _Text, _Detail: string);
var
	i: Integer;
	entry: TEntry;
	line: string;
begin
	i:=FEntries.Count-1;
	while (i>=0) and (FEntries[i].Text<>_Text) do Dec(i);
	if i<0
	then
		begin
			entry:=Default(TEntry);
			entry.Text:=_Text;
			entry.Kind:=_Kind;
			entry.First:=_Height;
			i:=FEntries.Add(entry);
		end;
	entry:=FEntries[i];
	Inc(entry.Count);
	entry.Last:=_Height;
	FEntries[i]:=entry;
	if (entry.Count>SHOWN) or not Assigned(FOnFound) then Exit;
	line:=Format('%s at block %u: %s', [MARKS[_Kind], _Height, _Text]);
	if _Detail<>'' then line:=line+' ('+_Detail+')';
	FOnFound(line);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzReport.BrokenCount: UInt64;
var
	entry: TEntry;
begin
	Result:=0;
	for entry in FEntries do
		if entry.Kind=fkBroken then Inc(Result, entry.Count);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzReport.NotedCount: UInt64;
var
	entry: TEntry;
begin
	Result:=0;
	for entry in FEntries do
		if entry.Kind=fkNoted then Inc(Result, entry.Count);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzReport.ToLines: TArray<string>;
var
	entry: TEntry;
begin
	Result:=nil;
	for entry in FEntries do
		Result:=Result+[Format('%s: %s, %u times, blocks %u .. %u', [MARKS[entry.Kind], entry.Text, entry.Count, entry.First, entry.Last])];
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
