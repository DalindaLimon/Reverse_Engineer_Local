# Local LLM: control panel + model server. Run it through "LLM Server.bat".
# Serves panel.html and a small JSON API on http://localhost:8079/ and starts/stops llama-server.
# While this window is open the panel is up; close the window and everything (panel + model) is gone.
param(
    [switch]$NoModel,    # open the panel without loading the model
    [switch]$NoBrowser   # don't open the browser
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\config.ps1"
$Host.UI.RawUI.WindowTitle = 'Local LLM  (close this window to shut everything down)'

function Write-Log([string]$msg, [string]$color = 'Gray') { Write-Host ("[{0:HH:mm:ss}] {1}" -f (Get-Date), $msg) -ForegroundColor $color }

$Html    = "$Root\panel.html"
New-Item -ItemType Directory -Force "$Root\logs", "$Root\work" | Out-Null
if (-not (Test-Path $Exe)) { Write-Log "llama.cpp is not installed yet. Run Install.bat first." 'Yellow' }
$Version = if (Test-Path "$Root\bin\VERSION.txt") { (Get-Content "$Root\bin\VERSION.txt" -Raw).Trim() } else { '?' }
$script:SizeCache = @{}
function Get-CachedSize([string]$path) {
    if (-not $path) { return $null }
    if (-not $script:SizeCache.ContainsKey($path)) { $script:SizeCache[$path] = Get-ModelSizeGB $path }
    return $script:SizeCache[$path]
}
# The model the running server loaded, or (when stopped) the one that will load next.
function Get-ActiveModel {
    if ((Get-ServerProcess) -and (Test-Path $ModelFile)) { return (Get-Content -LiteralPath $ModelFile -Raw -Encoding UTF8).Trim() }
    return Get-SelectedModel
}

# Native folder picker, shown on this PC's desktop. Runs in its own STA process; the path comes back via a file.
function Show-FolderPicker([string]$start) {
    $out = "$Root\logs\folder-pick.txt"
    Remove-Item $out -ErrorAction SilentlyContinue
    $code = @'
Add-Type -AssemblyName System.Windows.Forms
$f = New-Object System.Windows.Forms.FolderBrowserDialog
$f.Description = 'Choose the folder that holds your .gguf models (subfolders are searched too)'
$f.ShowNewFolderButton = $false
if ($env:LLM_PICK_START -and (Test-Path -LiteralPath $env:LLM_PICK_START)) { $f.SelectedPath = $env:LLM_PICK_START }
$owner = New-Object System.Windows.Forms.Form
$owner.TopMost = $true; $owner.ShowInTaskbar = $false; $owner.StartPosition = 'CenterScreen'; $owner.Size = New-Object System.Drawing.Size(1, 1); $owner.Opacity = 0
$owner.Show(); $owner.Activate()
if ($f.ShowDialog($owner) -eq [System.Windows.Forms.DialogResult]::OK) { [IO.File]::WriteAllText($env:LLM_PICK_OUT, $f.SelectedPath, [Text.Encoding]::UTF8) }
$owner.Close()
'@
    $env:LLM_PICK_START = $start; $env:LLM_PICK_OUT = $out
    $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($code))
    $p = Start-Process powershell.exe -ArgumentList '-NoProfile', '-STA', '-WindowStyle', 'Hidden', '-EncodedCommand', $enc -PassThru
    $p.WaitForExit()
    if (Test-Path $out) { $dir = [IO.File]::ReadAllText($out, [Text.Encoding]::UTF8).Trim(); Remove-Item $out; return $dir }
    return $null
}
# LAN address of a physical adapter (wired first), skipping VPN and virtual adapters
$LanIp = Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object Status -eq 'Up' |
    Sort-Object { if ($_.MediaType -eq '802.3') { 0 } else { 1 } } |
    ForEach-Object { Get-NetIPAddress -InterfaceIndex $_.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue } |
    Where-Object { $_.IPAddress -notmatch '^169\.254\.' } | Select-Object -First 1 -ExpandProperty IPAddress

