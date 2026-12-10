<#
.SYNOPSIS
  Installs Local LLM into this folder: llama.cpp, the model, coding agents and reverse-engineering tools.

.DESCRIPTION
  Everything goes inside this folder (private copies of Node.js, Java, Python and uv included); nothing is added
  to the system PATH, nothing starts with Windows. Safe to run again: finished parts are skipped, interrupted
  downloads resume, and the generated configs are rewritten (so re-run it after moving the folder).

.EXAMPLE
  .\install.ps1                       # asks what to install
  .\install.ps1 -Yes                  # everything, no questions
  .\install.ps1 -Yes -NoRE            # model + coding agents, no reverse-engineering tools
  .\install.ps1 -NoModel              # skip the 36 GB model download (e.g. to copy it in yourself)
  .\install.ps1 -Update               # newest OpenCode / Qwen Code; also re-installs llama.cpp if -LlamaTag changed
#>
param(
    [switch]$Yes,                   # don't ask: install everything not excluded below
    [switch]$NoModel,               # skip the model download
    [switch]$NoAgents,              # skip the coding agents (Node.js, OpenCode, Qwen Code)
    [switch]$NoRE,                  # skip the reverse-engineering tools (Java, Ghidra, radare2, x64dbg, MCP bridges)
    [switch]$NoShortcuts,           # don't create desktop / Start menu shortcuts
    [switch]$Update,                # update the agents to their newest versions, re-install llama.cpp if the tag differs
    [string]$LlamaTag = 'b13083'    # llama.cpp release; this one is tested with the flags in config.ps1
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'      # Invoke-WebRequest is very slow with the progress bar on PS 5.1
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$Root = $PSScriptRoot
$Dl   = "$Root\dl"

# ---------- pinned versions (tested together) ----------
$V = @{
    LlamaZip    = "https://github.com/ggml-org/llama.cpp/releases/download/$LlamaTag/llama-$LlamaTag-bin-win-cuda-13.5-x64.zip"
    CudartZip   = "https://github.com/ggml-org/llama.cpp/releases/download/$LlamaTag/cudart-llama-bin-win-cuda-13.5-x64.zip"
    ModelRepo   = 'unsloth/Qwen4-35B-A3B-GGUF'
    ModelDir    = 'UD-Q4_K_XL'
    ModelFiles  = @('Qwen4-35B-A3B-UD-Q4_K_XL-00001-of-00002.gguf', 'Qwen4-35B-A3B-UD-Q4_K_XL-00002-of-00002.gguf')
    OpenCode    = 'opencode-ai@1.19.6'
    QwenCode    = '@qwen-code/qwen-code@0.29.7'
    Ghidra      = 'https://github.com/NationalSecurityAgency/ghidra/releases/download/Ghidra_12.2_build/ghidra_12.2_PUBLIC_20261016.zip'
    GhidraMcp   = 'https://github.com/bethington/ghidra-mcp/releases/download/v7.1.0'
    GhidraMcpV  = '7.1.0'
    Jdk         = 'https://api.adoptium.net/v3/binary/latest/25/ga/windows/x64/jdk/hotspot/normal/eclipse'
    Uv          = 'https://github.com/astral-sh/uv/releases/latest/download/uv-x86_64-pc-windows-msvc.zip'
    Radare2     = 'https://github.com/radareorg/radare2/releases/download/6.2.6/radare2-6.2.6-w64.zip'
    R2Mcp       = 'https://github.com/radareorg/radare2-mcp/releases/download/1.9.0/r2mcp-windows.zip'
    X64dbg      = 'https://github.com/x64dbg/x64dbg/releases/download/2026.05.27/snapshot_2026-05-27_12-11.zip'
    X64dbgMcp   = 'https://github.com/Wasdubya/x64dbgMCP/releases/download/build1.1'
    IdaMcp      = 'https://github.com/mrexodia/ida-pro-mcp/archive/refs/heads/main.zip'
}
if ($Update) { $V.OpenCode = 'opencode-ai@latest'; $V.QwenCode = '@qwen-code/qwen-code@latest' }

# ---------- helpers ----------
function Say([string]$msg, [string]$color = 'Gray') { Write-Host $msg -ForegroundColor $color }
function Step([string]$msg) { Write-Host ''; Write-Host "== $msg" -ForegroundColor Cyan }
function Ask([string]$question, [bool]$default = $true) {
    if ($Yes) { return $default }
    $hint = if ($default) { '[Y/n]' } else { '[y/N]' }
    $a = Read-Host "$question $hint"
    if ([string]::IsNullOrWhiteSpace($a)) { return $default }
    return $a.Trim().ToLower().StartsWith('y')
}
function Get-File([string]$url, [string]$out) {
    # curl.exe ships with Windows 10 1803+; -C - resumes an interrupted download
    New-Item -ItemType Directory -Force (Split-Path $out) | Out-Null
    & curl.exe -L --fail --retry 3 --retry-delay 3 -C - --progress-bar -o $out $url
    if ($LASTEXITCODE -ne 0) { throw "Download failed ($LASTEXITCODE): $url" }
}
function Expand-Zip([string]$zip, [string]$dest) {
    New-Item -ItemType Directory -Force $dest | Out-Null
    & tar.exe -xf $zip -C $dest                   # much faster than Expand-Archive for big archives
    if ($LASTEXITCODE -ne 0) { Expand-Archive $zip $dest -Force }
}
# Download a zip whose content is one top folder, and install that folder as $dest.
function Install-ZipFolder([string]$url, [string]$dest, [string]$name) {
    if (Test-Path $dest) { Say "  ${name}: already installed"; return }
    Say "  ${name}: downloading..."
    $zip = "$Dl\$name.zip"; $tmp = "$Dl\$name.x"
    Get-File $url $zip
    if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force }
    Expand-Zip $zip $tmp
    $top = @(Get-ChildItem $tmp)
    $src = if ($top.Count -eq 1 -and $top[0].PSIsContainer) { $top[0].FullName } else { $tmp }
    Move-Item $src $dest
    if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force }
    Remove-Item $zip -Force
    Say "  ${name}: installed" 'Green'
}
function Invoke-Checked([scriptblock]$block, [string]$what) {
    & $block
    if ($LASTEXITCODE -ne 0) { throw "$what failed (exit code $LASTEXITCODE)" }
}

