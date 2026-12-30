@echo off
rem make.cmd <name> - builds a test that has no .dproj: tests\<name>.dpr. It goes to %SLDN_OUT%; if it is not set, to T:\#_Trash, and if there is no such folder, to "out" of the project.
setlocal
if "%~1"=="" (
	echo Usage: make.cmd test-name
	exit /b 2
)
if not defined SLDN_OUT set SLDN_OUT=T:\#_Trash
if not exist "%SLDN_OUT%\" set SLDN_OUT=%~dp0..\out
if not exist "%SLDN_OUT%\DCU" mkdir "%SLDN_OUT%\DCU"
if not defined BDS call "C:\Program Files (x86)\Embarcadero\Studio\23.0\bin\rsvars.bat" >nul
dcc64 -B -Q -$D+ -NSSystem;System.Win;Winapi;Data;Data.Win;Vcl -U"%BDS%\lib\win64\release;%WOW%;%~dp0..\wow;%~dp0.." -E"%SLDN_OUT%" -NU"%SLDN_OUT%\DCU" "%~dp0%~1.dpr"
exit /b %ERRORLEVEL%