$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add("http://localhost:$PanelPort/")
$listener.Prefixes.Add("http://127.0.0.1:$PanelPort/")
try { $listener.Start() } catch {
    # 127.0.0.1 prefix can need a URL ACL on some systems; fall back to localhost only
    $listener = New-Object System.Net.HttpListener
    $listener.Prefixes.Add("http://localhost:$PanelPort/")
    try { $listener.Start() } catch {
        Write-Log "Port $PanelPort is busy. Is LLM Server already open in another window?" Red
        Start-Process "http://localhost:$PanelPort/"
        Start-Sleep 4
        exit 1
    }
}

# A llama-server that isn't tied to this window (e.g. left over from an old setup) gets stopped,
# so the rule "window closed = everything off" always holds.
if (Get-ServerProcess) { Write-Log 'Stopping a llama-server that was started outside this window...' Yellow; $null = Stop-LlamaServer }
Remove-Item $PidFile, $ModeFile -ErrorAction SilentlyContinue

function Get-LlamaHeaders {
    $h = @{}
    if ((Test-Path $ModeFile) -and ((Get-Content $ModeFile -Raw).Trim() -eq 'lan') -and (Test-Path $KeyFile)) {
        $h['Authorization'] = 'Bearer ' + (Get-Content $KeyFile -Raw).Trim()
    }
    return $h
}

function Invoke-Llama([string]$Path, [int]$Timeout = 2) {
    try { return Invoke-RestMethod "http://127.0.0.1:$Port$Path" -Headers (Get-LlamaHeaders) -TimeoutSec $Timeout } catch { return $null }
}

function Get-Gpu {
    try {
        $l = & nvidia-smi --query-gpu=name,memory.used,memory.total,utilization.gpu,temperature.gpu,power.draw --format=csv,noheader,nounits
        $f = ($l | Select-Object -First 1).Split(',') | ForEach-Object { $_.Trim() }
        return [ordered]@{ name = $f[0]; used_mb = [int]$f[1]; total_mb = [int]$f[2]; util = [int]$f[3]; temp = [int]$f[4]; power_w = [double]$f[5] }
    } catch { return $null }
}

