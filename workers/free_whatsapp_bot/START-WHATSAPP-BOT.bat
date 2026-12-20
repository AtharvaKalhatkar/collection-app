@echo off
title Purva Free WhatsApp Receipt Bot
cd /d "%~dp0"
echo ===================================================
echo   Purva Free WhatsApp Auto-Receipt Bot (Wi-Fi / PC)
echo   WARNING: Use a spare secondary WhatsApp number!
echo ===================================================
where node >nul 2>nul
if %ERRORLEVEL% NEQ 0 (
  echo [ERROR] Node.js is not installed. Download LTS from https://nodejs.org
  pause
  exit /b 1
)
if not exist "node_modules" (
  echo Installing dependencies first time...
  call npm install
)
echo Opening QR screen at http://localhost:8787/qr ...
start "" "http://localhost:8787/qr"
echo Bot is starting. Keep this window open while collecting payments.
node whatsapp_bot_server.js
pause
