//----------------------------------------------------------------------------------------------------------------------
// sldn.http — дверь для кошельков: HTTP на голых сокетах
//----------------------------------------------------------------------------------------------------------------------
// От HTTP здесь нужно немного: прочесть путь и тело, отдать ответ (soldo.rpc) и не закрывать соединение — кошелёк спрашивает раз за разом. Соединению — свой поток; ответ
// считает поток узла, как и всё, что касается цепочки.
//
// ЧУЖИЕ СТРАНИЦЫ. Любая страница, открытая в браузере, может послать запрос на 127.0.0.1 — и остановить узел или велеть ему добывать на чужой адрес. Браузер при этом честно называет,
// чья она (заголовок Origin). Поэтому запрос с Origin — отказ, если этот сайт не назван в настройках.
//
// ПРЕДЕЛЫ: заголовки до 64 КБ, тело до 32 МБ, соединений двести, на один запрос — минута. Имя и пароль — если заданы.
//----------------------------------------------------------------------------------------------------------------------
unit sldn.http;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	Winapi.Winsock2,
	System.SysUtils,
	System.Generics.Collections,
	soldo.peers,
	soldo.rpc,
	z.net.tcp;
//----------------------------------------------------------------------------------------------------------------------
type
	TzHttpSetup = record
		Listen: TArray<TzPeerAddress>;
		User, Password: string;            // пусто — не спрашивать
		Origin: string;                    // сайт, страницам которого можно; * — любым; пусто — никаким
	end;
	TzHttpAnswer = reference to function(const _Path: string; const _Body: TBytes): TzRpcReply;
//----------------------------------------------------------------------------------------------------------------------
	TzHttp = class
	private const
		HEAD_LIMIT = 64*1024;
		BODY_LIMIT = 32*1024*1024;
		CONNECTIONS = 200;
		IDLE_MS = 10*60*1000;              // между вопросами
		REQUEST_MS = 60*1000;              // на один вопрос и на один ответ
		STACK_KB = 256;
	private type
		TRequest = record
			Path: string;
			Headers: TDictionary<string, string>;
			Body: TBytes;
		end;
	private
		FSetup: TzHttpSetup;
		FCredentials: string;
		FAnswer: TzHttpAnswer;
		FListeners: TArray<TSocket>;
		FThreads: TzThreadCounter;
		FStop: Boolean;
		procedure Listen(_Listener: TSocket);
		procedure Welcome(_Socket: TSocket);
		procedure Talk(_Socket: TSocket);
		function Reply(const _Request: TRequest): TzRpcReply;
		function Send(_Socket: TSocket; const _Reply: TzRpcReply): Boolean;
	public
		constructor Create(const _Setup: TzHttpSetup; const _Answer: TzHttpAnswer);
		// Ждёт свои потоки. Освобождать раньше сети: они могут ждать ответа узла
		destructor Destroy; override;
	end;
//----------------------------------------------------------------------------------------------------------------------
// Наоборот: самим спросить узел, который уже работает. False — не ответил, почему — в _Answer
function AskNode(const _Address: TzPeerAddress; const _User, _Password, _Path, _Body: string; _LimitMs: Integer; out _Answer: string): Boolean;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
uses
	Winapi.Windows,
	System.NetEncoding,
	z.net.endpoint;
//----------------------------------------------------------------------------------------------------------------------
resourcestring
	S_NO_LISTEN = 'Cannot answer wallets on %s. If the port is taken, write another one into the settings: [rpc] listen=';
//----------------------------------------------------------------------------------------------------------------------
constructor TzHttp.Create(const _Setup: TzHttpSetup; const _Answer: TzHttpAnswer);
var
	address: TzPeerAddress;
	sockets: TArray<TSocket>;
	error: string;
	i: Integer;
begin
	inherited Create;
	zNetStartup;
	FSetup:=_Setup;
	FAnswer:=_Answer;
	if (FSetup.User<>'') or (FSetup.Password<>'')
	then
		FCredentials:='Basic '+TNetEncoding.Base64String.Encode(FSetup.User+':'+FSetup.Password);
	for address in FSetup.Listen do
		begin
			if not zTcpListen(address.ToEndpoint, sockets, error) then raise Exception.CreateFmt(S_NO_LISTEN, [error]);
			FListeners:=FListeners+sockets;
		end;
	for i:=0 to High(FListeners) do Listen(FListeners[i]);
end;
//----------------------------------------------------------------------------------------------------------------------
destructor TzHttp.Destroy;
var
	i: Integer;
