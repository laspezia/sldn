//----------------------------------------------------------------------------------------------------------------------
// sldn.screen — окно: тон строки становится цветом
//----------------------------------------------------------------------------------------------------------------------
// Тонам (soldo.tone) здесь назначены цвета, больше о цветах не знает никто. Вывод могли направить в файл или другой программе; тогда это просто текст, без единого лишнего знака.
//
// Цвет у окна один на всех, поэтому писать сюда может только кто-то один за раз: замок держит тот, кто зовёт.
//----------------------------------------------------------------------------------------------------------------------
unit sldn.screen;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	soldo.tone;
//----------------------------------------------------------------------------------------------------------------------
// Напечатать, меняя цвета. Перевод строки — в самом тексте
procedure ScreenWrite(const _Text: string);
// Стереть строку, в которой стоит курсор, и вернуться к её началу
procedure ScreenClearLine;
// Строка о происходящем, как она выглядит в окне: время, тема, текст
function ScreenLine(const _Time, _Line: string): string;
// Таблица «название — значение», как её делает soldo.show: названия одним цветом, значения другим
function ScreenTable(const _Text: string; _Width: Integer = 14; _Value: TzTone = tnValue): string;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
uses
	Winapi.Windows,
	System.SysUtils;
//----------------------------------------------------------------------------------------------------------------------
const
	TOPIC_WIDTH = 8;
	BRIGHT = FOREGROUND_INTENSITY;
	// Фон остаётся тот, что был у окна; у обычного тона не меняется и сам цвет
	COLOURS: array[TzTone] of Word = (
		0,
		FOREGROUND_RED or FOREGROUND_GREEN or FOREGROUND_BLUE or BRIGHT,       // белый
		FOREGROUND_GREEN or BRIGHT,
		BRIGHT,                                                                // тёмно-серый
		FOREGROUND_RED or FOREGROUND_GREEN or BRIGHT,                          // жёлтый
		FOREGROUND_RED or BRIGHT,
		FOREGROUND_RED or FOREGROUND_GREEN,                                    // хаки, как у sldd
		FOREGROUND_GREEN or FOREGROUND_BLUE or BRIGHT                          // голубой
	);
//----------------------------------------------------------------------------------------------------------------------
var
	Window: THandle;
	Usual: Word;                           // каким окно было до нас
	IsWindow: Boolean;
//----------------------------------------------------------------------------------------------------------------------
procedure Paint(_Tone: TzTone);
begin
	if not IsWindow then Exit;
	Flush(Output);                         // написанное раньше — прежним цветом
	if _Tone=tnPlain then SetConsoleTextAttribute(Window, Usual) else SetConsoleTextAttribute(Window, Usual and $F0 or COLOURS[_Tone]);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure ScreenWrite(const _Text: string);
var
	at: Integer;
	tone: TzTone;
	part: string;
begin
	at:=1;
	tone:=tnPlain;
	while NextToned(_Text, at, tone, part) do
		begin
			Paint(tone);
			Write(part);
		end;
	Paint(tnPlain);
	Flush(Output);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure ScreenClearLine;
var
	info: TConsoleScreenBufferInfo;
	done: DWORD;
begin
	Write(#13);
	Flush(Output);
	if not IsWindow or not GetConsoleScreenBufferInfo(Window, info) then Exit;
	FillConsoleOutputCharacter(Window, ' ', info.dwSize.X, info.dwCursorPosition, done);
end;
//----------------------------------------------------------------------------------------------------------------------
function ScreenLine(const _Time, _Line: string): string;
var
	tone: TzTone;
	topic, text: string;
begin
	ReadTold(_Line, tone, topic, text);
	Result:='  ';
	if _Time<>'' then Result:=Result+Toned(tnQuiet, _Time)+'  ';
	if topic<>'' then Result:=Result+Toned(tnLabel, topic.PadRight(TOPIC_WIDTH));
	Result:=Result+Toned(tone, text);
end;
//----------------------------------------------------------------------------------------------------------------------
function ScreenTable(const _Text: string; _Width: Integer; _Value: TzTone): string;
var
	line: string;
	lines: TArray<string>;
	i: Integer;
begin
	lines:=_Text.Split([#13#10]);
	for i:=0 to High(lines) do
		begin
			line:=lines[i];
			if line='' then Continue;
			// без отступа — заголовок; с отступом в два знака и не длиннее отведённого — название
			if line[1]<>' ' then lines[i]:=Toned(tnStep, line)
			else if (Length(line)>_Width+2) and (line[2]=' ') and (line[3]<>' ') and (line[_Width+2]=' ')
			then
				lines[i]:=Toned(tnLabel, Copy(line, 1, _Width+2))+Toned(_Value, Copy(line, _Width+3));
		end;
	Result:=string.Join(#13#10, lines);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure Look;
var
	mode: DWORD;
	info: TConsoleScreenBufferInfo;
begin
	Window:=GetStdHandle(STD_OUTPUT_HANDLE);
	IsWindow:=GetConsoleMode(Window, mode) and GetConsoleScreenBufferInfo(Window, info);
	if IsWindow then Usual:=info.wAttributes;
end;
//----------------------------------------------------------------------------------------------------------------------
initialization
	Look;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
