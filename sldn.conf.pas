//----------------------------------------------------------------------------------------------------------------------
// sldn.conf — настройки C++-узла: прочесть его sldd.conf и сказать то же самое словами sldn
//----------------------------------------------------------------------------------------------------------------------
// Там, где уже работал sldd, узел настроен: папка, порты, соседи. Вписывать это второй раз незачем, поэтому первый свой файл настроек программа заполняет оттуда (sldn.settings). Сам
// sldd.conf только читается, и только в этот раз.
//
// Переносится смысл, а не строки. У sldd порты есть всегда, а sldn без listen= не слушает вовсе: обычные порты вписываются и тогда, когда в sldd.conf о них ни слова. Папка — не та же, а
// своя внутри неё: цепочки у программ разного вида. Имя службы не переносится: под ним, может быть, уже стоит sldd.
//----------------------------------------------------------------------------------------------------------------------
unit sldn.conf;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
const
	CONF_NAME = 'sldd.conf';
//----------------------------------------------------------------------------------------------------------------------
type
	TzConf = class
	private type
		TLine = record
			Name, Value: string;
			IsUsed: Boolean;
		end;
		TTold = record
			Section, Name, Value: string;
		end;
	private
		FLines: TArray<TLine>;
		FTold: TArray<TTold>;
		procedure Tell(const _Section, _Name, _Value: string);
		// Всё, что сказано под этим именем, через запятую: соседей пишут по одному в строке
		function Said(const _Name: string): string;
		function IsOn(const _Name: string): Boolean;
		function Place(const _Ip, _Port, _Usual: string): string;
		procedure Translate;
	public
		constructor Create(const _Text: string);
		// Что вписать в sldn.ini. Пусто — нечего
		function Value(const _Section, _Name: string): string;
		// Имена из sldd.conf, которые остались там
		function Left: TArray<string>;
	end;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils,
	System.StrUtils,
	sldn.settings;
//----------------------------------------------------------------------------------------------------------------------
const
	P2P_PORT = '33711';                    // обычные порты sldd
	RPC_PORT = '33712';
	OWN_FOLDER = 'sldn';
	CHAIN_NAME = 'chain.data';
//----------------------------------------------------------------------------------------------------------------------
// Разбор — как у sldd: «#» и всё за ним — примечание, где бы он ни стоял, кавычек нет
constructor TzConf.Create(const _Text: string);
var
	text: string;
	line: TLine;
	at: Integer;
begin
	inherited Create;
	for text in _Text.Split([#10]) do
		begin
			line:=Default(TLine);
			line.Name:=text;
			at:=Pos('#', line.Name);
			if at>0 then SetLength(line.Name, at-1);
			line.Name:=line.Name.Trim;
			if line.Name='' then Continue;
			at:=Pos('=', line.Name);
			if at>0
			then
				begin
					line.Value:=Copy(line.Name, at+1).Trim;
					line.Name:=Copy(line.Name, 1, at-1).Trim;
				end;
			FLines:=FLines+[line];
		end;
	Translate;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzConf.Said(const _Name: string): string;
var
	i: Integer;
begin
	Result:='';
	for i:=0 to High(FLines) do
		if SameText(FLines[i].Name, _Name)
		then
			begin
				FLines[i].IsUsed:=True;
				if FLines[i].Value<>'' then Result:=Result+IfThen(Result<>'', ', ')+FLines[i].Value;
			end;
end;
//----------------------------------------------------------------------------------------------------------------------
// Одно имя, без значения, — тоже «да»
function TzConf.IsOn(const _Name: string): Boolean;
var
	line: TLine;
begin
	Result:=False;
	Said(_Name);
	for line in FLines do
		if SameText(line.Name, _Name) then Result:=MatchText(line.Value, ['', '1', 'true', 'yes', 'on']);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzConf.Place(const _Ip, _Port, _Usual: string): string;
begin
	Result:=IfThen(_Port<>'', _Port, _Usual);
	if _Ip='' then Exit;
	if _Ip.Contains(':') then Result:='['+_Ip+']:'+Result else Result:=_Ip+':'+Result;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzConf.Tell(const _Section, _Name, _Value: string);
var
	told: TTold;
begin
	if _Value='' then Exit;
	told.Section:=_Section;
	told.Name:=_Name;
	told.Value:=_Value;
	FTold:=FTold+[told];
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzConf.Translate;
var
	folder, friends, threads, origin: string;
begin
	folder:=Said('data-dir');
	if folder<>''
	then
		begin
			// короткий путь sldd считает от папки, в которой его запустили; здесь он должен значить одно и то же всегда
			folder:=IncludeTrailingPathDelimiter(ExpandFileName(folder));
			Tell(TzSettings.NODE, 'folder', folder+OWN_FOLDER);
			// блоки там уже лежат — незачем качать их второй раз
			if FileExists(folder+CHAIN_NAME) then Tell(TzSettings.CHAIN, 'folder', ExcludeTrailingPathDelimiter(folder));
		end;

	Tell(TzSettings.NET, 'listen', Place(Said('p2p-bind-ip'), Said('p2p-bind-port'), P2P_PORT));
	// два имени одного и того же, разница между ними только внутри sldd
	friends:=Said('add-peer');
	friends:=friends+IfThen((friends<>'') and (Said('add-priority-node')<>''), ', ')+Said('add-priority-node');
	Tell(TzSettings.NET, 'friends', friends);
	Tell(TzSettings.NET, 'only', Said('add-exclusive-node'));
	Tell(TzSettings.NET, 'seeds', Said('seed-node'));
	if Said('p2p-external-port')<>'0' then Tell(TzSettings.NET, 'outside', Said('p2p-external-port'));
	if IsOn('hide-my-port') then Tell(TzSettings.NET, 'hide', '1');
	if IsOn('no-firewall-rule') then Tell(TzSettings.NET, 'nofirewall', '1');
	if IsOn('testnet') then Tell(TzSettings.NET, 'testnet', '1');

	// без адреса sldd пускает кошельки только со своего компьютера; одно число у sldn значит то же
	Tell(TzSettings.RPC, 'listen', Place(Said('rpc-bind-ip'), Said('rpc-bind-port'), RPC_PORT));
	Tell(TzSettings.RPC, 'user', Said('rpc-user'));
	Tell(TzSettings.RPC, 'password', Said('rpc-password'));
	origin:=Said('rpc-allow-origin');
	if IsOn('public')
	then
		begin
			Tell(TzSettings.RPC, 'public', '1');
			if origin='' then origin:='*';     // открытый узел отвечает страницам любого сайта, sldd этого вслух не говорит
		end;
	Tell(TzSettings.RPC, 'origin', origin);

	Tell(TzSettings.MINE, 'address', Said('start-mining'));
	threads:=Said('mining-threads');
	if threads<>'0' then Tell(TzSettings.MINE, 'threads', threads);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzConf.Value(const _Section, _Name: string): string;
var
	told: TTold;
begin
	Result:='';
	for told in FTold do
		if (told.Section=_Section) and (told.Name=_Name) then Exit(told.Value);
end;
//----------------------------------------------------------------------------------------------------------------------
function TzConf.Left: TArray<string>;
var
	line: TLine;
begin
	Result:=nil;
	for line in FLines do
		if not line.IsUsed and not MatchText(line.Name, Result) then Result:=Result+[line.Name];
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
