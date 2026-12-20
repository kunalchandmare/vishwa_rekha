@echo off
rem Double-click to remove Vishwa Rekha (asks for administrator rights).
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Start-Process powershell.exe -Verb RunAs -ArgumentList '-NoProfile -ExecutionPolicy Bypass -NoExit -File \"%~dp0Uninstall.ps1\"'"
