@echo off
start /min "Claude Watchdog" "%ProgramFiles%\Git\bin\bash.exe" "%~dp0claude-watchdog.sh"
echo Claude watchdog を起動しました (最小化ウィンドウ)
