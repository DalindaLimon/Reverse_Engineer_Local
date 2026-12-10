@echo off
title Local LLM installer
rem Double-click to install (or repair) everything into this folder. Extra options: see install.ps1 or README.md.
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1" %*
echo.
pause
