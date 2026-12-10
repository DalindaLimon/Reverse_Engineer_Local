@echo off
rem OpenCode coding agent on the local model (no RE tools loaded)
call "%~dp0_env.cmd"
set "OPENCODE_CONFIG=%LLAMA_ROOT%\agents\opencode-code.json"
call "%LLAMA_ROOT%\agents\node\opencode.cmd" %*