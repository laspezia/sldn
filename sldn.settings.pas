//----------------------------------------------------------------------------------------------------------------------
// sldn.settings — файл настроек: где лежит цепочка, на каких портах слушать, с кем соединяться
//----------------------------------------------------------------------------------------------------------------------
// Файл обычный, ini. Без указаний это INI\sldn.ini рядом с программой, а другой называют ключом:
//
//	sldn --config-file D:\sld2\sldn.ini run
//
// Так одна программа держит на одном компьютере несколько узлов: у каждого свой файл, а в нём своя папка и свои порты.
//
// Нет файла — программа пишет его сама, со всеми настройками и пояснениями, и каждая в нём закомментирована: пока её не тронули, действует обычное. Но если рядом с программой лежит
// sldd.conf, здесь уже работал C++-узел, и готовый файл получает его значения (sldn.conf). Для файла, названного ключом, sldd.conf ищут рядом с ним самим: иначе второй узел на том же
// компьютере получил бы папку и порты первого. Файл, который уже есть, программа не меняет никогда.
//
// Всё, что она умеет прочесть, перечислено в KEYS: отсюда и готовый файл, и придирка к незнакомому имени. Опечатка в имени иначе прошла бы молча, а узел слушал бы не там, где думает
// хозяин.
//----------------------------------------------------------------------------------------------------------------------
unit sldn.settings;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils,
	System.IniFiles,
	sldn.conf,
	soldo.peers;
//----------------------------------------------------------------------------------------------------------------------
type
	TzSettings = class
	public const
		OPTION = '--config-file';
		CHAIN = 'chain';                   // папка C++-узла, только чтение
		NODE = 'node';                     // своя
		NET = 'net';                       // какая сеть и с кем соединяться
		RPC = 'rpc';                       // ответы кошелькам
		MINE = 'mine';
		SERVICE = 'service';
		LOG = 'log';
	private type
		TKey = record
			Section, Name, Sample, Help: string;
		end;
	private const
		KEYS: array[0..18] of TKey = (
			(Section: NODE; Name: 'folder'; Sample: 'D:\Soldo\node1';
				Help: 'Where this node keeps its chain: a folder of its own, empty at first. Two nodes cannot share it.|'+
				'The whole chain takes about 20 GB, and with the blocks of sldd, see [chain], about 4'),
			(Section: CHAIN; Name: 'folder'; Sample: 'D:\Soldo\sldd';
				Help: 'The folder of sldd, the one with chain.data. A new node takes the blocks from it, not from the network, and does not write them for the second time.|'+
				'It is only read, sldd may work meanwhile, and several nodes may use one. A node that has begun with it needs it for ever'),
			(Section: NET; Name: 'listen'; Sample: '33711';
				Help: 'The port for other nodes: a number, or an address with a port. Several are divided by commas. Empty: nobody can come to this node.|'+
				'Every node on one computer needs a port of its own'),
			(Section: NET; Name: 'friends'; Sample: '127.0.0.1:33721, [::1]:33731, node.example:33711';
				Help: 'Nodes to connect to at once, by address or by name'),
			(Section: NET; Name: 'only'; Sample: '127.0.0.1:33721';
				Help: 'Call these nodes and nobody else. Others can still come by themselves, unless listen is empty'),
			(Section: NET; Name: 'seeds'; Sample: 'node.example:33711';
				Help: 'Nodes to ask about the others when there is nobody else to call. The program knows some itself'),
			(Section: NET; Name: 'outside'; Sample: '33711';
				Help: 'The port that is open on the router, if it is not the one in listen'),
			(Section: NET; Name: 'hide'; Sample: '1';
				Help: 'Do not tell other nodes how to reach this one'),
			(Section: NET; Name: 'nofirewall'; Sample: '1';
				Help: 'Do not open the port in the Windows firewall, and the port for wallets if other computers may come to it'),
			(Section: NET; Name: 'testnet'; Sample: '1';
				Help: 'The test network: a chain of its own and rules of its own. It needs another folder in [node]'),
			(Section: RPC; Name: 'listen'; Sample: '33712';
				Help: 'The port for wallets: a number, or an address with a port. Empty: wallets are not answered.|Every node on one computer needs a port of its own'),
			(Section: RPC; Name: 'user'; Sample: 'name';
				Help: 'Ask wallets for a name and a password'),
			(Section: RPC; Name: 'password'; Sample: 'password'; Help: ''),
			(Section: RPC; Name: 'origin'; Sample: 'https://explorer.example';
				Help: 'The site whose pages may ask this node from a browser, * for any'),
			(Section: RPC; Name: 'public'; Sample: '1';
				Help: 'The node is open to other people''s wallets: they can neither mine with it nor stop it'),
			(Section: MINE; Name: 'address'; Sample: 'an address of Soldo';
				Help: 'Mine for this address as soon as the network is on'),
			(Section: MINE; Name: 'threads'; Sample: '1';
				Help: 'How many threads mine'),
			(Section: SERVICE; Name: 'name'; Sample: 'sldn2';
				Help: 'The name of the Windows service, sldn if nothing is said. Every node that is a service needs a name of its own'),
			(Section: LOG; Name: 'days'; Sample: '30';
				Help: 'How many days the journal is kept, 0 is for ever. It is in the folder of the node, a file for each day'));
	private
		FFileName: string;
		FIsNew: Boolean;
		FConf: string;
		FLeft: TArray<string>;
		FIni: TMemIniFile;
		procedure Make(const _Conf: string);
		class function ReadText(const _FileName: string): string; static;
	public
		// _FileName пуст — обычное место. Файла нет — создать
		constructor Create(const _FileName: string);
		destructor Destroy; override;
		// Пусто — не сказано
		function Text(const _Section, _Name: string): string;
		function Flag(const _Section, _Name: string): Boolean;
		// Адреса через запятую или пробел. Одно число — порт на этой машине
		// _IsEverywhere — одно число значит порт на всех адресах машины
		function Addresses(const _Section, _Name: string; _IsEverywhere: Boolean = False): TArray<TzPeerAddress>;
		// Узлы, названные адресом, — в _Addresses, именем — в ответ
		function Places(const _Section, _Name: string; out _Addresses: TArray<TzPeerAddress>): TArray<string>;
		// Имена, которых программа не знает, как «[net] lisen»
		function Unknown: TArray<string>;
		property FileName: string read FFileName;
		// Файла не было, и программа его только что написала
		property IsNew: Boolean read FIsNew;
		// sldd.conf, из которого она при этом взяла значения, и имена, которые оттуда не взяты
		property Conf: string read FConf;
		property Left: TArray<string> read FLeft;
		// _Conf — чем заполнить, nil — ничем
		class function Template(_Conf: TzConf = nil): string; static;
		// Вынуть имя файла из слов командной строки
		class function TakeFileName(var _Words: TArray<string>): string; static;
	end;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
