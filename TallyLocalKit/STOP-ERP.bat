@echo off
REM Stops the Purva ERP server started by START-ERP.bat
taskkill /F /FI "WINDOWTITLE eq Purva ERP Server*" >nul 2>&1
echo Purva ERP stopped.
timeout /t 3 >nul
