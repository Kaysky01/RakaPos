@echo off
rem Pasang / perbarui Server Lokal RAKA POS: cukup klik dua kali. Izin Administrator diminta otomatis.
net session >nul 2>&1
if errorlevel 1 (
  powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
  exit /b
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0pasang.ps1"
