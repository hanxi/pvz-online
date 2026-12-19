@echo off
setlocal
cd /d "%~dp0" || exit /b 1

rem Local Windows build first, then the Nightly MSVC build, then a portable package layout.
set "ENGINE=3rd\soluna\bin\windows\release\soluna.exe"
if not exist "%ENGINE%" set "ENGINE=3rd\soluna\bin\msvc\release\soluna.exe"
if not exist "%ENGINE%" set "ENGINE=soluna.exe"
if not exist "%ENGINE%" (
	echo [PVZ] Engine not found: 3rd\soluna\bin\windows\release\soluna.exe
	echo [PVZ] Run "make engine" in Git Bash, or download the Windows Nightly package.
	exit /b 1
)

if not exist "build\atlas\battle_00.dl" echo [PVZ] Warning: runtime assets missing, run "make data assets" first.
if not exist "build\lib\pvzmat.dll" echo [PVZ] Warning: pvzmat.dll missing, run "make engine" first.

rem main.game keys are not command-line args, so override the engine default cpath.
set "CPATH=./?.dll;./build/lib/?.dll;./3rd/soluna/bin/windows/release/?.dll;./3rd/soluna/bin/msvc/release/?.dll"
"%ENGINE%" main.game "cpath=%CPATH%" %*
exit /b %ERRORLEVEL%
