# Server settings, dot-sourced by panel.ps1. Edit here, then press Restart in the panel.
$Root      = $PSScriptRoot             # the folder this file is in (wherever you cloned / installed it)
$Exe       = "$Root\bin\llama-server.exe"
# Models: the panel's Models card scans a folder for .gguf files and lets you pick one (saved in settings.json).
# $DefaultModelDir is scanned unless you choose another folder there; $DefaultModel is used until you pick one.
$DefaultModelDir = "$Root\models"
$DefaultModel    = "$DefaultModelDir\Qwen4-35B-A3B\Qwen4-35B-A3B-UD-Q4_K_XL-00001-of-00002.gguf"
# The name apps use for the model. It stays the same whichever model is loaded, so agent configs keep working
# (llama-server serves one model and ignores the name in requests).
$Alias     = 'qwen4-35b-a3b'
# Ports can be overridden for a second test copy: $env:LLM_PORT / $env:LLM_PANEL_PORT
$Port      = if ($env:LLM_PORT) { [int]$env:LLM_PORT } else { 8080 }               # llama-server (chat UI + OpenAI/Anthropic API)
$PanelPort = if ($env:LLM_PANEL_PORT) { [int]$env:LLM_PANEL_PORT } else { 8079 }   # control panel
$Ctx       = 131072
$SettingsFile = "$Root\settings.json"   # written by the panel's RAM slider
$PlanFile  = "$Root\logs\server.plan.json"
$PidFile   = "$Root\logs\server.pid"
$ModeFile  = "$Root\logs\server.mode"
$ModelFile = "$Root\logs\server.model"   # path of the model the running server loaded
$LogFile   = "$Root\logs\server.log"
$KeyFile   = "$Root\api-key.txt"
$Threads   = [int](Get-CimInstance Win32_Processor | Measure-Object -Property NumberOfCores -Sum).Sum
if ($Threads -lt 1) { $Threads = 8 }

# Flags used for every model. Model-specific flags go in $ModelProfiles below.
$ServerArgs = @(
    '--alias', $Alias,
    '--port', $Port,
    '-c', $Ctx,                                 # replaced by the RAM plan's context at start
    '-np', 2,                                   # 2 slots sharing one unified KV pool (agent + side requests)
    '-kvu',
    '-b', 2048, '-ub', 2048,                    # big batches: CPU-side experts are streamed to the GPU for prompt processing
    '-fa', 'on',
    '-ctk', 'q8_0', '-ctv', 'q8_0',
    '-t', $Threads,                             # physical CPU cores (8 on a Ryzen 7 7800X3D)
    '--load-mode', 'mmap',
    '--fit-target', 1024,                       # --fit places layers/experts on GPU and CPU, leaving 1 GB VRAM free
    '--jinja',
    '--metrics'
)

# Extra flags per model, matched (regex) against the model's file name; the first match wins.
# A model with no match runs with $ServerArgs only and the sampling defaults stored in its GGUF file.
# tuned = $true: the panel's speed estimates were measured with this model.
$ModelProfiles = @(
    [ordered]@{
        match = '^Qwen4-35B-A3B'; tuned = $true
        args  = @(
            '--lazy-mode', 'on',                                   # engram (n-gram table) is read from SSD on demand
            '--spec-type', 'draft-mtp', '--spec-draft-n-max', 2,   # speculative decoding with the model's own MTP head
            '--temp', '1.0', '--top-p', '0.95', '--top-k', 20, '--min-p', '0.0'   # Qwen4 thinking/coding preset
        )
    }
    # Example for another model:
    # [ordered]@{ match = '^gemma-4'; tuned = $false; args = @('--temp', '1.0', '--top-k', 64, '--top-p', '0.95') }
)