begin
	FStop:=True;
	while FThreads.Live>0 do Sleep(20);
	for i:=0 to High(FListeners) do closesocket(FListeners[i]);
	zNetCleanup;
	inherited;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzHttp.Listen(_Listener: TSocket);
begin
	zSpawn(
		procedure
		var
			socket: TSocket;
			peer: TzEndpoint;
			error: Integer;
		begin
			while not FStop do
				begin
					socket:=zTcpAccept(_Listener, @FStop, peer, error);
					if socket<>INVALID_SOCKET then Welcome(socket)
					else if not FStop then Sleep(200);
				end;
		end, @FThreads, STACK_KB);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TzHttp.Welcome(_Socket: TSocket);
begin
	if FThreads.Live>=CONNECTIONS
	then
		begin
			closesocket(_Socket);
			Exit;
		end;
	zSpawn(
		procedure
		begin
			try
				zTcpNoDelay(_Socket);
				Talk(_Socket);
			finally
				closesocket(_Socket);
			end;
		end, @FThreads, STACK_KB);
end;
//----------------------------------------------------------------------------------------------------------------------
// Вопрос за вопросом, пока тот не уйдёт
procedure TzHttp.Talk(_Socket: TSocket);
var
	data: TBytes;
	chunk: array[0..32767] of Byte;
	size, error, head, length_, i: Integer;
	deadline: UInt64;
	lines: TArray<string>;
	words: TArray<string>;
	request: TRequest;
	isOk: Boolean;
	//------------------------------------------------------------------------------------------------------------------
	function More: Boolean;
	begin
		size:=zTcpRecv(_Socket, chunk, SizeOf(chunk), deadline, @FStop, error);
		Result:=size>0;
		if not Result then Exit;
		SetLength(data, Length(data)+size);
		Move(chunk, data[Length(data)-size], size);
	end;
	//------------------------------------------------------------------------------------------------------------------
	// Конец заголовков: пустая строка. −1 — ещё не пришёл
	function HeadEnd: Integer;
	var
		k: Integer;
	begin
		for k:=0 to Length(data)-4 do
			if (data[k]=13) and (data[k+1]=10) and (data[k+2]=13) and (data[k+3]=10) then Exit(k);
		Result:=-1;
	end;
	//------------------------------------------------------------------------------------------------------------------
