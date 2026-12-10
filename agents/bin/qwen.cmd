@echo off
rem Qwen Code agent on the local model
call "%~dp0_env.cmd"
set "OPENAI_BASE_URL=http://127.0.0.1:8080/v1"
set "OPENAI_API_KEY=local"
set "OPENAI_MODEL=qwen4-35b-a3b"
call "%LLAMA_ROOT%\agents\node\qwen.cmd" %*