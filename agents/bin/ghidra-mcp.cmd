@echo off
rem Headless Ghidra + GhidraMCP on 127.0.0.1:8089 for the RE agent. Close the window to stop.
call "%~dp0_env.cmd"
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%LLAMA_ROOT%\agents\ghidra-headless.ps1" %*