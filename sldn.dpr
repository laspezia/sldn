//----------------------------------------------------------------------------------------------------------------------
// sldn — узел монеты Soldo (SLD) на Delphi: чтобы его можно было прочесть и понять
//----------------------------------------------------------------------------------------------------------------------
//   sldn                       - команды с приглашения, список - help
//   sldn block <height>        - показать блок
//   sldn tx <height> <number>  - показать платёж
//   sldn list <from> [count]   - блоки списком
//   sldn checkpoints           - сверить с контрольными точками
//   sldn rules [to] [rings=N]  - проверить всю цепочку по правилам, с подписью каждого N-го кольца
//   sldn work <step>           - доказательство работы каждого N-го блока
//   sldn adopt [to]            - своя цепочка: принять блоки старой, как от соседей
//   sldn status                - своя цепочка: где она
//   sldn rollback <count>      - своя цепочка: снять последние блоки
//   sldn find <hash>           - своя цепочка: блок или платёж по хешу
//
// Где цепочка - в INI\sldn.ini рядом с программой. Читать исходники - начиная с github.com/laspezia/DOC, how-the-node-works-RU.md: там порядок и смысл.
//----------------------------------------------------------------------------------------------------------------------
program sldn;
//----------------------------------------------------------------------------------------------------------------------
{$APPTYPE CONSOLE}
//----------------------------------------------------------------------------------------------------------------------
uses
	Winapi.Windows,
	System.SysUtils,
	soldo.params in 'soldo.params.pas',
	soldo.hash in 'soldo.hash.pas',
	soldo.bytes in 'soldo.bytes.pas',
	soldo.tx in 'soldo.tx.pas',
	soldo.extra in 'soldo.extra.pas',
	soldo.root in 'soldo.root.pas',
	soldo.block in 'soldo.block.pas',
	soldo.wide in 'soldo.wide.pas',
	soldo.field in 'soldo.field.pas',
	soldo.scalar in 'soldo.scalar.pas',
	soldo.curve in 'soldo.curve.pas',
	soldo.signature in 'soldo.signature.pas',
	soldo.cryptonight in 'soldo.cryptonight.pas',
	soldo.argon2 in 'soldo.argon2.pas',
	soldo.work in 'soldo.work.pas',
	soldo.money in 'soldo.money.pas',
	soldo.difficulty in 'soldo.difficulty.pas',
	soldo.checkpoints.data in 'soldo.checkpoints.data.pas',
	soldo.checkpoints in 'soldo.checkpoints.pas',
	soldo.chainfile in 'soldo.chainfile.pas',
	soldo.coins in 'soldo.coins.pas',
	soldo.coins.memory in 'soldo.coins.memory.pas',
	soldo.rules in 'soldo.rules.pas',
	soldo.tail in 'soldo.tail.pas',
	soldo.judge in 'soldo.judge.pas',
	soldo.report in 'soldo.report.pas',
	soldo.walk in 'soldo.walk.pas',
	soldo.store in 'soldo.store.pas',
	soldo.chain in 'soldo.chain.pas',
	soldo.show in 'soldo.show.pas',
	soldo.pool in 'soldo.pool.pas',
	soldo.lone in 'soldo.lone.pas',
	soldo.address in 'soldo.address.pas',
	soldo.template in 'soldo.template.pas',
	soldo.parcel in 'soldo.parcel.pas',
	soldo.levin in 'soldo.levin.pas',
	soldo.peers in 'soldo.peers.pas',
	soldo.messages in 'soldo.messages.pas',
	soldo.neighbour in 'soldo.neighbour.pas',
	soldo.sync in 'soldo.sync.pas',
	soldo.node in 'soldo.node.pas',
	soldo.rpc in 'soldo.rpc.pas',
	sldn.miner in 'sldn.miner.pas',
	sldn.http in 'sldn.http.pas',
	sldn.net in 'sldn.net.pas',
	sldn.console in 'sldn.console.pas',
	sldn.service in 'sldn.service.pas';
//----------------------------------------------------------------------------------------------------------------------
{$R *.res}
//----------------------------------------------------------------------------------------------------------------------
function Arguments: TArray<string>;
var
	i: Integer;
begin
	SetLength(Result, ParamCount);
	for i:=0 to High(Result) do Result[i]:=ParamStr(i+1);
end;
//----------------------------------------------------------------------------------------------------------------------
var
	console: TzNodeConsole;
	code: Integer;
	oldCP: UINT;
begin
	oldCP:=GetConsoleOutputCP;
	SetConsoleOutputCP(CP_UTF8);
	SetTextCodePage(Output, CP_UTF8);
	Randomize;
	if RunWithoutPrompt(Arguments, code)
	then
		begin
			ExitCode:=code;
			Flush(Output);
			if oldCP<>0 then SetConsoleOutputCP(oldCP);
			Exit;
		end;
	console:=TzNodeConsole.Create;
	try
		if ParamCount=0 then console.RunPrompt else ExitCode:=console.RunOnce(Arguments);
		// «sldn net» — включить сеть и остаться
		if console.IsNetOn then console.RunPrompt;
	finally
		console.Free;
		Flush(Output);
		if oldCP<>0 then SetConsoleOutputCP(oldCP);
	end;
end.
//----------------------------------------------------------------------------------------------------------------------
