@echo off
rem Puts this install's agents and tools first on PATH, and keeps all their data inside the install folder.
rem Nothing is added to the system PATH. LLAMA_ROOT = the install folder (two levels up from here).
for %%I in ("%~dp0..\..") do set "LLAMA_ROOT=%%~fI"
set "LLAMA_AGENTS=%LLAMA_ROOT%\agents"
set "PATH=%LLAMA_ROOT%\agents\bin;%LLAMA_ROOT%\agents\node;%LLAMA_ROOT%\agents\venv\Scripts;%LLAMA_ROOT%\tools\node;%LLAMA_ROOT%\tools\jdk\bin;%LLAMA_ROOT%\tools\radare2\bin;%PATH%"
if exist "%LLAMA_ROOT%\tools\jdk\bin\java.exe" set "JAVA_HOME=%LLAMA_ROOT%\tools\jdk"
set "XDG_CONFIG_HOME=%LLAMA_ROOT%\agents\home\config"
set "XDG_DATA_HOME=%LLAMA_ROOT%\agents\home\data"
set "XDG_STATE_HOME=%LLAMA_ROOT%\agents\home\state"
set "XDG_CACHE_HOME=%LLAMA_ROOT%\agents\home\cache"
set "UV_CACHE_DIR=%LLAMA_ROOT%\agents\.uv-cache"
set "npm_config_cache=%LLAMA_ROOT%\agents\.npm-cache"
