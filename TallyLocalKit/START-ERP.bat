@echo off
REM ============================================================
REM  Purva ERP - Desktop billing launcher (Windows)
REM  No Flutter SDK and no Python installation needed: this
REM  folder carries its own runtime\python.
REM
REM  Double-click this file. It starts the ERP on
REM  http://localhost:5050 and opens it in an app window
REM  (no address bar, like a desktop program).
REM
REM  This laptop needs internet: bills and stock sync to the
REM  office database (Supabase) and are cached locally.
REM  To also push vouchers into Tally Prime: in Tally
REM  press F12 -> Configure -> Advanced Configuration -> enable
REM  HTTP XML, Port 9000. To stop the ERP, close the black
REM  "Purva ERP Server" window (or run STOP-ERP.bat).
REM ============================================================
cd /d "%~dp0"

set "PYEXE=runtime\python\python.exe"
if not exist "%PYEXE%" set "PYEXE=python"

echo Starting Purva ERP (billing) on port 5050...
start "Purva ERP Server" /min "%PYEXE%" server.py

echo Waiting for the server...
ping 127.0.0.1 -n 4 >nul

echo Opening the ERP in an app window...
set "EDGE=%ProgramFiles(x86)%\Microsoft\Edge\Application\msedge.exe"
if not exist "%EDGE%" set "EDGE=%ProgramFiles%\Microsoft\Edge\Application\msedge.exe"
if exist "%EDGE%" (
  start "" "%EDGE%" --app=http://localhost:5050/
) else if exist "%ProgramFiles%\Google\Chrome\Application\chrome.exe" (
  start "" "%ProgramFiles%\Google\Chrome\Application\chrome.exe" --app=http://localhost:5050/
) else (
  start http://localhost:5050
)

echo.
echo The ERP is running in its own window. Keep the black
echo "Purva ERP Server" window open (it can stay minimised).
echo Close that window to stop the ERP.
timeout /t 10 >nul
