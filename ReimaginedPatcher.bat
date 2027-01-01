@echo off
REM ---------------------------------------------------------------
REM  WoW Reimagined patcher: updates this client, then starts it.
REM  Lives in the "wow reimagined" folder, next to Wow.exe.
REM
REM  "ReimaginedPatcher.bat keep" holds the window open to read it.
REM ---------------------------------------------------------------
setlocal
cd /d "%~dp0"

set KEEP=0
if /i "%~1"=="keep" set KEEP=1

if not exist "Wow.exe" (
  echo.
  echo   ERROR: Wow.exe was not found in this folder.
  echo   Put both patcher files in the "wow reimagined" folder, next to Wow.exe.
  echo.
  pause
  exit /b 1
)

if not exist "reimagined-patcher.ps1" (
  echo.
  echo   ERROR: reimagined-patcher.ps1 is missing. It must sit next to this file.
  echo.
  pause
  exit /b 1
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0reimagined-patcher.ps1"
set RC=%ERRORLEVEL%

REM 0 = nothing to do, 10 = something was updated, anything else = a problem
if "%RC%"=="0"  goto launch
if "%RC%"=="10" goto updated

echo.
echo   The patcher reported a problem ^(code %RC%^). The game was not started.
echo.
pause
exit /b %RC%

:updated
echo.
echo   Update complete. Starting the game in a few seconds...
echo   ^(press a key to start now^)
timeout /t 8 >nul

:launch
if "%KEEP%"=="1" (
  echo.
  pause
)
start "" "Wow.exe"
exit /b 0
