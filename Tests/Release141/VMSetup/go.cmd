@echo off
setlocal EnableExtensions EnableDelayedExpansion
if /i not "%SystemDrive%"=="X:" goto notpe
if /i not "%SystemRoot%"=="X:\Windows" goto notpe
if /i not "%CD%"=="X:\sources" goto notpe
if not exist X:\Windows\System32\reg.exe goto notpe
X:\Windows\System32\reg.exe query HKLM\SYSTEM\CurrentControlSet\Control\MiniNT >nul 2>&1
if errorlevel 1 goto notpe
set "guest="
for /f "tokens=1,2,*" %%A in ('X:\Windows\System32\reg.exe query HKLM\HARDWARE\DESCRIPTION\System\BIOS /v SystemManufacturer 2^>nul') do if /i "%%A"=="SystemManufacturer" if /i "%%B"=="REG_SZ" if /i "%%C"=="QEMU" set "guest=yes"
if not defined guest goto notvm
if /i "%~d0"=="X:" goto wrongcd
if /i not "%~dp0"=="%~d0\" goto wrongcd
if not exist "%~dp0VM141.TAG" goto wrongcd
set "tag="
set /p "tag="<"%~dp0VM141.TAG"
if not "!tag!"=="FahaOS.VMSetup.1.4.1.B42A9011" goto wrongcd
set "labelok="
for /f "delims=" %%L in ('vol %~d0 2^>nul') do (
    set "line=%%L"
    if not "!line:FAHATM141=!"=="!line!" set "labelok=yes"
)
if not defined labelok goto wrongcd
set "count=0"
for %%D in (A B C D E F G H I J K L M N O P Q R S T U V W Y Z) do if /i not "%%D:"=="%~d0" if exist "%%D:\sources\install.wim" call :candidate %%D:
if not "%count%"=="1" goto wrongsource
set "lab=HKLM\SYSTEM\Setup\LabConfig"
call :enable BypassTPMCheck
if errorlevel 1 goto tpmfailed
call :enable BypassSecureBootCheck
if errorlevel 1 goto sbfailed
echo QEMU WinPE verification complete. Returning to Windows Setup.
exit 0

:candidate
if not exist "%1\setup.exe" exit /b 0
if exist "%1\FahaOS\FahaOS.exe" exit /b 0
if exist "%1\sources\$OEM$\$1\Program Files\FahaOS\FahaOS.exe" exit /b 0
if exist "%1\sources\$OEM$\$1\ProgramData\Microsoft\Windows\Start Menu\Programs\FahaOS.lnk" exit /b 0
if not exist "%1\sources\boot.wim" exit /b 0
if not exist "%1\sources\EI.cfg" exit /b 0
if not exist "%1\autounattend.xml" exit /b 0
for %%F in ("%1\sources\install.wim") do if not "%%~zF"=="7667234946" exit /b 0
set "private=%1\sources\$OEM$\$1\Program Files\FahaOS\Personal"
if not exist "!private!\Setup.ps1" exit /b 0
if not exist "!private!\Readme.md" exit /b 0
if not exist "!private!\Desktop.ps1" exit /b 0
if not exist "!private!\Restore-EdgePolicies.cmd" exit /b 0
if not exist "!private!\WidgetFix\Fix.ps1" exit /b 0
for %%F in ("!private!\WidgetFix\Fix.ps1") do if not "%%~zF"=="4391" exit /b 0
for %%F in ("!private!\Restore-EdgePolicies.cmd") do if not "%%~zF"=="340" exit /b 0
if not exist "!private!\Personal.id" exit /b 0
if not exist "!private!\Apply-Desktop.cmd" exit /b 0
if not exist "!private!\Undo-Desktop.cmd" exit /b 0
for %%F in ("!private!\Personal.id") do if not "%%~zF"=="21" exit /b 0
for %%F in ("!private!\Undo-Desktop.cmd") do if %%~zF LSS 1 exit /b 0
set "identity="
set /p "identity="<"!private!\Personal.id"
if not "!identity!"=="FahaOS.Personal.1.4.1" exit /b 0
set /a count+=1 >nul
exit /b 0

:enable
X:\Windows\System32\reg.exe add "%lab%" /v %1 /t REG_DWORD /d 1 /f >nul
if errorlevel 1 exit /b 1
for /f "tokens=1,2,*" %%A in ('X:\Windows\System32\reg.exe query "%lab%" /v %1 2^>nul') do if /i "%%A"=="%1" if /i "%%B"=="REG_DWORD" if /i "%%C"=="0x1" exit /b 0
exit /b 1

:notpe
echo STOP: Open Shift+F10 from the X:\sources Windows Setup screen.
exit /b 1
:notvm
echo STOP: QEMU firmware manufacturer was not confirmed.
exit /b 1
:wrongcd
echo STOP: Use the original FAHATM141 helper CD.
exit /b 1
:wrongsource
echo STOP: Expected one FahaOS 1.4.1 Personal installer. Found %count%.
exit /b 1
:tpmfailed
echo STOP: Temporary WinPE TPM setting could not be verified.
exit /b 1
:sbfailed
echo STOP: Temporary WinPE Secure Boot setting could not be verified.
exit /b 1
