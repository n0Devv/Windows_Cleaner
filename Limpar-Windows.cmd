@echo off
rem Abre a interface visual da limpeza do Windows.
rem Uso: duplo clique, ou "Limpar-Windows.cmd cli" para a versao de terminal.
setlocal
cd /d "%~dp0"

if /i "%~1"=="cli" goto terminal

start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -Sta -File "%~dp0Limpar-Windows-GUI.ps1"
goto :eof

:terminal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Limpar-Windows.ps1"
echo.
pause