# ---------- checks ----------
Say ''
Say '  Local LLM installer' 'White'
Say "  Install folder: $Root"
if (-not [Environment]::Is64BitOperatingSystem) { throw 'A 64-bit Windows is required.' }
foreach ($t in 'curl.exe', 'tar.exe') { if (-not (Get-Command $t -ErrorAction SilentlyContinue)) { throw "$t not found. Windows 10 (1803) or newer is required." } }
Get-ChildItem $Root -Recurse -Include *.ps1, *.bat, *.cmd, *.html -ErrorAction SilentlyContinue | Unblock-File -ErrorAction SilentlyContinue

$smi = Get-Command nvidia-smi.exe -ErrorAction SilentlyContinue
if ($smi) {
    $gpu = (& $smi.Source --query-gpu=name,memory.total,driver_version --format=csv,noheader | Select-Object -First 1)
    Say "  GPU: $gpu"
} else {
    Say '  No NVIDIA GPU found (nvidia-smi is missing). This setup uses the CUDA build of llama.cpp and needs an NVIDIA GPU' 'Yellow'
    Say '  with a current driver. It is tuned for 12 GB of VRAM and 32 GB of RAM.' 'Yellow'
    if (-not (Ask 'Continue anyway?' $false)) { return }
}
$ramGB = [math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB)
Say "  RAM: $ramGB GB"
if ($ramGB -lt 24) { Say '  Less than 24 GB of RAM: the model will be slow (it streams from disk). 32 GB is recommended.' 'Yellow' }

# ---------- choices ----------
$modelDir = "$Root\models\Qwen4-35B-A3B"
$haveModel = -not ($V.ModelFiles | Where-Object { -not (Test-Path "$modelDir\$_") })
$doModel  = -not $NoModel  -and ($haveModel -or (Ask 'Download the model, Qwen4-35B-A3B (36 GB)?'))
$doAgents = -not $NoAgents -and (Ask 'Install the coding agents (OpenCode, Qwen Code; about 0.5 GB)?')
$doRE     = -not $NoRE     -and (Ask 'Install the reverse-engineering tools (Ghidra, Java, radare2, x64dbg, MCP bridges; about 3 GB)?')
$doLinks  = -not $NoShortcuts -and (Ask 'Create "LLM Server" and "LLM Guide" shortcuts on the desktop and in the Start menu?')

$needGB = 2 + $(if ($doModel -and -not $haveModel) { 37 } else { 0 }) + $(if ($doAgents) { 1 } else { 0 }) + $(if ($doRE) { 4 } else { 0 })
$drive = Get-PSDrive ((Get-Item $Root).PSDrive.Name)
$freeGB = [math]::Round($drive.Free / 1GB)
Say "  Free space on $($drive.Name): $freeGB GB (this install needs up to $needGB GB)"
if ($freeGB -lt $needGB) { throw "Not enough free space on $($drive.Name):. Free up some space or move this folder to a bigger drive." }
if ($drive.Name -eq 'C' -and $doModel) { Say '  Tip: an SSD helps a lot. The model reads part of itself from disk while it works.' }

