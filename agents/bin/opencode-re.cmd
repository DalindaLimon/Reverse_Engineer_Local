@echo off
rem OpenCode with reverse-engineering MCP tools (Ghidra, radare2; x64dbg/IDA off by default in opencode-re.json)
call "%~dp0_env.cmd"
set "OPENCODE_CONFIG=%LLAMA_ROOT%\agents\opencode-re.json"
call "%LLAMA_ROOT%\agents\node\opencode.cmd" %*