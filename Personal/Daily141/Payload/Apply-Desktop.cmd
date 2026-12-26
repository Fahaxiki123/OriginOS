@echo off
setlocal DisableDelayedExpansion
echo Apply desktop preferences from Faha.json to the current account only.
echo Adds missing preferences and US English to a Pinyin-only profile. Existing custom values are kept.
echo Back up current values first. Keep policies. Do not run as administrator.
echo Existing records are not replayed. Use Undo-Desktop.cmd to undo these changes.
echo Check the search icon and Widgets in Settings - Personalization - Taskbar.
"%SystemRoot%\System32\choice.exe" /c YN /n /m "Apply desktop preferences? Y = confirm, N = cancel. "
if errorlevel 3 exit /b 1
if errorlevel 2 exit /b 0
if not errorlevel 1 exit /b 1
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "%~dp0Desktop.ps1" -Stage Enroll
set "rc=%errorlevel%"
pause
exit /b %rc%
