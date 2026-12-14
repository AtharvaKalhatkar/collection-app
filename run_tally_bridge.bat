@echo off
REM ============================================================
REM  Tally Bridge Launcher
REM  1) Builds the Flutter web app
REM  2) Starts the local server on http://localhost:5050
REM  3) The server forwards voucher XML to Tally Prime (:9000)
REM
REM  BEFORE STARTING: In Tally Prime press F12 -> Configure ->
REM  Advanced Configuration -> Enable XML over HTTP = Yes,
REM  Port = 9000. Then restart Tally and open your company.
REM ============================================================
cd /d "%~dp0"

echo Building Flutter web app...
call flutter build web --release
if errorlevel 1 (
  echo.
  echo [ERROR] Flutter build failed. Is Flutter installed and on PATH?
  pause
  exit /b 1
)

echo.
echo Opening http://localhost:5050 in your browser...
start http://localhost:5050

echo Starting Tally bridge server (port 5050). Keep this window open.
echo Press Ctrl+C to stop.
py -3 server.py
if errorlevel 1 (
  echo.
  echo [ERROR] Could not start server.py. Is Python 3 installed?
  echo Trying plain "python"...
  python server.py
)
pause