# ---------- RAM limit -> context plan (the panel's slider) ----------
# Measured on the reference PC (RTX 4070 12 GB, Ryzen 7 7800X3D, 32 GB RAM, Qwen4-35B-A3B UD-Q4_K_XL, ub 2048).
# On other hardware the tiers still work, but the speed estimates in the panel are only a guide;
# re-measure with dev\memprobe.ps1 and edit $RamPerf / $RamTiers.
# the model's working set is ~21-23 GB without a cap, nearly independent of context, because the KV cache
# is tiny and sits in VRAM. Larger contexts push more experts out of VRAM into RAM and cost speed.
# The cap is a hard Windows working-set limit: pages above it go to the standby list (still "available"
# memory for other apps) and are faulted back when needed, which costs speed as the cap gets tighter.
$TotalRamGB = [math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB)
# Measured 2026-12-08 at 131k context, warm requests (gen tok/s, prompt tok/s):
#   no cap (~22 GB used) 43 / 1050  |  16 GB 39 / 470  |  12 GB 33 / 320  |  9 GB 27 / 240
#   262k context, no cap: gen ~23 (its bigger cache takes VRAM from the experts)
$RamTiers = @(   # min_gb: smallest limit for this tier
    [ordered]@{ min_gb = 8;  ctx = 32768;  cache_gb = 0; note = 'Small context (about 24k words): fine for chat and single files; agents can run out of room on big tasks.' }
    [ordered]@{ min_gb = 12; ctx = 65536;  cache_gb = 1; note = 'Medium context (about 49k words): enough for most coding-agent sessions.' }
    [ordered]@{ min_gb = 16; ctx = 131072; cache_gb = 2; note = 'Large context (about 98k words): recommended for agents and big decompiler output.' }
    [ordered]@{ min_gb = 24; ctx = 262144; cache_gb = 4; note = 'Huge context (about 196k words), but writing drops to about 23 tok/s: the bigger cache takes VRAM that otherwise holds part of the model.' }
)
# Points for the panel's speed estimate: [ram_gb, generation tok/s, prompt tok/s] (131k context)
$RamPerf = @(
    @{ gb = 8;  gen = 25; pp = 210 }, @{ gb = 9;  gen = 27; pp = 240 },  @{ gb = 12; gen = 33; pp = 320 },
    @{ gb = 16; gen = 39; pp = 470 }, @{ gb = 22; gen = 43; pp = 1050 }, @{ gb = 28; gen = 43; pp = 1050 }
)
$RamMinGB    = $RamTiers[0].min_gb
$RamMaxGB    = $TotalRamGB - 4          # top of the slider = "no limit"
$CacheMaxGB  = 4                        # largest prompt cache (RAM) of any tier; it counts inside the cap

# "1m" mode (the panel's red button): the model's full native context, 1,048,576 tokens, with no RAM limit.
# NOT tested on this PC. Estimate: the context cache grows to ~5-6 GB of VRAM, pushing nearly all experts
# into RAM (~22-24 GB), writing ~15-20 tok/s, and filling 1M tokens takes 30-60 min of prompt reading.
$MaxCtx = 1048576

# settings.json: { ram_gb, mode, model_dir, model }. Every writer keeps the keys it doesn't change.
function Get-Settings {
    $s = [ordered]@{ ram_gb = 20; mode = ''; model_dir = ''; model = '' }
    if (Test-Path $SettingsFile) {
        try {
            $j = Get-Content $SettingsFile -Raw | ConvertFrom-Json
            if ($null -ne $j.ram_gb) { $s.ram_gb = [int]$j.ram_gb }
            if ($j.mode) { $s.mode = [string]$j.mode }
            if ($j.model_dir) { $s.model_dir = [string]$j.model_dir }
            if ($j.model) { $s.model = [string]$j.model }
        } catch {}
    }
    $s.ram_gb = [math]::Max($RamMinGB, [math]::Min($RamMaxGB, $s.ram_gb))
    return $s
}

function Write-Settings($s) { $s | ConvertTo-Json | Set-Content $SettingsFile -Encoding utf8 }

