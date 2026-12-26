@echo off
setlocal DisableDelayedExpansion
echo Restore recorded desktop changes for the current account only.
echo Keep later edits, the manual Widgets switch, system policies, apps and encryption.
"%SystemRoot%\System32\choice.exe" /c YN /n /m "Undo desktop changes? Y = confirm, N = cancel. "
if errorlevel 3 exit /b 1
if errorlevel 2 exit /b 0
if not errorlevel 1 exit /b 1
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "%~dp0Desktop.ps1" -Stage Undo
set "rc=%errorlevel%"
pause
exit /b %rc%
