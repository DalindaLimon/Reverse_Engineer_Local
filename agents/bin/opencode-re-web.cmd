@echo off
rem OpenCode web UI with reverse-engineering tools on http://127.0.0.1:4097 - project = current folder
call "%~dp0_env.cmd"
set "OPENCODE_CONFIG=%LLAMA_ROOT%\agents\opencode-re.json"
call "%LLAMA_ROOT%\agents\node\opencode.cmd" web --port 4097 %*