function Get-RamSetting { (Get-Settings).ram_gb }

function Save-Settings([int]$gb, [string]$mode = '') {
    $gb = [math]::Max($RamMinGB, [math]::Min($RamMaxGB, $gb))
    $s = Get-Settings; $s.ram_gb = $gb; $s.mode = $mode
    Write-Settings $s
    return $gb
}

# ---------- Models ----------
function Get-ModelDir {
    $d = (Get-Settings).model_dir
    if ($d -and (Test-Path -LiteralPath $d -PathType Container)) { return $d }
    return $DefaultModelDir
}

function Get-ModelProfile([string]$fileName) {
    foreach ($p in $ModelProfiles) { if ($fileName -match $p.match) { return $p } }
    return $null
}

# Finds .gguf models in a folder (and up to 3 levels of subfolders). Split models (name-00001-of-00003.gguf)
# are shown once, by their first part. Vision projectors (mmproj) and imatrix files are skipped.
function Find-Models([string]$dir) {
    if (-not $dir -or -not (Test-Path -LiteralPath $dir -PathType Container)) { return @() }
    $files = Get-ChildItem -LiteralPath $dir -Recurse -Depth 3 -Filter *.gguf -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -notmatch '(?i)mmproj|imatrix' } | Select-Object -First 500
    $groups = [ordered]@{}
    foreach ($f in $files) {
        if ($f.Name -match '^(.*)-(\d{5})-of-(\d{5})\.gguf$') { $key = Join-Path $f.DirectoryName $matches[1]; $part = [int]$matches[2]; $total = [int]$matches[3] }
        else { $key = $f.FullName; $part = 1; $total = 1 }
        if (-not $groups.Contains($key)) { $groups[$key] = @{ files = @(); total = $total; first = $null } }
        $groups[$key].files += $f
        if ($part -eq 1) { $groups[$key].first = $f }
    }
    $list = foreach ($key in $groups.Keys) {
        $g = $groups[$key]
        $bytes = ($g.files | Measure-Object Length -Sum).Sum
        $shown = if ($g.first) { $g.first } else { $g.files[0] }
        $prof = Get-ModelProfile $shown.Name
        [ordered]@{
            path     = if ($g.first) { $g.first.FullName } else { $null }
            name     = $shown.Name -replace '-\d{5}-of-\d{5}\.gguf$', '' -replace '\.gguf$', ''
            folder   = $shown.DirectoryName
            size_gb  = [math]::Round($bytes / 1GB, 1)
            parts    = $g.files.Count
            total_parts = $g.total
            complete = [bool]($g.first -and $g.files.Count -eq $g.total)
            tuned    = [bool]($prof -and $prof.tuned)
            profile  = [bool]$prof
        }
    }
    return @($list | Sort-Object { $_.name })
}

# The model to load: the one picked in the panel, else the default, else the first complete model found.
function Get-SelectedModel {
    $m = (Get-Settings).model
    if ($m -and (Test-Path -LiteralPath $m -PathType Leaf)) { return $m }
    if (Test-Path -LiteralPath $DefaultModel -PathType Leaf) { return $DefaultModel }
    $first = Find-Models (Get-ModelDir) | Where-Object { $_.complete } | Select-Object -First 1
    if ($first) { return $first.path }
    return $null
}

function Get-ModelName([string]$path) {
    if (-not $path) { return $null }
    return (Split-Path $path -Leaf) -replace '-\d{5}-of-\d{5}\.gguf$', '' -replace '\.gguf$', ''
}

# Size of a model on disk, all parts together.
function Get-ModelSizeGB([string]$path) {
    if (-not $path -or -not (Test-Path -LiteralPath $path)) { return $null }
    $leaf = Split-Path $path -Leaf
    $files = if ($leaf -match '^(.*)-\d{5}-of-\d{5}\.gguf$') {
        Get-ChildItem -LiteralPath (Split-Path $path) -Filter "$($matches[1])-*-of-*.gguf" -File
    } else { Get-Item -LiteralPath $path }
    return [math]::Round((($files | Measure-Object Length -Sum).Sum) / 1GB, 1)
}

