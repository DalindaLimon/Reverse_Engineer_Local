@echo off
rem x64dbg with the MCP plugin (enable "x64dbg" in agents\opencode-re.json to use it from the agent)
call "%~dp0_env.cmd"
start "" "%LLAMA_ROOT%\tools\x64dbg\release\x96dbg.exe"