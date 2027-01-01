//----------------------------------------------------------------------------------------------------------------------
// sldn.screen — окно: тон строки становится цветом
//----------------------------------------------------------------------------------------------------------------------
// Тонам (soldo.tone) здесь назначены цвета, больше о цветах не знает никто. Вывод могли направить в файл или другой программе; тогда это просто текст, без единого лишнего знака.
//
// Главные цвета — те же, что у sldd: шаг голубым, удача зелёным, неудача красным, свой блок фиолетовым, чужая ветка синим. Жёлтый только для того, на что стоит взглянуть, и больше ни для чего.
// Темам шестнадцати цветов окна не хватило бы, поэтому у них цвета из большой палитры, приглушённые: тему должно быть видно, но спорить с самой строкой ей незачем.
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
		FOREGROUND_GREEN or FOREGROUND_BLUE,                                   // голубой
		FOREGROUND_GREEN or BRIGHT,
		BRIGHT,                                                                // тёмно-серый
		FOREGROUND_RED or FOREGROUND_GREEN or BRIGHT,                          // жёлтый
		FOREGROUND_RED or BRIGHT,
		FOREGROUND_RED or FOREGROUND_BLUE or BRIGHT,                           // фиолетовый
		FOREGROUND_BLUE or BRIGHT,                                             // синий
		0,                                                                     // см. TOPICS
		0,
		FOREGROUND_GREEN or FOREGROUND_BLUE or BRIGHT,                         // бирюзовый
		FOREGROUND_GREEN or FOREGROUND_BLUE or BRIGHT,
		FOREGROUND_GREEN or BRIGHT
	);
	// Номера из палитры на 256 цветов. Без красного: он пугает, и без жёлтого
	TOPICS: array[0..7] of record
		Name: string;
		Colour: Byte;
	end = (
		(Name: 'node'; Colour: 250),                                           // светло-серый
		(Name: 'chain'; Colour: 108),                                          // серо-зелёный
		(Name: 'net'; Colour: 67),                                             // стальной
		(Name: 'sync'; Colour: 73),                                            // бирюзовый
		(Name: 'peer'; Colour: 103),                                           // серо-синий
		(Name: 'block'; Colour: 152),                                          // бледно-голубой
		(Name: 'wallet'; Colour: 139),                                         // сиреневый
		(Name: 'mine'; Colour: 133)                                            // фиолетовый
	);
//----------------------------------------------------------------------------------------------------------------------
var
	Window: THandle;
	Usual: Word;                           // каким окно было до нас
	IsWindow: Boolean;
	HasPalette: Boolean;                   // окно понимает большую палитру: Windows 10 и новее
//----------------------------------------------------------------------------------------------------------------------
procedure Paint(_Tone: TzTone; const _Part: string = '');
var
	i: Integer;
begin
	if not IsWindow then Exit;
	Flush(Output);                         // написанное раньше — прежним цветом
	if COLOURS[_Tone]=0 then SetConsoleTextAttribute(Window, Usual) else SetConsoleTextAttribute(Window, Usual and $F0 or COLOURS[_Tone]);
	if (_Tone<>tnTopic) or not HasPalette then Exit;
	for i:=0 to High(TOPICS) do
		if TOPICS[i].Name=_Part.Trim then Write(#27'[38;5;', TOPICS[i].Colour, 'm');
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
			Paint(tone, part);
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
	if topic<>'' then Result:=Result+Toned(tnTopic, topic.PadRight(TOPIC_WIDTH));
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
	if not IsWindow then Exit;
	Usual:=info.wAttributes;
	HasPalette:=SetConsoleMode(Window, mode or ENABLE_VIRTUAL_TERMINAL_PROCESSING);
end;
//----------------------------------------------------------------------------------------------------------------------
initialization
	Look;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
