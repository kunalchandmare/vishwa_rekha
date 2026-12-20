@echo off
rem Double-click to install Vishwa Rekha (asks for administrator rights).
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Start-Process powershell.exe -Verb RunAs -ArgumentList '-NoProfile -ExecutionPolicy Bypass -NoExit -File \"%~dp0Install.ps1\"'"