# Full llama-server argument list for a model and a RAM plan.
function Get-ServerArgs([string]$modelPath, $plan) {
    $a = [System.Collections.ArrayList]@('-m', $modelPath)
    $a.AddRange(@($ServerArgs)) | Out-Null
    $prof = Get-ModelProfile (Split-Path $modelPath -Leaf)
    if ($prof) { $a.AddRange(@($prof.args)) | Out-Null }
    if ($plan) {
        $a[$a.IndexOf('-c') + 1] = $plan.ctx
        $a.AddRange(@('--cache-ram', [int]($plan.cache_gb * 1024))) | Out-Null
    }
    return ,$a
}

function Get-RamPlan([int]$gb, [string]$mode = '') {
    if ($mode -eq '1m') {
        return [ordered]@{ ram_gb = $RamMaxGB; ctx = $MaxCtx; cache_gb = $CacheMaxGB; unlimited = $true; mode = '1m' }
    }
    $t = $RamTiers[0]
    foreach ($x in $RamTiers) { if ($gb -ge $x.min_gb) { $t = $x } }
    return [ordered]@{ ram_gb = $gb; ctx = $t.ctx; cache_gb = $t.cache_gb; unlimited = ($gb -ge $RamMaxGB); mode = '' }
}

function Get-CurrentPlan { $s = Get-Settings; return (Get-RamPlan $s.ram_gb $s.mode) }

# Windows job object with KILL_ON_JOB_CLOSE. llama-server is put in it, and the job handle lives in the
# panel's process. When that process ends for ANY reason (window closed, Ctrl+C, crash, killed in Task
# Manager), Windows closes the handle and kills llama-server with it, so nothing is left running.
if (-not ('LlmKillJob' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class LlmKillJob {
    [StructLayout(LayoutKind.Sequential)] struct BASIC {
        public long PerProcessUserTimeLimit; public long PerJobUserTimeLimit; public uint LimitFlags;
        public UIntPtr MinimumWorkingSetSize; public UIntPtr MaximumWorkingSetSize; public uint ActiveProcessLimit;
        public UIntPtr Affinity; public uint PriorityClass; public uint SchedulingClass; }
    [StructLayout(LayoutKind.Sequential)] struct IOC { public ulong a, b, c, d, e, f; }
    [StructLayout(LayoutKind.Sequential)] struct EXT {
        public BASIC Basic; public IOC Io; public UIntPtr ProcessMemoryLimit; public UIntPtr JobMemoryLimit;
        public UIntPtr PeakProcessMemoryUsed; public UIntPtr PeakJobMemoryUsed; }
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern IntPtr CreateJobObject(IntPtr a, string n);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool SetInformationJobObject(IntPtr j, int c, ref EXT i, int l);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool AssignProcessToJobObject(IntPtr j, IntPtr p);
    static IntPtr job = IntPtr.Zero;
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool SetProcessWorkingSetSizeEx(IntPtr p, UIntPtr min, UIntPtr max, uint flags);
    // Hard cap on the physical RAM (working set) a process may hold. Pages above it go to the standby list,
    // which Windows counts as available memory; they are faulted back in when needed.
    public static void CapRam(IntPtr process, long maxBytes) {
        uint flags = maxBytes > 0 ? 0x2u | 0x4u : 0x2u | 0x8u; // MIN_DISABLE | MAX_ENABLE  or  MIN_DISABLE | MAX_DISABLE
        long max = maxBytes > 0 ? maxBytes : 0x7FFFFFFFL * 4096L;
        if (!SetProcessWorkingSetSizeEx(process, new UIntPtr(64UL << 20), new UIntPtr((ulong)max), flags))
            throw new Exception("SetProcessWorkingSetSizeEx failed: " + Marshal.GetLastWin32Error());
    }
    public static void Add(IntPtr process) {
        if (job == IntPtr.Zero) {
            job = CreateJobObject(IntPtr.Zero, null);
            var e = new EXT(); e.Basic.LimitFlags = 0x2000; // JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
            if (!SetInformationJobObject(job, 9, ref e, Marshal.SizeOf(typeof(EXT))))
                throw new Exception("SetInformationJobObject failed: " + Marshal.GetLastWin32Error());
        }
        if (!AssignProcessToJobObject(job, process))
            throw new Exception("AssignProcessToJobObject failed: " + Marshal.GetLastWin32Error());
    }
}
'@
}

function Get-ServerProcess {
    Get-Process -Name llama-server -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -eq $Exe -and -not $_.HasExited }
}