uses
	Winapi.Windows,
	System.Classes,
	System.IOUtils,
	sldn.names;
//----------------------------------------------------------------------------------------------------------------------
resourcestring
	S_TOP =
		'; Settings of sldn, a node of Soldo. Remove the ; to change something, start the node again after that.'#13#10+
		'; Several nodes on one computer: a file like this for each, with a folder, ports and a service name of its own, then'#13#10+
		';   sldn --config-file D:\Soldo\node2.ini run'#13#10;
	S_FROM_CONF =
		'; The values that are set have been taken from %s, it is not read any more'#13#10;
	S_LEFT = '; Not taken: %s'#13#10;
	S_WRONG_ADDRESS = 'Expected a port or an address with a port in %s: [%s] %s=, not %s';
	S_WRONG_PLACE = 'Expected an address or a name of a node with a port in %s: [%s] %s=, not %s';
	S_NO_FILE_NAME = 'Name a file after '+TzSettings.OPTION;
//----------------------------------------------------------------------------------------------------------------------
constructor TzSettings.Create(const _FileName: string);
var
	lines: TStringList;
	folder: string;
begin
	inherited Create;
	folder:=ExtractFilePath(ParamStr(0));
	if _FileName=''
	then
		FFileName:=TPath.ChangeExtension(TPath.Combine(TPath.Combine(folder, 'INI'), ExtractFileName(ParamStr(0))), '.ini')
	else
		begin
			FFileName:=TPath.GetFullPath(_FileName);
			folder:=ExtractFilePath(FFileName);
		end;
	if not TFile.Exists(FFileName) then Make(TPath.Combine(folder, CONF_NAME));
	FIni:=TMemIniFile.Create('');
	lines:=TStringList.Create;
	try
		lines.Text:=ReadText(FFileName);
		FIni.SetStrings(lines);
	finally
		lines.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// _Conf — где лежал бы sldd.conf; нет его — значений не будет
procedure TzSettings.Make(const _Conf: string);
var
	conf_: TzConf;
	text: string;
	plain: TEncoding;
begin
	conf_:=nil;
	// без метки в начале: её не ждут старые редакторы, а ReadText узнаёт UTF-8 и так
	plain:=TUTF8Encoding.Create(False);
	try
		if TFile.Exists(_Conf)
		then
			begin
				conf_:=TzConf.Create(ReadText(_Conf));
				FConf:=_Conf;
				FLeft:=conf_.Left;
			end;
		text:=Template(conf_);
		if FConf<>''
		then
			begin
				if FLeft<>nil then text:=Format(S_LEFT, [string.Join(', ', FLeft)])+text;
				text:=Format(S_FROM_CONF, [FConf])+text;
			end;
		TDirectory.CreateDirectory(ExtractFilePath(FFileName));
		TFile.WriteAllText(FFileName, text, plain);
		FIsNew:=True;
	finally
		plain.Free;
		conf_.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
// Блокнот сохраняет по-разному, а в пути к папке бывают и русские буквы. Не похоже на UTF-8 — значит, в кодировке Windows
class function TzSettings.ReadText(const _FileName: string): string;
var
	data: TBytes;
	utf8: TEncoding;
