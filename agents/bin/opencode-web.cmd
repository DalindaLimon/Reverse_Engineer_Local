@echo off
rem OpenCode web UI (coding) on http://127.0.0.1:4096 - project = current folder
call "%~dp0_env.cmd"
set "OPENCODE_CONFIG=%LLAMA_ROOT%\agents\opencode-code.json"
call "%LLAMA_ROOT%\agents\node\opencode.cmd" web --port 4096 %*