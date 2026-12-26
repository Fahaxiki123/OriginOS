@echo off
setlocal
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -STA -NonInteractive -ExecutionPolicy RemoteSigned -File "%~dp0Fix.ps1"
set "rc=%errorlevel%"
pause
exit /b %rc%
