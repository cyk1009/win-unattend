@echo off
rem ============================================================================
rem First-logon bootstrap: fetch and run install-drivers.ps1.
rem
rem THIS FILE MUST STAY PURE ASCII.
rem
rem PowerShell performs the archive download, SHA-256 verification,
rem extraction, and atomic replacement of C:\tool.
rem
rem Usage:
rem   install-drivers.cmd <deploy-base-url>
rem Example:
rem   install-drivers.cmd http://192.168.10.226:16000/user/deploy
rem ============================================================================

setlocal EnableExtensions EnableDelayedExpansion

set "LOG=C:\Windows\Temp\install-drivers.log"
set "FAILFILE=C:\Windows\Temp\install-drivers-failed.txt"
set "PSFILE=C:\Windows\Temp\install-drivers.ps1"
set "TMPFILE=%PSFILE%.tmp"
set "BASEURL=%~1"

if "%BASEURL%"=="" goto usage
if "%BASEURL:~-1%"=="/" set "BASEURL=%BASEURL:~0,-1%"

call :log "=== install-drivers bootstrap begin ==="
call :log "base = %BASEURL%"

set /a tries=0

:getps
set /a tries+=1
if exist "%PSFILE%" del /q "%PSFILE%"
if exist "%TMPFILE%" del /q "%TMPFILE%"

call :log "download install-drivers.ps1, attempt %tries%"
curl.exe --fail --silent --show-error --location --connect-timeout 10 --max-time 120 --output "%TMPFILE%" "%BASEURL%/install-drivers.ps1" 2>>"%LOG%"
if errorlevel 1 goto retry

set "PSSIZE=0"
if exist "%TMPFILE%" for %%F in ("%TMPFILE%") do set "PSSIZE=%%~zF"
if !PSSIZE! LEQ 0 goto retry

move /y "%TMPFILE%" "%PSFILE%" >nul
if errorlevel 1 goto retry

call :log "download OK, bytes=!PSSIZE!"
goto runps

:retry
if exist "%TMPFILE%" del /q "%TMPFILE%"
if %tries% GEQ 5 goto failed
timeout /t 10 /nobreak >nul
goto getps

:runps
call :log "launching PowerShell installer"
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%PSFILE%" -BaseUrl "%BASEURL%" -Dest "C:\tool" -LogPath "%LOG%"
if errorlevel 1 goto failed

call :log "PowerShell installer completed"
call :log "=== install-drivers bootstrap end ==="
exit /b 0

:usage
echo Usage: %~nx0 ^<deploy-base-url^>
echo Example:
echo   %~nx0 http://192.168.10.226:16000/user/deploy
exit /b 1

:failed
call :log "!! install-drivers failed"
> "%FAILFILE%" echo install-drivers.cmd failed. See %LOG%
echo Failed. See %LOG% 1>&2
exit /b 1

:log
>>"%LOG%" echo [%time%] %~1
echo [%time%] %~1
goto :eof