begin
	data:=TFile.ReadAllBytes(_FileName);
	utf8:=TUTF8Encoding.Create(CP_UTF8, MB_ERR_INVALID_CHARS, 0);
	try
		try
			Result:=utf8.GetString(data);
		except
			on EEncodingError do Result:=TEncoding.ANSI.GetString(data);
		end;
	finally
		utf8.Free;
	end;
	if Result.StartsWith(#$FEFF) then Delete(Result, 1, 1);
end;
//----------------------------------------------------------------------------------------------------------------------
destructor TzSettings.Destroy;
begin
	FIni.Free;
	inherited;
end;
//----------------------------------------------------------------------------------------------------------------------
class function TzSettings.Template(_Conf: TzConf): string;
var
	i: Integer;
	line, value: string;
begin
	Result:=S_TOP;
	for i:=0 to High(KEYS) do
		begin
			if (i=0) or (KEYS[i].Section<>KEYS[i-1].Section) then Result:=Result+#13#10'['+KEYS[i].Section+']'#13#10;
			for line in KEYS[i].Help.Split(['|']) do Result:=Result+'; '+line+#13#10;
			value:='';
			if _Conf<>nil then value:=_Conf.Value(KEYS[i].Section, KEYS[i].Name);
			if value<>'' then Result:=Result+KEYS[i].Name+' = '+value+#13#10 else Result:=Result+';'+KEYS[i].Name+' = '+KEYS[i].Sample+#13#10;
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzSettings.Text(const _Section, _Name: string): string;
begin
	Result:=FIni.ReadString(_Section, _Name, '').Trim;
	// путь с пробелами по привычке берут в кавычки
	if (Length(Result)>=2) and (Result[1]='"') and (Result[Length(Result)]='"') then Result:=Copy(Result, 2, Length(Result)-2);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzSettings.Flag(const _Section, _Name: string): Boolean;
begin
	Result:=(Text(_Section, _Name)='1') or SameText(Text(_Section, _Name), 'true');
end;
//----------------------------------------------------------------------------------------------------------------------
function TzSettings.Addresses(const _Section, _Name: string; _IsEverywhere: Boolean): TArray<TzPeerAddress>;
var
	word_: string;
	port: Integer;
	address: TzPeerAddress;
	place: string;
begin
	Result:=nil;
	for word_ in Text(_Section, _Name).Split([' ', ',', ';', #9], TStringSplitOptions.ExcludeEmpty) do
		begin
			place:=word_;
			if TryStrToInt(word_, port)
			then
				begin
					place:='127.0.0.1:'+word_;
					if _IsEverywhere and TzPeerAddress.TryParse('0.0.0.0:'+word_, address)
					then
						begin
							Result:=Result+[address];
							place:='[::]:'+word_;
						end;
				end;
			if not TzPeerAddress.TryParse(place, address) then raise Exception.CreateFmt(S_WRONG_ADDRESS, [FFileName, _Section, _Name, word_]);
			Result:=Result+[address];
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzSettings.Places(const _Section, _Name: string; out _Addresses: TArray<TzPeerAddress>): TArray<string>;
var
	word_: string;
	address: TzPeerAddress;
begin
	Result:=nil;
	_Addresses:=nil;
	for word_ in Text(_Section, _Name).Split([' ', ',', ';', #9], TStringSplitOptions.ExcludeEmpty) do
		if TzPeerAddress.TryParse(word_, address) then _Addresses:=_Addresses+[address]
		else if IsPlace(word_) then Result:=Result+[word_]
		else raise Exception.CreateFmt(S_WRONG_PLACE, [FFileName, _Section, _Name, word_]);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzSettings.Unknown: TArray<string>;
var
	sections, names: TStringList;
	section, name: string;
	i: Integer;
	isKnown: Boolean;
begin
	Result:=nil;
	sections:=TStringList.Create;
	names:=TStringList.Create;
	try
		FIni.ReadSections(sections);
		for section in sections do
			begin
				FIni.ReadSection(section, names);
				for name in names do
					begin
						if name.StartsWith('#') then Continue;   // закомментировано на манер sldd.conf
						isKnown:=False;
						for i:=0 to High(KEYS) do isKnown:=isKnown or SameText(KEYS[i].Section, section) and SameText(KEYS[i].Name, name);
						if not isKnown then Result:=Result+[Format('[%s] %s', [section, name])];
					end;
			end;
	finally
		names.Free;
		sections.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
class function TzSettings.TakeFileName(var _Words: TArray<string>): string;
var
	i: Integer;
begin
	Result:='';
	for i:=0 to High(_Words) do
		begin
			if _Words[i].StartsWith(OPTION+'=', True)
			then
				begin
					Result:=_Words[i].Substring(Length(OPTION)+1);
					Delete(_Words, i, 1);
				end
			else if SameText(_Words[i], OPTION)
			then
				begin
					if i<High(_Words) then Result:=_Words[i+1];
					Delete(_Words, i, 2);
				end
			else Continue;
			if Result='' then raise Exception.Create(S_NO_FILE_NAME);
			Exit;
		end;
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
