@echo off
setlocal
cd /d "%~dp0"

echo ==========================================================
echo  Purva ERP - build the Windows .exe (release)
echo ==========================================================
echo.

where flutter >nul 2>nul
if errorlevel 1 goto no_flutter

echo [1/3] Getting packages...
call flutter pub get
if errorlevel 1 goto failed

echo.
echo [2/3] Building release (2-5 minutes the first time)...
call flutter build windows --release
if errorlevel 1 goto vs_missing

echo.
echo [3/3] Packing the app folder into one zip...
set "APP_DIR="
set "EXE_NAME=PurvaEnterprises.exe"
for /f "delims=" %%D in ('dir /s /b "build\windows\PurvaEnterprises.exe" 2^>nul') do set "APP_DIR=%%~dpD"
if not defined APP_DIR (
  set "EXE_NAME=daily_collection_app.exe"
  for /f "delims=" %%D in ('dir /s /b "build\windows\daily_collection_app.exe" 2^>nul') do set "APP_DIR=%%~dpD"
)
if not defined APP_DIR goto no_exe

set "ZIP=%~dp0PurvaERP-Windows.zip"
if exist "%ZIP%" del "%ZIP%"
powershell -NoProfile -Command "Compress-Archive -Path '%APP_DIR%*' -DestinationPath '%ZIP%' -Force"
if errorlevel 1 goto failed

echo.
echo ==========================================================
echo  Done.
echo  App folder    : %APP_DIR%
echo  Double-click  : %APP_DIR%%EXE_NAME%
echo  Copyable zip  : %ZIP%
echo ==========================================================
echo.
echo The .exe only runs with the rest of its folder next to it:
echo copy the zip, unzip it on any Windows laptop, then
echo double-click %EXE_NAME%.
pause
exit /b 0

:no_flutter
echo [X] Flutter is not installed, or not on PATH.
echo     Install it once (free): https://docs.flutter.dev/get-started/install/windows
echo     Then open a NEW Command Prompt and run this file again.
pause
exit /b 1

:vs_missing
echo.
echo [X] The build failed. On a fresh Windows PC the usual cause is a missing
echo     C++ compiler. Install Visual Studio Build Tools once (free):
echo     https://visualstudio.microsoft.com/visual-cpp-build-tools/
echo     Tick the "Desktop development with C++" workload, install, then
echo     run this file again.
pause
exit /b 1

:no_exe
echo [X] The build reported success but no .exe was found under build\windows.
echo     Look for daily_collection_app.exe in build\windows\x64\runner\Release\
pause
exit /b 1

:failed
echo [X] Something failed. See the messages above.
pause
exit /b 1
