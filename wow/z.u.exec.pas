//----------------------------------------------------------------------------------------------------------------------
// АБВГД - проверка кодировки
//----------------------------------------------------------------------------------------------------------------------
// z.u.exec — запустить консольную программу без окна: отдать ей текст на стандартный ввод и забрать стандартный вывод
//----------------------------------------------------------------------------------------------------------------------
// Для служб и потоков: окно не появляется, вызов ждёт конца программы. Приём — из z.octo.self (RunRaw), здесь он без Octopus и с большим
// каналом: программа, которая пишет мегабайты, не ждёт нас на каждых четырёх килобайтах.
//
// РЕБЁНОК НАСЛЕДУЕТ ТОЛЬКО СВОИ КАНАЛЫ, а не все наследуемые описатели: сокеты Winsock наследуемы по умолчанию, и порт службы остался бы занят,
// пока жив её ребёнок.
//
// НЕ УЛОЖИЛСЯ в срок или велели остановиться (_Stop) — ребёнок снимается.
//----------------------------------------------------------------------------------------------------------------------
unit z.u.exec;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils;
//----------------------------------------------------------------------------------------------------------------------
type
	// xrNotRun — не запустилась, код Windows — в _Code; xrTimeout — снята по сроку; xrStopped — снята по _Stop
	TzExecResult = (xrDone, xrNotRun, xrTimeout, xrStopped);
//----------------------------------------------------------------------------------------------------------------------
// _Input и _Output — UTF-8; пустой _Input — ввода у программы нет. Рабочая папка — папка программы. _Output есть и у снятой: по нему видно, где
// она встала. _Stop спрашивается каждые 10–20 мс
function zExec(const _Exe, _Args, _Input: string; _TimeoutMs: Cardinal; out _Output: string; out _Code: Cardinal;
	const _Stop: TFunc<Boolean> = nil): TzExecResult;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
uses
	Winapi.Windows,
	System.Classes,
	System.Math;
//----------------------------------------------------------------------------------------------------------------------
const
	PROC_THREAD_ATTRIBUTE_HANDLE_LIST = $00020002;   // в Winapi.Windows её нет
	PIPE_SIZE = 1024*1024;
	POLL_MS = 10;
//----------------------------------------------------------------------------------------------------------------------
type
	TStartupInfoExW = record
		StartupInfo: TStartupInfo;
		AttributeList: PProcThreadAttributeList;
	end;
//----------------------------------------------------------------------------------------------------------------------
// своё объявление: у Winapi.Windows предпоследний параметр — var, а Windows требует там NULL
function UpdateProcThreadAttributeZ(_List: PProcThreadAttributeList; _Flags: DWORD; _Attribute: NativeUInt; _Value: Pointer; _Size: NativeUInt;
	_Previous: Pointer; _ReturnSize: Pointer): BOOL; stdcall; external kernel32 name 'UpdateProcThreadAttribute';
//----------------------------------------------------------------------------------------------------------------------
function zExec(const _Exe, _Args, _Input: string; _TimeoutMs: Cardinal; out _Output: string; out _Code: Cardinal;
	const _Stop: TFunc<Boolean>): TzExecResult;
var
	sa: TSecurityAttributes;
	rd, wr, inRd, inWr: THandle;
	si: TStartupInfoExW;
	pi: TProcessInformation;
	attrs, input, buf: TBytes;
	size: NativeUInt;
	inherit: array[0..1] of THandle;
	count: Integer;
	flags, put, got, avail: DWORD;
	data: TBytesStream;
	cmd, dir: string;
	start: UInt64;
	listed: Boolean;

	procedure Close(var _H: THandle);
	begin
		if _H<>0 then CloseHandle(_H);
		_H:=0;
	end;

	procedure Drain;
	begin
		while PeekNamedPipe(rd, nil, 0, nil, @avail, nil) and (avail>0) do
			begin
				if not ReadFile(rd, buf[0], Length(buf), got, nil) or (got=0) then Break;
				data.WriteBuffer(buf[0], got);
			end;
	end;