begin
	data:=nil;
	request.Headers:=TDictionary<string, string>.Create;
	try
		repeat
			// ждать нового вопроса можно долго, а начатый — недолго
			deadline:=GetTickCount64+IDLE_MS;
			if (data=nil) and not More then Exit;
			deadline:=GetTickCount64+REQUEST_MS;
			repeat
				head:=HeadEnd;
				if head>=0 then Break;
				if (Length(data)>HEAD_LIMIT) or not More then Exit;
			until False;

			lines:=TEncoding.ANSI.GetString(data, 0, head).Split([#13#10]);
			words:=lines[0].Split([' ']);
			if Length(words)<2 then Exit;      // это не HTTP
			request.Path:=words[1];
			request.Headers.Clear;
			for i:=1 to High(lines) do
				if lines[i].Contains(':') then request.Headers.AddOrSetValue(LowerCase(lines[i].Substring(0, lines[i].IndexOf(':'))), lines[i].Substring(lines[i].IndexOf(':')+1).Trim);

			length_:=0;
			if request.Headers.ContainsKey('content-length') and not TryStrToInt(request.Headers['content-length'], length_) then Exit;
			if (length_<0) or (length_>BODY_LIMIT) or request.Headers.ContainsKey('transfer-encoding') then Exit;
			// некоторые, прежде чем слать тело, спрашивают разрешения и ждут
			if request.Headers.ContainsKey('expect') then zTcpSendAll(_Socket, AnsiString('HTTP/1.1 100 Continue'#13#10#13#10)[1], 25, deadline, @FStop, error);
			// Память растёт с тем, что пришло, а не с обещанным
			while Length(data)<head+4+length_ do
				if not More then Exit;
			request.Body:=Copy(data, head+4, length_);
			data:=Copy(data, head+4+length_);

			isOk:=Send(_Socket, Reply(request));
		until not isOk or FStop;
	finally
		request.Headers.Free;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzHttp.Reply(const _Request: TRequest): TzRpcReply;
var
	value: string;
begin
	Result:=Default(TzRpcReply);
	if _Request.Headers.TryGetValue('origin', value) and (FSetup.Origin<>'*') and (value<>FSetup.Origin)
	then
		begin
			Result.Code:=403;
			Result.Data:=TEncoding.UTF8.GetBytes('This site is not allowed');
			Exit;
		end;
	if (FCredentials<>'') and (not _Request.Headers.TryGetValue('authorization', value) or (value<>FCredentials))
	then
		begin
			Result.Code:=401;
			Result.Data:=TEncoding.UTF8.GetBytes('Authorization required');
			Exit;
		end;
	try
		Result:=FAnswer(_Request.Path, _Request.Body);
	except
		on e: Exception do
			begin
				Result:=Default(TzRpcReply);
				Result.Code:=500;
				Result.Data:=TEncoding.UTF8.GetBytes(e.Message);
			end;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
function TzHttp.Send(_Socket: TSocket; const _Reply: TzRpcReply): Boolean;
var
	head: string;
	data: TBytes;
	error: Integer;
begin
	case _Reply.Code of
		200: head:='200 OK';
		401: head:='401 Unauthorized'#13#10'WWW-Authenticate: Basic realm="RPC"';
		403: head:='403 Forbidden';
		404: head:='404 Not Found';
	else
		head:='500 Internal Server Error';
	end;
	head:='HTTP/1.1 '+head+#13#10'Server: sldn'#13#10'Content-Length: '+IntToStr(Length(_Reply.Data))+#13#10;
	if _Reply.IsJson then head:=head+'Content-Type: application/json'#13#10;
	if (_Reply.Code<>403) and (FSetup.Origin<>'') then head:=head+'Access-Control-Allow-Origin: '+FSetup.Origin+#13#10;
	data:=TEncoding.ANSI.GetBytes(head+#13#10)+_Reply.Data;
	Result:=zTcpSendAll(_Socket, data[0], Length(data), GetTickCount64+REQUEST_MS, @FStop, error);
end;
//----------------------------------------------------------------------------------------------------------------------
function AskNode(const _Address: TzPeerAddress; const _User, _Password, _Path, _Body: string; _LimitMs: Integer; out _Answer: string): Boolean;
var
	socket: TSocket;
	error, size, head, length_: Integer;
	data, buffer: TBytes;
	text, line: string;
	deadline: UInt64;
begin
	Result:=False;
	zNetStartup;
	try
		socket:=zTcpConnect(_Address.ToEndpoint, 3000, nil, error);
		if socket=INVALID_SOCKET
		then
			begin
				_Answer:=zNetErrText(error);
				Exit;
			end;
		try
			deadline:=GetTickCount64+UInt64(_LimitMs);
			buffer:=TEncoding.UTF8.GetBytes(_Body);
			text:='POST '+_Path+' HTTP/1.1'#13#10'Host: '+_Address.ToString+#13#10'Connection: close'#13#10'Content-Length: '+IntToStr(Length(buffer))+#13#10;
			if _User+_Password<>'' then text:=text+'Authorization: Basic '+TNetEncoding.Base64String.Encode(_User+':'+_Password)+#13#10;
			data:=TEncoding.ANSI.GetBytes(text+#13#10)+buffer;
			if not zTcpSendAll(socket, data[0], Length(data), deadline, nil, error)
			then
				begin
					_Answer:=zNetErrText(error);
					Exit;
				end;
			data:=nil;
			head:=-1;
			length_:=-1;
			SetLength(buffer, 65536);
			repeat
				size:=zTcpRecv(socket, buffer[0], Length(buffer), deadline, nil, error);
				if size<=0 then Break;
				data:=data+Copy(buffer, 0, size);
				if head<0
				then
					begin
						text:=TEncoding.ANSI.GetString(data);
						head:=text.IndexOf(#13#10#13#10);
						if head<0 then Continue;
						for line in text.Substring(0, head).Split([#13#10]) do
							if LowerCase(line).StartsWith('content-length:') then length_:=StrToIntDef(line.Substring(15).Trim, -1);
					end;
			until (length_>=0) and (Length(data)>=head+4+length_);
			if head<0
			then
				begin
					_Answer:=zNetErrText(error);
					Exit;
				end;
			Result:=text.StartsWith('HTTP/1.1 200');
			_Answer:=TEncoding.UTF8.GetString(data, head+4, Length(data)-head-4);
			if not Result and (_Answer='') then _Answer:=text.Substring(0, text.IndexOf(#13));
		finally
			closesocket(socket);
		end;
	finally
		zNetCleanup;
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
