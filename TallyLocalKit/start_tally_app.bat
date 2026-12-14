@echo off
REM ============================================================
REM  Tally Local App Launcher (no Flutter needed)
REM  Starts server.py on http://localhost:5050 and opens the
REM  app in your browser. Voucher XML is forwarded to Tally
REM  Prime (127.0.0.1:9000) on THIS machine.
REM
REM  BEFORE STARTING: In Tally Prime press F12 -> Configure ->
REM  Advanced Configuration -> Enable XML over HTTP = Yes,
REM  Port = 9000. Restart Tally and open your company
REM  (Purva Enterprises / Manas Sales) before sending vouchers.
REM ============================================================
cd /d "%~dp0"

echo Starting Tally bridge server (port 5050)...
start "Tally Bridge Server" py -3 server.py
if errorlevel 1 (
  echo [WARN] "py" launcher failed, trying "python"...
  start "Tally Bridge Server" python server.py
)

echo Waiting for server...
ping 127.0.0.1 -n 3 >nul

echo Opening http://localhost:5050 ...
start http://localhost:5050

echo.
echo App is running. Keep the "Tally Bridge Server" window open
echo while sending vouchers to Tally. Close that window to stop.
pause