New-Item -ItemType Directory -Force "$Root\bin", "$Root\models", "$Root\logs", "$Root\work", "$Root\tools", "$Root\agents", $Dl | Out-Null
$env:PATH = "$Root\tools\node;$Root\tools\jdk\bin;$Root\tools\uv;$env:PATH"

# ---------- llama.cpp ----------
Step "llama.cpp $LlamaTag (CUDA 13.5 build)"
$verFile = "$Root\bin\VERSION.txt"
$haveTag = if (Test-Path $verFile) { (Get-Content $verFile -Raw).Trim() } else { '' }
if ((Test-Path "$Root\bin\llama-server.exe") -and $haveTag -eq $LlamaTag) {
    Say "  already installed"
} else {
    Get-Process llama-server -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$Root\*" } |
        ForEach-Object { throw 'llama-server is running. Close the LLM Server window first.' }
    Say '  downloading...'
    Get-File $V.LlamaZip "$Dl\llama.zip"
    Get-File $V.CudartZip "$Dl\cudart.zip"
    Expand-Zip "$Dl\llama.zip" "$Root\bin"
    Expand-Zip "$Dl\cudart.zip" "$Root\bin"
    Set-Content $verFile $LlamaTag -Encoding ascii
    Remove-Item "$Dl\llama.zip", "$Dl\cudart.zip" -Force
    Say "  installed llama.cpp $LlamaTag" 'Green'
}

# ---------- model ----------
if ($doModel) {
    Step 'Model: Qwen4-35B-A3B UD-Q4_K_XL (Unsloth GGUF, 2 files)'
    New-Item -ItemType Directory -Force $modelDir | Out-Null
    $sizes = @{}
    try {
        $tree = Invoke-RestMethod "https://huggingface.co/api/models/$($V.ModelRepo)/tree/main/$($V.ModelDir)" -TimeoutSec 30
        foreach ($f in $tree) { $sizes[(Split-Path $f.path -Leaf)] = [long]$f.size }
    } catch { Say '  (could not read the file sizes from Hugging Face; skipping the size check)' 'Yellow' }
    foreach ($name in $V.ModelFiles) {
        $out = "$modelDir\$name"
        $want = $sizes[$name]
        if ((Test-Path $out) -and (-not $want -or (Get-Item $out).Length -eq $want)) { Say "  ${name}: already downloaded"; continue }
        Say "  ${name}$(if ($want) { ' (' + [math]::Round($want / 1GB, 1) + ' GB)' }): downloading, this takes a while. If it stops, run the installer again to resume."
        Get-File "https://huggingface.co/$($V.ModelRepo)/resolve/main/$($V.ModelDir)/$name" $out
        if ($want -and (Get-Item $out).Length -ne $want) { throw "$name has the wrong size. Run the installer again to resume the download." }
        Say "  ${name}: done" 'Green'
    }
}

# ---------- coding agents ----------
if ($doAgents) {
    Step 'Coding agents'
    if (-not (Test-Path "$Root\tools\node\node.exe")) {
        $lts = (Invoke-RestMethod 'https://nodejs.org/dist/index.json' -TimeoutSec 30) | Where-Object { $_.lts } | Select-Object -First 1
        Install-ZipFolder "https://nodejs.org/dist/$($lts.version)/node-$($lts.version)-win-x64.zip" "$Root\tools\node" "Node.js $($lts.version)"
    } else { Say '  Node.js: already installed' }
    $env:npm_config_cache = "$Root\agents\.npm-cache"
    if ($Update -or -not (Test-Path "$Root\agents\node\opencode.cmd") -or -not (Test-Path "$Root\agents\node\qwen.cmd")) {
        Say "  installing $($V.OpenCode) and $($V.QwenCode)..."
        Invoke-Checked { & "$Root\tools\node\npm.cmd" install -g --prefix "$Root\agents\node" $V.OpenCode $V.QwenCode --no-fund --no-audit --loglevel=error } 'npm install'
        Say '  OpenCode and Qwen Code installed' 'Green'
    } else { Say '  OpenCode and Qwen Code: already installed' }
}

