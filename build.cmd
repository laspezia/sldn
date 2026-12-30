@echo off
rem build.cmd <project.dproj> [Debug|Release] [Win64|Win32] - builds without the IDE.
rem The program goes to %SLDN_OUT%; if it is not set, to the folder named in the project, and if there is no such disk, to "out" next to this file.
setlocal
if "%~1"=="" (
	echo Usage: build.cmd project.dproj [Debug^|Release] [Win64^|Win32]
	exit /b 2
)
set CFG=%~2
if "%CFG%"=="" set CFG=Debug
set PLT=%~3
if "%PLT%"=="" set PLT=Win64
if not defined SLDN_OUT if not exist Z:\_OUT\ set SLDN_OUT=%~dp0out
set PLACE=
if defined SLDN_OUT set PLACE=/p:DCC_ExeOutput="%SLDN_OUT%" /p:DCC_DcuOutput="%SLDN_OUT%\dcu"
if defined SLDN_OUT if not exist "%SLDN_OUT%\dcu" mkdir "%SLDN_OUT%\dcu"

if not defined BDS call "C:\Program Files (x86)\Embarcadero\Studio\23.0\bin\rsvars.bat" >nul
msbuild "%~f1" /t:Build /p:Config=%CFG% /p:Platform=%PLT% %PLACE% /nologo /v:minimal /clp:Summary
exit /b %ERRORLEVEL%
