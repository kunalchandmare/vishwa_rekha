@echo off
rem Double-click to uninstall Vishwa Rekha. Asks for administrator rights.
fltmc >nul 2>&1 || (
  powershell.exe -NoProfile -Command "Start-Process -FilePath $env:ComSpec -ArgumentList '/c \"\"%~f0\"\"' -Verb RunAs"
  exit /b
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Uninstall.ps1"
echo.
pause