begin
	Result:=xrNotRun;
	_Output:='';
	rd:=0;
	wr:=0;
	inRd:=0;
	inWr:=0;
	listed:=False;
	input:=nil;
	if _Input<>'' then input:=TEncoding.UTF8.GetBytes(_Input);
	SetLength(buf, 65536);
	si:=Default(TStartupInfoExW);
	sa:=Default(TSecurityAttributes);
	sa.nLength:=SizeOf(sa);
	sa.bInheritHandle:=True;
	data:=TBytesStream.Create;
	try
		// ввод ложится в канал целиком: ждать, пока программа его заберёт, не нужно
		if not CreatePipe(rd, wr, @sa, PIPE_SIZE) or ((input<>nil) and not CreatePipe(inRd, inWr, @sa, Max(Length(input), 4096))) then
			begin
				_Code:=GetLastError;
				Exit;
			end;
		// унаследуй ребёнок наш конец канала — канал не закрылся бы с его выходом
		SetHandleInformation(rd, HANDLE_FLAG_INHERIT, 0);
		if inWr<>0 then SetHandleInformation(inWr, HANDLE_FLAG_INHERIT, 0);

		si.StartupInfo.cb:=SizeOf(TStartupInfo);
		si.StartupInfo.dwFlags:=STARTF_USESTDHANDLES or STARTF_USESHOWWINDOW;
		si.StartupInfo.wShowWindow:=SW_HIDE;
		si.StartupInfo.hStdInput:=inRd;
		si.StartupInfo.hStdOutput:=wr;
		si.StartupInfo.hStdError:=wr;
		flags:=CREATE_NO_WINDOW;
		inherit[0]:=wr;
		inherit[1]:=inRd;
		count:=1;
		if inRd<>0 then count:=2;
		size:=0;
		InitializeProcThreadAttributeList(nil, 1, 0, size);
		SetLength(attrs, size);
		if (size>0) and InitializeProcThreadAttributeList(PProcThreadAttributeList(@attrs[0]), 1, 0, size) then
			begin
				listed:=True;
				si.AttributeList:=PProcThreadAttributeList(@attrs[0]);
				if UpdateProcThreadAttributeZ(si.AttributeList, 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST, @inherit[0], count*SizeOf(THandle), nil, nil) then
					begin
						si.StartupInfo.cb:=SizeOf(si);
						flags:=flags or EXTENDED_STARTUPINFO_PRESENT;
					end;
			end;

		cmd:='"'+_Exe+'" '+_Args;
		UniqueString(cmd);         // CreateProcessW пишет в эту строку
		dir:=ExtractFileDir(_Exe);
		if not CreateProcess(nil, PChar(cmd), nil, nil, True, flags, nil, Pointer(dir), si.StartupInfo, pi) then
			begin
				_Code:=GetLastError;
				Exit;
			end;
		try
			// свой пишущий конец закрыть сразу: пока он открыт у нас, конца вывода не будет; ввод — отдать и закрыть
			Close(wr);
			Close(inRd);
			if inWr<>0 then WriteFile(inWr, input[0], Length(input), put, nil);
			Close(inWr);
			start:=GetTickCount64;
			while True do
				begin
					Drain;
					if WaitForSingleObject(pi.hProcess, POLL_MS)=WAIT_OBJECT_0 then
						begin
							Drain;
							Result:=xrDone;
							Break;
						end;
					if Assigned(_Stop) and _Stop() then Result:=xrStopped
					else if GetTickCount64-start>=_TimeoutMs then Result:=xrTimeout;
					if Result<>xrNotRun then
						begin
							TerminateProcess(pi.hProcess, 1);
							Break;
						end;
				end;
			GetExitCodeProcess(pi.hProcess, _Code);
		finally
			CloseHandle(pi.hThread);
			CloseHandle(pi.hProcess);
		end;
		_Output:=TEncoding.UTF8.GetString(data.Bytes, 0, data.Size);
	finally
		if listed then DeleteProcThreadAttributeList(PProcThreadAttributeList(@attrs[0]));
		data.Free;
		Close(rd);
		Close(wr);
		Close(inRd);
		Close(inWr);
	end;
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