function Get-ServerHealth {
    try {
        $r = Invoke-RestMethod "http://127.0.0.1:$Port/health" -TimeoutSec 2
        return $r.status
    } catch {
        if ($_.Exception.Response) { return 'loading' }
        return $null
    }
}

function Start-LlamaServer([switch]$Lan) {
    if (Get-ServerProcess) { return $null }
    if (-not (Test-Path $Exe)) { throw "llama.cpp is not installed ($Exe). Run Install.bat." }
    $model = Get-SelectedModel
    if (-not $model) { throw "No model found in $(Get-ModelDir). Pick a model folder in the panel's Models card." }
    $plan = Get-CurrentPlan
    $finalArgs = Get-ServerArgs $model $plan
    if ($Lan) {
        if (-not (Test-Path $KeyFile)) {
            $key = -join ((48..57) + (97..122) | Get-Random -Count 32 | ForEach-Object { [char]$_ })
            Set-Content -Path $KeyFile -Value $key -Encoding ascii
        }
        $finalArgs += @('--host', '0.0.0.0', '--api-key-file', $KeyFile)
    }
    if (Test-Path $LogFile) { Move-Item $LogFile "$LogFile.prev" -Force }
    $quoted = $finalArgs | ForEach-Object { $s = "$_"; if ($s -match '\s') { '"' + $s + '"' } else { $s } }
    $p = Start-Process -FilePath $Exe -ArgumentList $quoted -WindowStyle Hidden `
        -RedirectStandardError $LogFile -RedirectStandardOutput "$LogFile.out" -PassThru
    try { [LlmKillJob]::Add($p.Handle) } catch { $p | Stop-Process -Force; throw }   # never leave an untied server
    Set-LlamaRamCap $p $plan
    Set-Content $PidFile $p.Id
    Set-Content $ModeFile $(if ($Lan) { 'lan' } else { 'local' })
    Set-Content -LiteralPath $ModelFile -Value $model -Encoding utf8
    return $p
}

# Apply (or lift) the RAM cap on a running server and remember what is in effect.
function Set-LlamaRamCap($p, $plan) {
    $bytes = if ($plan.unlimited) { 0 } else { [long]$plan.ram_gb * 1GB }
    [LlmKillJob]::CapRam($p.Handle, $bytes)
    $plan | ConvertTo-Json | Set-Content $PlanFile -Encoding utf8
}

function Stop-LlamaServer {
    $p = Get-ServerProcess
    if (-not $p) { return $false }
    $p | Stop-Process -Force
    $p | Wait-Process -Timeout 15 -ErrorAction SilentlyContinue
    for ($i = 0; $i -lt 40 -and (Get-ServerProcess); $i++) { Start-Sleep -Milliseconds 250 }
    # wait until the port is free so a restart can bind it again
    for ($i = 0; $i -lt 40 -and (Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue); $i++) { Start-Sleep -Milliseconds 250 }
    Remove-Item $PidFile, $ModeFile, $PlanFile, $ModelFile -ErrorAction SilentlyContinue
    return $true
}

