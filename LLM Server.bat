@echo off
rem Starts the local LLM: control panel (http://localhost:8079) + model server.
rem Close this window and everything shuts down: panel, model, VRAM, RAM.
rem   "LLM Server.bat" nomodel   -> open the panel without loading the model
title Local LLM
set "ARGS="
if /i "%~1"=="nomodel" set "ARGS=-NoModel"
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0panel.ps1" %ARGS%
