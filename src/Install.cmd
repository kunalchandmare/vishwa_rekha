@echo off
rem Double-click to install Vishwa Rekha. Asks for administrator rights.
fltmc >nul 2>&1 || (
  powershell.exe -NoProfile -Command "Start-Process -FilePath $env:ComSpec -ArgumentList '/c \"\"%~f0\"\"' -Verb RunAs"
  exit /b
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Install.ps1"
echo.
pause
