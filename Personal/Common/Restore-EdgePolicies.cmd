@echo off
setlocal DisableDelayedExpansion
chcp 65001 >nul
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -STA -NonInteractive -ExecutionPolicy RemoteSigned -File "%~dp0WidgetFix\Policy.ps1" -Mode RestoreEdge
set "rc=%errorlevel%"
if not "%rc%"=="0" echo [FahaOS] Exit code %rc%
pause
exit /b %rc%
