# sldn - a node of Soldo in Delphi

Soldo (SLD) is a coin of the CryptoNote family. Its main node is `sldd`, written in C++: [laspezia/sld](https://github.com/laspezia/sld). This is another node, written from scratch in Delphi, so that it can be read and
understood. The rules of the network are the same, and the answers of the two are compared bit by bit.

**It is new, and the network still stands on `sldd`.** It has been connecting to the live network since January 1, 2027. It takes the chain from other nodes, checks everything in it, keeps it, chooses between branches, passes payments on,
answers wallets, mines and works as a Windows service.

# Read the documents below to start

| English | По-русски |
|---|---|
| [How a node works](https://github.com/laspezia/DOC/blob/main/how-the-node-works-EN.md) | [Как работает узел](https://github.com/laspezia/DOC/blob/main/how-the-node-works-RU.md) |
| [The file of settings, several nodes on one computer](https://github.com/laspezia/DOC/blob/main/settings-sldn-EN.md) | [Файл настроек, несколько узлов на одном компьютере](https://github.com/laspezia/DOC/blob/main/settings-sldn-RU.md) |

All the documents of Soldo: [laspezia/DOC](https://github.com/laspezia/DOC). The comments in the code are in Russian.

# Building

Delphi 12, Windows x64, nothing else is needed:

    .\build.cmd sldn.dproj Release

The program is in the folder `out`. Started without any words, it is the node: it opens the chain, connects to the others and takes commands in the same window, `help` lists them. At the first start it makes a file of settings with explanations,
`INI\sldn.ini` next to itself: write the folder for the chain into it, `[node] folder`. If there is an `sldd` on the computer, name its folder too, `[chain] folder`: the blocks are taken from it, without downloading them. If there is an `sldd.conf` next to the
program, the values come from there.

# Checks

    .\tests\make.cmd soldotest
    .\out\soldotest

It takes about a minute. The right answers to 52 thousand questions have been taken from the code of the C++ node, `tests\oracle` tells how.

The scripts in `tools` start real nodes on this computer: several nodes of one program (`many-test.ps1`), this node between two of C++ (`net-test.ps1`), a wallet and a miner (`wallet-test.ps1`), Windows services (`service-test.ps1`), half an hour of
work under rubbish (`long-test.ps1`), the rule in the Windows firewall (`firewall-test.ps1`), a node in a real console window (`console-test.ps1`). The paths at their beginning are those of the author's computer.

# Licence

MIT, see `COPYING`.
