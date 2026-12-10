@echo off
rem Ghidra GUI (GhidraMCP plugin installed: File > Configure > GhidraMCP, then Tools > GhidraMCP > Start MCP Server)
call "%~dp0_env.cmd"
start "" "%LLAMA_ROOT%\tools\ghidra\ghidraRun.bat"