# ---------- reverse-engineering tools ----------
if ($doRE) {
    Step 'Reverse-engineering tools'
    Install-ZipFolder $V.Jdk "$Root\tools\jdk" 'Java 25 (Eclipse Temurin)'
    Install-ZipFolder $V.Ghidra "$Root\tools\ghidra" 'Ghidra 12.2'
    Install-ZipFolder $V.Radare2 "$Root\tools\radare2" 'radare2 6.2.6'
    if (-not (Test-Path "$Root\tools\uv\uv.exe")) {
        Say '  uv: downloading...'; Get-File $V.Uv "$Dl\uv.zip"; Expand-Zip "$Dl\uv.zip" "$Root\tools\uv"; Remove-Item "$Dl\uv.zip"
        $nested = Get-ChildItem "$Root\tools\uv" -Recurse -Filter uv.exe | Select-Object -First 1
        if ($nested -and $nested.DirectoryName -ne "$Root\tools\uv") { Get-ChildItem $nested.DirectoryName | Move-Item -Destination "$Root\tools\uv" -Force }
        Say '  uv: installed' 'Green'
    } else { Say '  uv: already installed' }

    # x64dbg + its MCP plugin
    if (-not (Test-Path "$Root\tools\x64dbg\release\x96dbg.exe")) {
        Say '  x64dbg: downloading...'; Get-File $V.X64dbg "$Dl\x64dbg.zip"; Expand-Zip "$Dl\x64dbg.zip" "$Root\tools\x64dbg"; Remove-Item "$Dl\x64dbg.zip"
        Say '  x64dbg: installed' 'Green'
    } else { Say '  x64dbg: already installed' }
    if (-not (Test-Path "$Root\tools\x64dbg\release\x64\plugins\MCPx64dbg.dp64")) {
        Get-File "$($V.X64dbgMcp)/MCP_Plugins.zip" "$Dl\x64mcp.zip"; Expand-Zip "$Dl\x64mcp.zip" "$Dl\x64mcp"
        foreach ($bits in '64', '32') {
            New-Item -ItemType Directory -Force "$Root\tools\x64dbg\release\x$bits\plugins" | Out-Null
            Get-ChildItem "$Dl\x64mcp" -Recurse -Filter "MCPx64dbg.dp$bits" | Copy-Item -Destination "$Root\tools\x64dbg\release\x$bits\plugins\"
        }
        Remove-Item "$Dl\x64mcp.zip", "$Dl\x64mcp" -Recurse -Force
        Say '  x64dbg MCP plugin: installed' 'Green'
    }
    Get-File "$($V.X64dbgMcp)/x64dbg.py" "$Root\agents\mcp\x64dbg-mcp\x64dbg.py"

    # radare2 MCP server
    if (-not (Test-Path "$Root\agents\mcp\r2mcp\r2mcp.exe")) {
        Get-File $V.R2Mcp "$Dl\r2mcp.zip"; Expand-Zip "$Dl\r2mcp.zip" "$Root\agents\mcp\r2mcp"; Remove-Item "$Dl\r2mcp.zip"
        $exe = Get-ChildItem "$Root\agents\mcp\r2mcp" -Recurse -Filter r2mcp.exe | Select-Object -First 1
        if ($exe -and $exe.DirectoryName -ne "$Root\agents\mcp\r2mcp") { Get-ChildItem $exe.DirectoryName | Move-Item -Destination "$Root\agents\mcp\r2mcp" -Force }
        Say '  radare2 MCP server: installed' 'Green'
    } else { Say '  radare2 MCP server: already installed' }

    # GhidraMCP: Ghidra extension + Python bridge
    $ghMcp = "$Root\agents\mcp\ghidra-mcp"
    $ghZip = "$ghMcp\GhidraMCP-$($V.GhidraMcpV).zip"; $ghWhl = "$ghMcp\ghidra_mcp_bridge-$($V.GhidraMcpV)-py3-none-any.whl"
    if (-not (Test-Path $ghZip)) { Get-File "$($V.GhidraMcp)/GhidraMCP-$($V.GhidraMcpV).zip" $ghZip }
    if (-not (Test-Path $ghWhl)) { Get-File "$($V.GhidraMcp)/ghidra_mcp_bridge-$($V.GhidraMcpV)-py3-none-any.whl" $ghWhl }
    if (-not (Test-Path "$Root\tools\ghidra\Ghidra\Extensions\GhidraMCP")) {
        Expand-Zip $ghZip "$Root\tools\ghidra\Ghidra\Extensions"
        Say '  GhidraMCP extension: installed' 'Green'
    }

    # Ghidra keeps its settings, cache and temp files inside this folder, and uses the private Java
    $data = "$Root\tools\ghidra-data" -replace '\\', '/'
    New-Item -ItemType Directory -Force "$Root\tools\ghidra-data\settings", "$Root\tools\ghidra-data\cache", "$Root\tools\ghidra-data\temp", "$Root\tools\ghidra-data\projects" | Out-Null
    $lp = "$Root\tools\ghidra\support\launch.properties"
    if (-not (Test-Path "$lp.orig")) { Copy-Item $lp "$lp.orig" }
    $c = Get-Content "$lp.orig"
    $c = $c -replace '^JAVA_HOME_OVERRIDE=.*$', "JAVA_HOME_OVERRIDE=$(($Root -replace '\\', '/'))/tools/jdk" `
            -replace '^#?VMARGS=-Dapplication\.settingsdir=.*$', "VMARGS=-Dapplication.settingsdir=$data/settings" `
            -replace '^#?VMARGS=-Dapplication\.cachedir=.*$', "VMARGS=-Dapplication.cachedir=$data/cache" `
            -replace '^#?VMARGS=-Dapplication\.tempdir=.*$', "VMARGS=-Dapplication.tempdir=$data/temp"
    Set-Content $lp $c -Encoding ascii

    # Python 3.13 (private copy) + MCP bridges in agents\venv
    $env:UV_PYTHON_INSTALL_DIR = "$Root\agents\python"
    $env:UV_CACHE_DIR = "$Root\agents\.uv-cache"
    $uv = "$Root\tools\uv\uv.exe"
    if (-not (Test-Path "$Root\agents\venv\Scripts\python.exe")) {
        Say '  Python 3.13: installing...'
        Invoke-Checked { & $uv python install 3.13 -q } 'uv python install'
        Invoke-Checked { & $uv venv "$Root\agents\venv" --python 3.13 --managed-python -q } 'uv venv'
    }
    $py = "$Root\agents\venv\Scripts\python.exe"
    if ($Update -or -not (Test-Path "$Root\agents\venv\Scripts\bridge-mcp-ghidra.exe")) {
        Say '  MCP bridges: installing...'
        Invoke-Checked { & $uv pip install --python $py -q $ghWhl requests } 'uv pip install (Ghidra bridge)'
        try { Invoke-Checked { & $uv pip install --python $py -q $V.IdaMcp } 'uv pip install (IDA bridge)' }
        catch { Say "  IDA Pro MCP bridge skipped: $($_.Exception.Message). It is optional (IDA is not included)." 'Yellow' }
        Say '  MCP bridges: installed' 'Green'
    } else { Say '  MCP bridges: already installed' }
}

# ---------- generated config (absolute paths, so it is rewritten on every run) ----------
Step 'Configuration'
$fwd = $Root -replace '\\', '/'
$tpl = [IO.File]::ReadAllText("$Root\agents\opencode-re.template.json")
[IO.File]::WriteAllText("$Root\agents\opencode-re.json", $tpl.Replace('__ROOT__', $fwd), (New-Object Text.UTF8Encoding($false)))
Say '  agents\opencode-re.json written'

# ---------- shortcuts ----------
if ($doLinks) {
    $ws = New-Object -ComObject WScript.Shell
    $made = @()
    foreach ($dir in [Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('Programs')) {
        $l = $ws.CreateShortcut("$dir\LLM Server.lnk")
        $l.TargetPath = "$Root\LLM Server.bat"; $l.WorkingDirectory = $Root
        $l.IconLocation = "$env:SystemRoot\System32\imageres.dll,-1023"; $l.Description = 'Start the local LLM and its control panel'
        $l.Save(); $made += "$dir\LLM Server.lnk"
    }
    $g = $ws.CreateShortcut("$([Environment]::GetFolderPath('Desktop'))\LLM Guide.lnk")
    $g.TargetPath = "$Root\docs\guide.html"; $g.Description = 'Local LLM user guide'; $g.Save()
    Step 'Shortcuts'
    Say '  "LLM Server" on the desktop and in the Start menu, "LLM Guide" on the desktop'
}

if (Test-Path $Dl) { Remove-Item $Dl -Recurse -Force -ErrorAction SilentlyContinue }

# ---------- done ----------
Step 'Done'
$missing = @()
if (-not (Test-Path "$Root\bin\llama-server.exe")) { $missing += 'llama.cpp' }
if (-not (Get-ChildItem "$Root\models" -Recurse -Filter *.gguf -File -ErrorAction SilentlyContinue)) { $missing += "a model (put any .gguf model in $Root\models, or pick a folder in the panel's Models card)" }
if ($missing) { Say "  Still missing: $($missing -join ', ')" 'Yellow' }
Say '  Start:  double-click "LLM Server.bat" (or the LLM Server shortcut). The control panel opens at http://localhost:8079' 'Green'
Say '  Stop:   close the "Local LLM" window. Everything it started stops with it.'
Say '  Guide:  docs\guide.html'
