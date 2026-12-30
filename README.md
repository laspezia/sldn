# sldn - a node of Soldo in Delphi

Soldo (SLD) is a coin of the CryptoNote family. Its main node is `sldd`, written in C++: [laspezia/sld](https://github.com/laspezia/sld). This is another node, written from scratch in Delphi, so that it can be read and
understood. The rules of the network are the same, and the answers of the two are compared bit by bit.

**It is still being worked on. Do not use it instead of `sldd`:** it does not connect to the live network yet, only to nodes on the same computer. For now it reads the chain, checks everything in it, keeps it, chooses
between branches, passes payments on, answers wallets and mines in a test network.

# Read the documents below to start

| English | По-русски |
|---|---|
| [How a node works](https://github.com/laspezia/DOC/blob/main/how-the-node-works-EN.md) | [Как работает узел](https://github.com/laspezia/DOC/blob/main/how-the-node-works-RU.md) |
| [The file of settings, several nodes on one computer](https://github.com/laspezia/DOC/blob/main/settings-sldn-EN.md) | [Файл настроек, несколько узлов на одном компьютере](https://github.com/laspezia/DOC/blob/main/settings-sldn-RU.md) |

All the documents of Soldo: [laspezia/DOC](https://github.com/laspezia/DOC). The comments in the code are in Russian.

# Building

Delphi 12, Windows x64, nothing else is needed:

    .\build.cmd sldn.dproj Release

The program is in the folder `out`. `sldn help` lists the commands. At the first start the program makes a file of settings with explanations, `INI\sldn.ini`
next to itself: write the folder for the chain into it.

# Checks

    .\tests\make.cmd soldotest
    .\out\soldotest

It takes about half a minute. The right answers to 52 thousand questions have been taken from the code of the C++ node, `tests\oracle` tells how.

# Licence

MIT, see `COPYING`.
