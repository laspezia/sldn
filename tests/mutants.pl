# Порча кода: в копии проекта ломает по одной строке, собирает soldotest и смотрит, заметил ли он. Новая проверка без такой пробы — только надежда.
#   perl tests/mutants.pl [с-по]     номера, по умолчанию все; разные отрезки можно пустить рядом
# Строка списка: что сломано, файл, что было, что стало; пятым — first или last, если такое место в файле не одно.
use strict; use utf8; binmode(STDOUT,':utf8');
my @m=(
['curve: y не меньше p','soldo.curve.pas','if not IsReduced(_Point.Y) then Exit;',''],
['curve: знак у нуля','soldo.curve.pas','if FieldIsZero(_Point.X) then Exit;',''],
['curve: подгруппа','soldo.curve.pas','Result:=FieldIsZero(r.X) and FieldIsEqual(r.Y, r.Z);','Result:=True;'],
['curve: умножение на 8','soldo.curve.pas','for i:=1 to 3 do DoubleIt(Result, i=3);','for i:=1 to 2 do DoubleIt(Result, i=2);'],
['curve: цифра 16','soldo.curve.pas','if digit>16','if digit>17'],
['signature: r не меньше L','soldo.signature.pas','if not IsScalar(pair.C) or not IsScalar(pair.R) then Exit;','if not IsScalar(pair.C) then Exit;'],
['signature: сообщение','soldo.signature.pas',"\tcircle.Clear;\r\n\tcircle.Hash(_Message);\r\n\tfor","\tcircle.Clear;\r\n\tfor"],
['scalar: один раз вместо многих','soldo.scalar.pas','while not IsScalar(Result) do SubtractOrder(Result);','if not IsScalar(Result) then SubtractOrder(Result);'],
['field: второй перенос в сложении','soldo.field.pas',"\tSBB RDX, RDX\r\n\tAND RDX, 38\r\n\tADD RAX, RDX\r\n\tMOV [RCX], RAX","\tMOV [RCX], RAX"],
['field: второй заём в вычитании','soldo.field.pas',"\tSBB RDX, RDX\r\n\tAND RDX, 38\r\n\tSUB RAX, RDX\r\n\tMOV [RCX], RAX","\tMOV [RCX], RAX"],
['field: последний перенос в умножении','soldo.field.pas',"\tSBB RAX, RAX\r\n\tAND RAX, 38\r\n\tADD R9, RAX\r\n",'','first'],
['field: последний перенос в квадрате','soldo.field.pas',"\tSBB RAX, RAX\r\n\tAND RAX, 38\r\n\tADD R9, RAX\r\n",'','last'],
['cryptonight: шагов на один меньше','soldo.cryptonight.pas','STEPS = 65536;','STEPS = 65535;'],
['cryptonight: другой порядок хешей','soldo.cryptonight.pas','2: hash:=zJh256(data);','3: hash:=zJh256(data);'],
['cryptonight: ошибка только на Паскале','soldo.cryptonight.pas','Inc(_A.Low, w.High);','Inc(_A.Low, w.Low);'],
['argon2: выбор блока','soldo.argon2.pas','count:=UInt64(_Index)-1;','count:=UInt64(_Index);'],
['work: метка не проверяется','soldo.work.pas',' and _Block.IsNamedByRoot',''],
['work: старый хеш после перехода','soldo.work.pas','_Block.Major>=BLOCK_VERSION_FORK','_Block.Major>BLOCK_VERSION_FORK'],
['rules: образ с другой высоты','soldo.rules.pas','(_Height>IMAGE_CHECK_HEIGHT)','(_Height>=IMAGE_CHECK_HEIGHT)'],
['rules: порядок подписей общей монеты','soldo.rules.pas','Result:=done=Length(_Signatures);','Result:=done>0;'],
['rules: ключ выхода','soldo.rules.pas','if not IsPoint(_Tx.Outputs[i].Key) then','if False then'],
['walk: ключи не в книгу','soldo.coins.memory.pas','coin.Key:=_Key;','coin.Key:=TzHash.Zero;'],
# этапы 1 и 2
['bytes: лишние нули числа','soldo.bytes.pas','if (piece=0) and (shift<>0) then','if False then'],
['bytes: число шире, чем можно','soldo.bytes.pas','if (shift>_Bits-7) and','if (shift>_Bits) and'],
['extra: набивка длиннее 255','soldo.extra.pas','Result:=_Field.Number<=MAX_PADDING;','Result:=True;'],
['root: число платежей не 16 бит','soldo.root.pas','TxCount:=Word(_R.Num64);','TxCount:=Word(_R.Num32);'],
['hash: дерево','soldo.hash.pas','whole:=2*width-count;','whole:=0;'],
['hash: сторона листа','soldo.hash.pas','if isRight then','if not isRight then'],
['money: премиальный выигрыш','soldo.money.pas','RUSH_REWARD*factor*5','RUSH_REWARD*factor'],
['money: штраф','soldo.money.pas','(_Size<=_Median)','(_Size<=_Median+1)'],
['money: комиссии дважды','soldo.money.pas','(_Taken<=_Due+_Fees)','(_Taken<=_Due)'],
['money: награда после перехода','soldo.params.pas','FORK_REWARD = 6*SLD;','FORK_REWARD = 5*SLD;'],
['difficulty: дни','soldo.difficulty.pas','if _Height>VERSION_4_HEIGHT then','if _Height>=VERSION_4_HEIGHT then'],
['difficulty: самый долгий блок','soldo.difficulty.pas','if taken>FORK_LONGEST then taken:=FORK_LONGEST;',''],
['difficulty: окно времени','soldo.difficulty.pas','i:=count-1-FORK_TIME_WINDOW;','i:=count-FORK_TIME_WINDOW;'],
['difficulty: переполнение','soldo.difficulty.pas','if w.High<>0 then Exit(0);',''],
['wide: перенос','soldo.wide.pas','Inc(Result.High, middle shr 32);',''],
['rules: повтор ключа во многих выходах','soldo.rules.pas','if not seen.Add(_Keys[i]) then Exit(True);','seen.Add(_Keys[i]);'],
['rules: переполнение суммы','soldo.rules.pas','Result:=_Sum>=_Amount;','Result:=True;'],
['coins: длинный срок','soldo.coins.memory.pas','if _Unlock=LONG_UNLOCK then _Unlock:=','if False then _Unlock:='],
['bytes: список сразу весь','soldo.bytes.pas','if _Promised-_Count>_Count+64 then','if False then'],
['root: подписей больше, чем выходов','soldo.root.pas','if signers<>outputs then','if signers<outputs then'],
# этап 4
['judge: монета того же блока','soldo.judge.pas',"\t\t\tCheckTransaction(_Txs[i], id);","\t\t\tCheckTransaction(_Txs[i], id);\r\n\t\t\tAddCoins(_Txs[i]);"],
['judge: время без часов','soldo.judge.pas','limit:=FUTURE_SECONDS_NOW else','limit:=FUTURE_SECONDS else'],
['judge: доверие на блок дальше','soldo.judge.pas','Result:=Int64(FTail.Height)<=FTrustedTo;','Result:=Int64(FTail.Height)<=FTrustedTo+1;'],
['judge: двойная трата','soldo.judge.pas','if not FBook.Spend(_Tx.Inputs[_Index].KeyImage) then','if not FBook.Spend(_Tx.Inputs[_Index].KeyImage) and False then'],
['chain: равная работа побеждает','soldo.chain.pas','(fresh.Work<=FTail.Work)','(fresh.Work<FTail.Work)'],
['chain: глубина ветки','soldo.chain.pas','if UInt64(declared)+MaturityAt(FTail.Height)<FTail.Height then','if UInt64(declared)+MaturityAt(FTail.Height)<=FTail.Height then'],
['chain: наши платежи не важны','soldo.chain.pas',"\tCheckPaymentsKept(_Branch);\r\n\r\n","\r\n"],
['chain: правило платежей и после перехода','soldo.chain.pas','if IsForked(_Branch[High(_Branch)].Height) then Exit;',''],
['chain: время ветки — тридцать последних','soldo.chain.pas','for item in _Branch do times:=times+[item.Block.Time];','for item in Copy(_Branch, Length(_Branch)-5) do times:=times+[item.Block.Time];'],
['chain: старые блоки забыты','soldo.chain.pas','if _IsCheckpoint then Continue;','Continue;'],
['chain: негодная ветка остаётся','soldo.chain.pas','for k:=i to High(hashes) do FBranches.Remove(hashes[k]);',''],
['chain: конец после неудачи','soldo.chain.pas',"\t\t\t\tFTail:=before;\r\n",''],
['chain: чужой платёж','soldo.chain.pas','if not named.Has(hash) then','if False then'],
['store: образ не вернулся','soldo.store.pas',"FUnspend.BindBlob(1, \@_Stored.Tx.Inputs[i].KeyImage, SizeOf(TzHash)).Run;\r\n\t\t\t\t\tif FBase.Changes<>1","if False"],
['store: платёж не забыт','soldo.store.pas','FRemovePayment.BindBlob(1, @id, MARK_SIZE).Bind(2, FCount-1).Bind(3, i).Run;',''],
['store: номер после отката','soldo.store.pas',"\tFBook.Forget;\r\n\tDec(FCount);","\tDec(FCount);"],
['store: счёт блоков после отмены','soldo.store.pas','FCount:=FMarks.Pop;','FMarks.Pop;'],
['store: конец файла не записан','soldo.store.pas',"FBase.Exec('insert or replace into about(name, value) values(''end'', '+IntToStr(FEnd)+')');",''],
['store: хвост не отрезан','soldo.store.pas','if FFile.Size<FEnd then','if FFile.Size<>FEnd then'],
['store: память о 379 блоках','soldo.store.pas','if _Count>DIFFICULTY_MEMORY then Result.Height:=_Count-DIFFICULTY_MEMORY;','if _Count>50 then Result.Height:=_Count-50;'],
['checkpoints: точка сама не входит','soldo.checkpoints.pas','if Points[middle].Height<=_Height then','if Points[middle].Height<_Height then'],
# этап 5
['parcel: глубина на один больше','soldo.parcel.pas','if _Depth>MAX_DEPTH then','if _Depth>MAX_DEPTH+1 then'],
['parcel: из двух полей последнее','soldo.parcel.pas','for i:=0 to High(FNames) do','for i:=High(FNames) downto 0 do'],
['parcel: чужой вид поля','soldo.parcel.pas','if FItems[i].FKind<>_Kind then','if False then'],
['parcel: знак узкого числа','soldo.parcel.pas','2: Result:=UInt64(Int64(Int16(Result)));',''],
['levin: предел посылки','soldo.levin.pas','if head.Size>UInt64(FLimit(head.Command)) then','if False then'],
['levin: примета','soldo.levin.pas','if head.Sign<>SIGN then','if False then'],
['peers: домашние адреса — всем','soldo.peers.pas','if (peer.Seen>0) and (not peer.Address.IsHome or isAtHome)','if (peer.Seen>0)'],
['peers: понаслышке — как свои','soldo.peers.pas','if FKnown.ContainsKey(peer.Address) then Continue;',''],
['node: обида','soldo.node.pas','if (_Parting=paWrong) and not','if False and not'],
['node: чужая сеть','soldo.node.pas','if not CompareMem(@hello.Card.Network','if False and not CompareMem(@hello.Card.Network','first'],
['node: сам с собой','soldo.node.pas','if hello.Card.Id=FId','if False'],
['node: тот же по другому адресу','soldo.node.pas','and n.IsIntroduced and (n.Id=hello.Card.Id)','and False'],
['node: пауза перед звонком','soldo.node.pas','Result:=Now_<failure.Last+Min(pause, limit);','Result:=False;'],
['node: ушёл сразу','soldo.node.pas','or (Now_-_Neighbour.Opened<LEFT_AT_ONCE)','or False'],
['node: молчание','soldo.node.pas','else if time-n.LastHeard>LIMIT_SILENCE then','else if False then'],
['node: сверка','soldo.node.pas','(Now_-FCompared>=PAUSE_COMPARE) or','False or'],
['node: перезвонить гостю','soldo.node.pas','FPings.TryGetValue(_From.Address, id) and (id=answer.Id)','FPings.TryGetValue(_From.Address, id)'],
['node: до знакомства','soldo.node.pas','if not _From.IsIntroduced then raise','if False then raise'],
['node: мест для гостей','soldo.node.pas','if guests>=FSetup.GuestLimit then','if False then'],
['sync: первый блок в списке','soldo.sync.pas','if Result[High(Result)]<>GenesisHash then Result:=Result+[GenesisHash];',''],
['sync: не те блоки','soldo.sync.pas','or (item.Block.Hash<>asked[i])','or False'],
['sync: обратно приславшему','soldo.sync.pas','if n.IsIntroduced and (n<>_Except) then','if n.IsIntroduced then'],
['sync: сколько мог насчитать','soldo.sync.pas','if not IsCountPossible(new.Count)','if False'],
['sync: больше десяти тысяч','soldo.sync.pas','if FReached<FLeader.Tip.Count then AskChain','if False then AskChain'],
['sync: обещания без имён','soldo.sync.pas','if (FNeeded=nil) and (FReached<part.Count)','if False'],
['sync: виноват и тот, кто на другой ветке','soldo.sync.pas','FPart(_From, FChain.Reason, paOtherBranch);','FPart(_From, FChain.Reason, paWrong);'],
['sync: новости после погони','soldo.sync.pas','if FChain.Tail.Height<>FStartedFrom then HasNews:=True;',''],
['net: последние слова','sldn.net.pas','isLast:=FIsHung;','isLast:=False;'],
['store: чужая сеть','soldo.store.pas','if fork<>ForkHeight then','if False then'],
# этап 6
['pool: без комиссии','soldo.pool.pas','else if (fee<LEAST_FEE) and not IsGathering(_Tx, size) then','else if False then'],
['pool: две траты одной монеты','soldo.pool.pas','if HasSpent(_Tx) then','if False then'],
['pool: повтор в кольце','soldo.pool.pas','if HasRepeatInRing(_Tx) then Exit(Refuse','if False then Exit(Refuse'],
['pool: кто платит больше','soldo.pool.pas','Exit(a.Low>b.Low)','Exit(a.Low<b.Low)'],
['pool: худший вытесняет','soldo.pool.pas','if not IsBetter(_New, items[i]) then Exit(False);',''],
['pool: четыре часа','soldo.pool.pas','limit:=LIVES;','limit:=LIVES_FROM_BLOCK;'],
['pool: уже в блоке','soldo.pool.pas','if FItems.ContainsKey(hash) or FChain.Store.FindPayment(hash, height, number) then Exit;','if FItems.ContainsKey(hash) then Exit;'],
['pool: мелочь — цифрами','soldo.pool.pas','if digits[i]<>outputs[i] then Exit;',''],
['pool: свой час в блок','soldo.pool.pas','if (_Item.Lifetime<>0) or (size+','if (size+'],
['chain: снятое не вернулось','soldo.chain.pas',"Tell(FOnReturned, returned);\r\n\tTell(FOnTaken, taken);","Tell(FOnTaken, taken);"],
['chain: принятое не ушло','soldo.chain.pas','Tell(FOnTaken, txs);',''],
['chain: проба платежа остаётся','soldo.chain.pas',"\t\t\t\traise;\r\n\t\t\tend;\r\n\tend;\r\n\tFStore.Return;\r\nend;","\t\t\t\traise;\r\n\t\t\tend;\r\n\tend;\r\n\tFStore.Keep;\r\nend;"],
['template: комиссии забыты','soldo.template.pas','Inc(fees, item.Fee);',''],
['template: ключ монеты','soldo.template.pas','for i:=1 to 3 do shared:=PointDouble(shared);','for i:=1 to 2 do shared:=PointDouble(shared);'],
['template: четверть сверху','soldo.pool.pas','most:=125*_Median div 100','most:=100*_Median div 100'],
['address: приставка','soldo.address.pas','if r.Num64<>ADDRESS_PREFIX then Exit;','r.Num64;'],
['address: проверка','soldo.address.pas','if not CompareMem(@hash, @data[size], CHECK_SIZE) then Exit;',''],
['address: лишнее в куске','soldo.address.pas','if (size<8) and (number shr (8*size)<>0) then Exit;',''],
['address: число длиннее куска','soldo.address.pas','if (product.High<>0) or (product.Low>High(UInt64)-UInt64(digit)) then Exit;',''],
['lone: терпение','soldo.lone.pas','(_Now-FSince<PATIENCE) or',''],
['lone: дважды','soldo.lone.pas','or (_Blocks<=FLeftAt)',''],
['node: платежи дальше','soldo.node.pas','if good.Txs<>nil then FSync.Tell(MSG_NEW_TXS, good.Write, _From);',''],
['node: негодных сколько угодно','soldo.node.pas','if _From.WrongTxs>WRONG_TXS then','if False then'],
['node: платежи, пока отстаём','soldo.node.pas',"if FSync.IsBusy then Exit;\r\n\tgood.Txs","good.Txs"],
['node: не спросить об очереди','soldo.node.pas',"\tFHasCaughtUp:=True;\r\n\tAskPool(_Whom);","\tFHasCaughtUp:=True;"],
['rpc: с какого часа','soldo.rpc.pas','if _Time>FUTURE_SECONDS then Dec(_Time, FUTURE_SECONDS) else _Time:=0;',''],
['rpc: ответ, пока отстаём','soldo.rpc.pas','Result:=IsTestNetwork or FNode.HasCaughtUp;','Result:=True;'],
['rpc: чужой распоряжается','soldo.rpc.pas',"if FIsPublic then _Answer.PutText('status', STATUS_PUBLIC)\r\n\telse\r\n\t\tbegin\r\n\t\t\tFHost.StopAll;","if False then _Answer.PutText('status', STATUS_PUBLIC)\r\n\telse\r\n\t\tbegin\r\n\t\t\tFHost.StopAll;"],
['http: чужая страница','sldn.http.pas',"if _Request.Headers.TryGetValue('origin', value) and","if False and _Request.Headers.TryGetValue('origin', value) and"],
['http: пароль','sldn.http.pas','or (value<>FCredentials)',''],
['http: предел тела','sldn.http.pas','or (length_>BODY_LIMIT)',''],
['store: счёт платежей','soldo.store.pas','Dec(FTxCount, Length(Result.Txs));',''],
['store: счёт до отмены','soldo.store.pas','	if FCount>0 then FTxCount:=TxCountAt(FCount-1);','','last'],
['rpc: сколько угодно монет','soldo.rpc.pas',' and (UInt64(Length(amounts))*wanted<=MOST_COINS_AT_ONCE)',''],
['chain: точка, до которой не дошли','soldo.chain.pas','CheckpointBelow(FTail.Height-1)','CheckpointBelow(FTail.Height)'],
['store: папку берут двое','soldo.store.pas','if (probe=INVALID_HANDLE_VALUE) and (GetLastError=ERROR_SHARING_VIOLATION) then','if False then'],
['settings: опечатка в имени','sldn.settings.pas','if not isKnown then Result:=Result+','if False then Result:=Result+'],
['settings: одно число','sldn.settings.pas',"place:='127.0.0.1:'+word_",'place:=word_'],
['sync: старая программа — нарушитель','soldo.sync.pas','if FChain.IsOfOldRules','if False'],
['chain: старые правила и до перехода','soldo.chain.pas','FIsOfOldRules:=IsForked(_Block.Height) and','FIsOfOldRules:='],
['node: старая программа забыта','soldo.node.pas','FOldOnes.AddOrSetValue(_Neighbour.Id, Now_+BAN);',''],
['node: старая программа в гостях','soldo.node.pas','if IsOldOne(hello.Card.Id)','if False','first'],
['node: в гостях у старой программы','soldo.node.pas','if IsOldOne(hello.Card.Id)','if False','last'],
['firewall: промежуток портов','sldn.firewall.pas','(first<=_Port) and (_Port<=last)','(first=_Port)'],
['conf: примечание в строке','sldn.conf.pas','if at>0 then SetLength(line.Name, at-1);',''],
['conf: папка та же, что у sldd','sldn.conf.pas','folder+OWN_FOLDER)','folder)'],
['conf: цепочка sldd забыта','sldn.conf.pas','if FileExists(folder+CHAIN_NAME) then','if False then'],
['adopt: не берёт','soldo.sync.pas','if FChain.Store.IsOldWaiting then FAdoption:=','if False then FAdoption:='],
['adopt: каждый раз заново','soldo.adopt.pas',"\tFChain.Store.EndOld;\r\n",''],
['adopt: о новостях молчит','soldo.sync.pas',"\t\t\t\t\tHasNews:=True;\r\n\t\t\t\tend;\r\n\t\t\tExit(True);","\t\t\t\tend;\r\n\t\t\tExit(True);"],
['adopt: конец живого файла','soldo.chainfile.pas','if FLimit>LIVE_TAIL then Dec(FLimit, LIVE_TAIL) else FLimit:=0;',''],
['adopt: прежний блок после конца','soldo.chainfile.pas',"\tFSize:=0;\r\n\tportion_","\tportion_"],
['adopt: пишет второй раз','soldo.store.pas','if (FOld<>nil) and FOld.IsLast(w)','if False'],
['adopt: сначала, а не с места','soldo.adopt.pas','source.Seek(FChain.Store.OldEnd);','source.Seek(0);'],
['store: чужому файлу верит','soldo.store.pas','if Result.Block.Hash=hash then Exit;','Exit;'],
['conf: обычные порты забыты','sldn.conf.pas',"IfThen(_Port<>'', _Port, _Usual)",'_Port'],
['conf: выключенное включено','sldn.conf.pas','Result:=MatchText(line.Value, [','Result:=True or MatchText(line.Value, ['],
['conf: открытый узел и сайты','sldn.conf.pas',"if origin='' then origin:='*';",''],
['conf: о потерянном молчит','sldn.conf.pas','if not line.IsUsed and','if False and'],
['store: пишет и после беды','soldo.store.pas','if IsSpoiled then raise EzDisk.CreateFmt(S_DISK, [FFolder, FTrouble]);',''],
['store: беда не замечена','soldo.store.pas','if IsSpoiled or not ((_Error is EzSqlite)','if True or not ((_Error is EzSqlite)'],
['store: закрывается, записав','soldo.store.pas','not IsSpoiled and (FMarks.Count=0)','(FMarks.Count=0)'],
['node: посевные всегда','soldo.node.pas','if (FriendCount=0) and (FCalls.Count=0) then CallAll(FSetup.Seeds);','CallAll(FSetup.Seeds);'],
['node: без посевных','soldo.node.pas','if (FriendCount=0) and (FCalls.Count=0) then CallAll(FSetup.Seeds);',''],
['node: имён ещё нет — всем подряд','soldo.node.pas','if FSetup.IsOnly or (FSetup.Only<>nil)','if FSetup.Only<>nil'],
['names: адреса не дошли','sldn.net.pas','FNode.Learn(FGiven.Friends+FFound[0],','FNode.Learn(FGiven.Friends,'],
['tone: тема пропала','soldo.tone.pas','_Topic:=Copy(_Text, 1, at-1);',''],
['tone: пометка на глазах','soldo.tone.pas','while NextToned(_Text, at, tone, part) do Result:=Result+part;','Result:=_Text;'],
['node: звонит себе снова и снова','soldo.node.pas','Remember(_From.Address, FId);',''],
['node: звонит соседу по всем именам','soldo.node.pas','Remember(_From.Address, n.Id);',''],
['node: одинок и молчит','soldo.node.pas','if Now_-FMet>=PATIENCE then stage:=sgAlone','if False then stage:=sgAlone'],
['log: старое не убирается','sldn.log.pas','(day<Date-FDays)','(day<Date-10*FDays)'],
['checkpoints: слишком свежая','soldo.checkpoints.pas','while height+DEPTH<_Count do','while height+DEPTH<=_Count do'],
);
my ($from, $to) = ($ARGV[0] // '') =~ /^(\d+)-(\d+)$/ ? ($1, $2) : (0, $#m);
my $project = '/z/DEV/SoldoD';
my $bds = 'C:\\Program Files (x86)\\Embarcadero\\Studio\\23.0';
$ENV{SOLDO_FIRST} = 1;	# первой неудачи довольно
local $/;
for my $i ($from .. $to) {
	next if $i > $#m;
	my ($name, $file, $was, $now, $which) = @{$m[$i]};
	my $dir = "/t/SoldoD/mut/$i";
	my $win = "T:\\SoldoD\\mut\\$i";
	system("rm -rf $dir; mkdir -p $dir/tests $dir/dcu; cp $project/soldo.*.pas $project/sldn.settings.pas $project/sldn.conf.pas $project/sldn.firewall.pas $project/sldn.names.pas $project/sldn.log.pas $project/sldn.screen.pas $project/sldn.net.pas $project/sldn.http.pas $project/sldn.miner.pas $dir/; cp $project/tests/soldotest.dpr $project/tests/soldolab.pas $project/tests/soldotown.pas $dir/tests/");

	open(my $h, '<:raw', "$dir/$file") or die "$file: $!";
	my $text = <$h>;
	close $h;
	my $count = () = $text =~ /\Q$was\E/g;
	die "$name: место найдено $count раз, поправить список\n" unless $count == 1 || ($count && $which);
	my $at = ($which // '') eq 'last' ? rindex($text, $was) : index($text, $was);
	substr($text, $at, length $was) = $now;
	open($h, '>:raw', "$dir/$file") or die "$file: $!";
	print $h $text;
	close $h;

	# пути «..\» в .dpr компилятор считает от текущей папки
	my $out = `cd $dir/tests && "/c/Program Files (x86)/Embarcadero/Studio/23.0/bin/dcc64.exe" -B -Q '-NSSystem;System.Win;Winapi' '-U$bds\\lib\\win64\\release;Z:\\DEV\\_WOW_' '-E$win' '-NU$win\\dcu' '$win\\tests\\soldotest.dpr' 2>&1`;
	if (!-e "$dir/soldotest.exe") {
		print "$i НЕ СОБРАЛОСЬ $name\n", substr($out, -300);
		next;
	}
	my $answer = `$dir/soldotest.exe 2>&1`;
	my $isNoticed = $? != 0;
	my ($first) = $answer =~ /(FAILED: [^\r\n]*|E[A-Za-z]\w+: [^\r\n]*)/;
	printf "%2d %-9s %s   [%s]\n", $i, $isNoticed ? 'замечено' : 'ПРОПУЩЕНО', $name, substr($first // '', 0, 90);
	system("rm -rf $dir");
}