function Get-Status {
    $p = Get-ServerProcess
    $am = Get-ActiveModel
    $prof = if ($am) { Get-ModelProfile (Split-Path $am -Leaf) } else { $null }
    $s = [ordered]@{
        state = 'stopped'; alias = $Alias; port = $Port; version = $Version
        model_name = Get-ModelName $am; model_file = $(if ($am) { Split-Path $am -Leaf } else { $null }); model_gb = Get-CachedSize $am
        model_tuned = [bool]($prof -and $prof.tuned)
        lan_ip = $LanIp; mode = $null; pid = $null; uptime_s = $null
        ram_gb = $null; commit_gb = $null; ctx = $null; slots = @(); metrics = $null
        gpu = (Get-Gpu); sys_ram_free_gb = [math]::Round((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory / 1MB, 1)
        crashed = $false
    }
    if (-not $p) {
        if (Test-Path $PidFile) { $s.crashed = $true }   # pid file left behind = it died on its own
        return $s
    }
    $s.pid = $p.Id
    $s.mode = if (Test-Path $ModeFile) { (Get-Content $ModeFile -Raw).Trim() } else { 'local' }
    $s.uptime_s = [int]((Get-Date) - $p.StartTime).TotalSeconds
    $s.ram_gb = [math]::Round($p.WorkingSet64 / 1GB, 1)
    $s.commit_gb = [math]::Round($p.PrivateMemorySize64 / 1GB, 1)
    $h = Get-ServerHealth
    $s.state = if ($h -eq 'ok') { 'ready' } else { 'loading' }
    if ($s.state -eq 'ready') {
        $props = Invoke-Llama '/props'
        if ($props) { $s.ctx = $props.default_generation_settings.n_ctx }
        $slots = Invoke-Llama '/slots'
        if ($slots) { $s.slots = @($slots | ForEach-Object { [ordered]@{ id = $_.id; busy = [bool]$_.is_processing } }) }
        $m = Invoke-Llama '/metrics'
        if ($m) {
            $d = @{}
            foreach ($line in ($m -split "`n")) {
                if ($line -match '^llamacpp:(\w+)\s+([\d.eE+-]+)') { $d[$matches[1]] = [double]$matches[2] }
            }
            # The *_seconds gauges reset on every scrape, so derive speeds from the running totals instead.
            $prev = $script:PrevMetrics
            if ($prev -and $prev.pid -eq $p.Id) {
                $dt = $d['tokens_predicted_total'] - $prev.gen_tok; $ds = $d['tokens_predicted_seconds_total'] - $prev.gen_sec
                if ($dt -gt 0 -and $ds -gt 0) { $script:LastGenTps = $dt / $ds }
                $dt = $d['prompt_tokens_total'] - $prev.pp_tok; $ds = $d['prompt_seconds_total'] - $prev.pp_sec
                if ($dt -gt 16 -and $ds -gt 0) { $script:LastPpTps = $dt / $ds }
            } elseif (-not $prev -or $prev.pid -ne $p.Id) {
                $script:LastGenTps = $null; $script:LastPpTps = $null
                if ($d['tokens_predicted_seconds_total'] -gt 0) { $script:LastGenTps = $d['tokens_predicted_total'] / $d['tokens_predicted_seconds_total'] }
            }
            $script:PrevMetrics = @{ pid = $p.Id; gen_tok = $d['tokens_predicted_total']; gen_sec = $d['tokens_predicted_seconds_total']
                                     pp_tok = $d['prompt_tokens_total']; pp_sec = $d['prompt_seconds_total'] }
            $s.metrics = [ordered]@{
                gen_tps = $script:LastGenTps; prompt_tps = $script:LastPpTps
                tokens_predicted_total = $d['tokens_predicted_total']; prompt_tokens_total = $d['prompt_tokens_total']
                requests_processing = $d['requests_processing']
                draft_accept = if ($d['spec_decode_num_draft_tokens_total'] -gt 0) { [math]::Round($d['spec_decode_num_accepted_tokens_total'] / $d['spec_decode_num_draft_tokens_total'], 2) } else { $null }
            }
        }
    }
    return $s
}

function Invoke-TestPrompt {
    $body = @{
        model = $Alias; max_tokens = 1500
        messages = @(@{ role = 'user'; content = 'Write a Python one-liner that reverses the words in a sentence. Reply with just the code.' })
    } | ConvertTo-Json -Depth 5
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $r = Invoke-RestMethod "http://127.0.0.1:$Port/v1/chat/completions" -Method Post -Body ([Text.Encoding]::UTF8.GetBytes($body)) `
        -ContentType 'application/json; charset=utf-8' -Headers (Get-LlamaHeaders) -TimeoutSec 300
    $sw.Stop()
    return [ordered]@{
        ok = $true
        content = $r.choices[0].message.content
        reasoning_chars = "$($r.choices[0].message.reasoning_content)".Length
        prompt_tps = [math]::Round($r.timings.prompt_per_second, 1)
        gen_tps = [math]::Round($r.timings.predicted_per_second, 1)
        tokens = $r.usage.completion_tokens
        draft_accept = if ($r.timings.draft_n) { [math]::Round($r.timings.draft_n_accepted / $r.timings.draft_n, 2) } else { $null }
        seconds = [math]::Round($sw.Elapsed.TotalSeconds, 1)
    }
}

# ---------- Agents & tools launched from the panel ----------
# kind 'server': background web/MCP server, tied to this window (job object) and stopped with it.
# kind 'app'   : desktop program (Ghidra GUI, x64dbg, terminal); NOT tied, so closing the LLM window never loses your work there.
$AgentBin = "$Root\agents\bin"
$AgentDefs = [ordered]@{
    'code-web'   = @{ name = 'OpenCode: coding';             kind = 'server'; port = 4096; cmd = 'opencode-web.cmd';    folder = $true;  url = 'http://127.0.0.1:4096' }
    're-web'     = @{ name = 'OpenCode: reverse engineering'; kind = 'server'; port = 4097; cmd = 'opencode-re-web.cmd'; folder = $true;  url = 'http://127.0.0.1:4097' }
    'ghidra-mcp' = @{ name = 'Ghidra for the agent (headless)'; kind = 'server'; port = 8089; cmd = 'ghidra-mcp.cmd';    folder = $false; url = $null }
    'ghidra'     = @{ name = 'Ghidra (GUI)';                  kind = 'app';    port = 0;    cmd = 'ghidra.cmd';          folder = $false; url = $null }
    'x64dbg'     = @{ name = 'x64dbg debugger';               kind = 'app';    port = 0;    cmd = 'x64dbg.cmd';          folder = $false; url = $null }
    'shell'      = @{ name = 'Agent Shell (terminal: opencode, qwen, r2)'; kind = 'app'; port = 0; cmd = $null;            folder = $true;  url = $null }
}
$script:AgentProcs = @{}

function Test-PortListening([int]$port) { [bool](Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue) }

function Get-AgentStatus {
    $list = @()
    foreach ($id in $AgentDefs.Keys) {
        $d = $AgentDefs[$id]
        $running = if ($d.kind -eq 'server') { Test-PortListening $d.port } else { $null }
        $starting = ($d.kind -eq 'server') -and -not $running -and $script:AgentProcs[$id] -and -not $script:AgentProcs[$id].HasExited
        $list += [ordered]@{ id = $id; name = $d.name; kind = $d.kind; port = $d.port; url = $d.url; folder = $d.folder
                             running = $running; starting = $starting }
    }
    return $list
}

function Start-Agent([string]$id, [string]$folder) {
    $d = $AgentDefs[$id]
    if (-not $d) { throw "Unknown tool: $id" }
    if (-not $folder) { $folder = "$Root\work" }
    if ($d.folder -and -not (Test-Path -LiteralPath $folder -PathType Container)) { throw "Folder not found: $folder" }
    if ($d.kind -eq 'app') {
        if ($id -eq 'shell') { Start-Process cmd.exe -ArgumentList '/c', "`"$Root\Agent Shell.bat`" `"$folder`"" -WorkingDirectory $folder | Out-Null }
        else { Start-Process cmd.exe -ArgumentList '/c', "`"$AgentBin\$($d.cmd)`"" -WindowStyle Hidden | Out-Null }
        Write-Log "Opened $($d.name)." Gray
        return
    }
    if (Test-PortListening $d.port) { return }   # already running
    $wd = if ($d.folder) { $folder } else { "$Root\work" }
    $log = "$Root\logs\agent-$id.log"
    $p = Start-Process cmd.exe -ArgumentList '/c', "`"$AgentBin\$($d.cmd)`"" -WorkingDirectory $wd -WindowStyle Hidden `
        -RedirectStandardOutput $log -RedirectStandardError "$log.err" -PassThru
    [LlmKillJob]::Add($p.Handle)     # its children (node, java) inherit the job: closing the LLM window stops them
    $script:AgentProcs[$id] = $p
    Write-Log ("Started {0}{1}." -f $d.name, $(if ($d.folder) { " in $folder" } else { '' })) Cyan
}

function Stop-Agent([string]$id) {
    $d = $AgentDefs[$id]
    if (-not $d -or $d.kind -ne 'server') { return }
    $pids = @()
    if ($script:AgentProcs[$id]) { $pids += $script:AgentProcs[$id].Id }
    $pids += Get-NetTCPConnection -LocalPort $d.port -State Listen -ErrorAction SilentlyContinue | ForEach-Object OwningProcess
    # kill each process tree; a PID may already be gone because it was in an earlier tree, so ignore errors
    foreach ($procId in ($pids | Where-Object { $_ -gt 4 } | Sort-Object -Unique)) { & cmd.exe /c "taskkill /T /F /PID $procId >nul 2>&1" }
    $script:AgentProcs.Remove($id)
    Write-Log "Stopped $($d.name)." Yellow
}

function Send-Response($ctx, [int]$code, [string]$body, [string]$type = 'application/json; charset=utf-8') {
    $bytes = [Text.Encoding]::UTF8.GetBytes($body)
    $ctx.Response.StatusCode = $code
    $ctx.Response.ContentType = $type
    $ctx.Response.Headers['Cache-Control'] = 'no-store'
    $ctx.Response.ContentLength64 = $bytes.Length
    $ctx.Response.OutputStream.Write($bytes, 0, $bytes.Length)
    $ctx.Response.OutputStream.Close()
}

function Send-Json($ctx, $obj, [int]$code = 200) { Send-Response $ctx $code ($obj | ConvertTo-Json -Depth 6 -Compress) }

Write-Host ''
Write-Host '  Local LLM is running' -ForegroundColor Green
Write-Host "  Control panel : http://localhost:$PanelPort"
Write-Host "  API (OpenAI)  : http://127.0.0.1:$Port/v1   model: $Alias"
Write-Host '  Close this window (or press Ctrl+C) to shut down the panel AND the model.' -ForegroundColor Yellow
Write-Host ''

if (-not $NoModel) {
    try {
        $p = Start-LlamaServer
        $pl = Get-CurrentPlan
        Write-Log ("Loading {0} (pid {1}, RAM limit {2}, context {3}k)..." -f (Get-ModelName (Get-SelectedModel)), $p.Id, $(if ($pl.unlimited) { 'none' } else { "$($pl.ram_gb) GB" }), ($pl.ctx / 1024)) Cyan
    } catch { Write-Log "Model not started: $($_.Exception.Message)" Yellow }
    $script:Announced = $false
}
if (-not $NoBrowser) { Start-Process "http://localhost:$PanelPort/" }

$running = $true
$pending = $null
try {
while ($running -and $listener.IsListening) {
    if (-not $pending) { $pending = $listener.BeginGetContext($null, $null) }
    # wait in short steps so Ctrl+C works and we can watch the model process
    if (-not $pending.AsyncWaitHandle.WaitOne(500)) {
        $sp = Get-ServerProcess
        if ($sp -and -not $script:Announced -and (Get-ServerHealth) -eq 'ok') { Write-Log 'Model ready.' Green; $script:Announced = $true }
        if (-not $sp -and (Test-Path $PidFile)) {
            Write-Log 'llama-server exited unexpectedly; see the log in the panel.' Red
            Remove-Item $PidFile -ErrorAction SilentlyContinue
        }
        continue
    }
    $ctx = $listener.EndGetContext($pending)
    $pending = $null
    $req = $ctx.Request
    try {
        # Only answer requests addressed to this panel (blocks DNS-rebinding), and require a custom
        # header on POST so other web pages cannot trigger actions (it forces a CORS preflight we never allow).
        $hostHdr = $req.Headers['Host']
        if ($hostHdr -notin @("localhost:$PanelPort", "127.0.0.1:$PanelPort")) { Send-Response $ctx 403 'forbidden' 'text/plain'; continue }
        if ($req.HttpMethod -eq 'POST' -and $req.Headers['X-LLM-Panel'] -ne '1') { Send-Response $ctx 403 'forbidden' 'text/plain'; continue }

        $body = $null
        if ($req.HasEntityBody) {
            $sr = New-Object IO.StreamReader($req.InputStream, [Text.Encoding]::UTF8)
            $raw = $sr.ReadToEnd(); $sr.Close()
            if ($raw) { $body = $raw | ConvertFrom-Json }
        }

        switch ("$($req.HttpMethod) $($req.Url.AbsolutePath)") {
            'GET /'            { Send-Response $ctx 200 (Get-Content $Html -Raw -Encoding UTF8) 'text/html; charset=utf-8' }
            'GET /api/ping'    { Send-Json $ctx @{ ok = $true } }
            'GET /guide'       { Send-Response $ctx 200 (Get-Content "$Root\docs\guide.html" -Raw -Encoding UTF8) 'text/html; charset=utf-8' }
            'GET /dev'         { Send-Response $ctx 200 (Get-Content "$Root\docs\developer.html" -Raw -Encoding UTF8) 'text/html; charset=utf-8' }
            'GET /api/settings' {
                $applied = $null
                if ((Get-ServerProcess) -and (Test-Path $PlanFile)) { $applied = Get-Content $PlanFile -Raw | ConvertFrom-Json }
                $st = Get-Settings
                Send-Json $ctx ([ordered]@{
                    ram_gb = $st.ram_gb; mode = $st.mode; total_gb = $TotalRamGB; min_gb = $RamMinGB; max_gb = $RamMaxGB
                    max_ctx = $MaxCtx; cache_max_gb = $CacheMaxGB; tiers = $RamTiers; perf = $RamPerf; applied = $applied
                })
            }
            'POST /api/settings' {
                # {ram_gb: N} = slider (clears 1M mode); {mode: "1m"} = the red 1M button
                $mode = if ($body.mode -eq '1m') { '1m' } else { '' }
                $gbIn = if ($mode) { $RamMaxGB } else { [int]$body.ram_gb }
                $gb = Save-Settings $gbIn $mode
                $plan = Get-RamPlan $gb $mode
                $result = 'saved'
                $sp = Get-ServerProcess
                if ($sp) {
                    $cur = if (Test-Path $PlanFile) { Get-Content $PlanFile -Raw | ConvertFrom-Json } else { $null }
                    if ($cur -and $cur.ctx -eq $plan.ctx -and $cur.cache_gb -eq $plan.cache_gb) {
                        Set-LlamaRamCap $sp $plan          # same context: just move the cap, no reload
                        $result = 'live'
                        Write-Log ("RAM limit set to {0} (applied live)." -f $(if ($plan.unlimited) { 'no limit' } else { "$gb GB" })) Cyan
                    } else {
                        $lan = (Test-Path $ModeFile) -and ((Get-Content $ModeFile -Raw).Trim() -eq 'lan')
                        $null = Stop-LlamaServer
                        $p = Start-LlamaServer -Lan:$lan
                        $script:Announced = $false
                        $result = 'restart'
                        Write-Log ("RAM limit {0}, context {1}k: restarting model (pid {2})..." -f $(if ($plan.unlimited) { 'none' } else { "$gb GB" }), ($plan.ctx / 1024), $p.Id) Cyan
                    }
                } else { Write-Log ("Saved: {0} (used on next start)." -f $(if ($mode) { '1M context, no RAM limit' } else { "RAM limit $gb GB" })) Gray }
                if ($mode -and $result -eq 'restart') { Write-Log '1M context mode is untested on this PC: expect slow writing, and very long prompt reading for huge inputs.' Yellow }
                Send-Json $ctx @{ ok = $true; result = $result; plan = $plan }
            }
            'GET /api/models' {
                # scan the model folder; mark the selected (next start) and the running model
                $dir = Get-ModelDir
                $sel = Get-SelectedModel
                $run = if ((Get-ServerProcess) -and (Test-Path $ModelFile)) { (Get-Content -LiteralPath $ModelFile -Raw -Encoding UTF8).Trim() } else { $null }
                $list = @(Find-Models $dir)
                foreach ($m in $list) { $m.selected = ($m.path -eq $sel); $m.running = ($m.path -eq $run) }
                $gpu = Get-Gpu
                Send-Json $ctx ([ordered]@{
                    dir = $dir; default_dir = $DefaultModelDir; custom = ($dir -ne $DefaultModelDir)
                    selected = $sel; selected_name = Get-ModelName $sel; running = $run
                    vram_gb = $(if ($gpu) { [math]::Round($gpu.total_mb / 1024, 1) } else { $null }); ram_gb = $TotalRamGB
                    models = $list
                })
            }
            'POST /api/models/dir' {
                # {dir: "C:\path"} = scan this folder from now on; {dir: ""} = back to the default models folder
                $d = ([string]$body.dir).Trim().Trim('"')
                if ($d -and -not (Test-Path -LiteralPath $d -PathType Container)) { throw "Folder not found: $d" }
                $s = Get-Settings
                $s.model_dir = if ($d) { (Resolve-Path -LiteralPath $d).ProviderPath } else { '' }
                if ($s.model_dir -eq $DefaultModelDir) { $s.model_dir = '' }
                Write-Settings $s
                Write-Log "Model folder: $(Get-ModelDir)" Cyan
                Send-Json $ctx @{ ok = $true; dir = (Get-ModelDir) }
            }
            'POST /api/models/browse' {
                # opens a folder picker on this PC's screen and waits for it; returns {dir: null} if cancelled
                Send-Json $ctx @{ ok = $true; dir = (Show-FolderPicker (Get-ModelDir)) }
            }
            'POST /api/models/select' {
                # {path} must be a complete model from the current model folder's scan
                $path = [string]$body.path
                $m = Find-Models (Get-ModelDir) | Where-Object { $_.path -eq $path } | Select-Object -First 1
                if (-not $m) { throw 'That model is not in the model folder.' }
                if (-not $m.complete) { throw "That model is incomplete: $($m.parts) of $($m.total_parts) parts found." }
                $s = Get-Settings; $s.model = $m.path; Write-Settings $s
                $result = 'saved'
                if (Get-ServerProcess) {
                    $lan = (Test-Path $ModeFile) -and ((Get-Content $ModeFile -Raw).Trim() -eq 'lan')
                    $null = Stop-LlamaServer
                    $p = Start-LlamaServer -Lan:$lan
                    $script:Announced = $false
                    $result = 'restart'
                    Write-Log "Switching to $($m.name): loading (pid $($p.Id))..." Cyan
                } else { Write-Log "Model set to $($m.name) (loads on the next start)." Gray }
                Send-Json $ctx @{ ok = $true; result = $result }
            }
            'GET /api/agents'  { Send-Json $ctx @{ agents = @(Get-AgentStatus); default_folder = "$Root\work" } }
            'POST /api/agents/start' { Start-Agent ([string]$body.id) ([string]$body.folder); Send-Json $ctx @{ ok = $true } }
            'POST /api/agents/stop'  { Stop-Agent ([string]$body.id); Send-Json $ctx @{ ok = $true } }
            'GET /api/status'  { Send-Json $ctx (Get-Status) }
            'GET /api/log' {
                $n = 200; if ($req.QueryString['n']) { $n = [int]$req.QueryString['n'] }
                $file = if (Test-Path $LogFile) { $LogFile } elseif (Test-Path "$LogFile.prev") { "$LogFile.prev" } else { $null }
                $text = if ($file) { (Get-Content $file -Tail $n -Encoding UTF8) -join "`n" } else { '(no log yet)' }
                Send-Response $ctx 200 $text 'text/plain; charset=utf-8'
            }
            'GET /api/key' {
                $k = if (Test-Path $KeyFile) { (Get-Content $KeyFile -Raw).Trim() } else { $null }
                Send-Json $ctx @{ key = $k }
            }
            'POST /api/start' {
                $lan = [bool]($body -and $body.lan)
                $p = Start-LlamaServer -Lan:$lan
                if ($p) { Write-Log ("Loading model (pid {0}{1})..." -f $p.Id, $(if ($lan) { ', LAN mode' } else { '' })) Cyan; $script:Announced = $false }
                Send-Json $ctx @{ ok = $true; started = [bool]$p }
            }
            'POST /api/stop' {
                $stopped = Stop-LlamaServer
                if ($stopped) { Write-Log 'Model shut down; VRAM and RAM released. The panel stays open.' Yellow }
                Send-Json $ctx @{ ok = $true; stopped = $stopped }
            }
            'POST /api/restart' {
                $lan = if ($body -and $null -ne $body.lan) { [bool]$body.lan } else { (Test-Path $ModeFile) -and ((Get-Content $ModeFile -Raw).Trim() -eq 'lan') }
                $null = Stop-LlamaServer
                $p = Start-LlamaServer -Lan:$lan
                if ($p) { Write-Log ("Restarting model (pid {0}{1})..." -f $p.Id, $(if ($lan) { ', LAN mode' } else { '' })) Cyan; $script:Announced = $false }
                Send-Json $ctx @{ ok = $true; started = [bool]$p }
            }
            'POST /api/test' {
                if ((Get-ServerHealth) -ne 'ok') { Send-Json $ctx @{ ok = $false; error = 'Model is not ready.' } 409 }
                else { Send-Json $ctx (Invoke-TestPrompt) }
            }
            'POST /api/panel/quit' { Send-Json $ctx @{ ok = $true }; $running = $false }
            default { Send-Response $ctx 404 'not found' 'text/plain' }
        }
    } catch {
        try { Send-Json $ctx @{ ok = $false; error = $_.Exception.Message } 500 } catch {}
    }
}
} finally {
    # Normal exit / Ctrl+C. (If the window is closed instead, the job object kills llama-server.)
    Write-Log 'Shutting down everything...' Yellow
    $null = Stop-LlamaServer
    $listener.Stop()
}
