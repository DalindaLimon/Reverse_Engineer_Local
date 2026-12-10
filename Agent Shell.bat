@echo off
rem Opens a terminal with the local AI agents and RE tools on PATH. Nothing is added to the system PATH.
call "%~dp0agents\bin\_env.cmd"
title Agent Shell
if not "%~1"=="" cd /d "%~1"
echo.
echo   Agent Shell  (start LLM Server.bat first so the model is loaded)
echo.
echo   opencode      coding agent (OpenCode)
echo   opencode-re   reverse-engineering agent (OpenCode + Ghidra + radare2 tools)
echo   qwen          Qwen Code agent
echo   ghidra-mcp    start headless Ghidra for the RE agent (keep that window open)
echo   ghidra        Ghidra GUI      x64dbg   debugger      r2   radare2
echo.
echo   Run agents inside the folder you want them to work on (cd there first).
echo.
cmd /k