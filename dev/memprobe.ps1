<#
.SYNOPSIS
  Measures RAM, VRAM and speed of the model at a given context size and RAM cap. Used to build the
  RAM-slider tiers in config.ps1 ($RamTiers / $RamPerf).
.DESCRIPTION
  CLOSE "LLM Server" FIRST: this script kills any running llama-server, starts its own copy with the flags
  from config.ps1 (overriding -c, --cache-ram and adding -Extra), optionally caps its RAM, runs warm-up
  requests, prints one result line and stops the server again. Logs go to logs\probe-<ctx><tag>.log.
.EXAMPLE
  .\dev\memprobe.ps1 -ProbeCtx 131072 -Warm -Rounds 3
  .\dev\memprobe.ps1 -ProbeCtx 131072 -Warm -Rounds 3 -CapGB 12 -Tag -cap12
  .\dev\memprobe.ps1 -ProbeCtx 65536 -Extra '-ub','512','-b','512' -Tag -ub512 -Warm
.NOTES
  Result columns: ws = working set (physical RAM held), private = committed private memory,
  sysAvail = Windows "Available" memory before -> after. Judge speed by round 2+ (round 1 is cold).
  -Verbosity 4 adds the "--fit" placement lines (how many layers' experts overflow to RAM).
#>
param(
    [int]$ProbeCtx = 131072,      # context size to test
    [int]$CacheRam = 2048,        # --cache-ram in MiB
    [switch]$Warm,                # run requests (needed for meaningful RAM numbers)
    [int]$Rounds = 1,
    [double]$CapGB = 0,           # hard working-set cap, 0 = none
    [string[]]$Extra = @(),       # extra llama-server args
    [string]$Tag = '',            # suffix for the log name / output
    [int]$Verbosity = 3
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\..\config.ps1"   # NOTE: defines $Ctx etc.; that's why this script's parameter is called $ProbeCtx

Get-Process llama-server -ErrorAction SilentlyContinue | Stop-Process -Force
for ($k = 0; $k -lt 60 -and ((Get-Process llama-server -ErrorAction SilentlyContinue) -or (Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue)); $k++) { Start-Sleep -Milliseconds 500 }
Start-Sleep 3   # let Windows return the freed memory before measuring "available"
$availBefore = [math]::Round((Get-Counter '\Memory\Available MBytes').CounterSamples[0].CookedValue / 1024, 1)

$args2 = Get-ServerArgs (Get-SelectedModel) $null      # the model picked in the panel, with its profile flags
$args2[$args2.IndexOf('-c') + 1] = $ProbeCtx
$args2.AddRange(@('--cache-ram', $CacheRam, '-lv', $Verbosity)) | Out-Null
if ($Extra.Count) { $args2.AddRange($Extra) | Out-Null }
$log = "$Root\logs\probe-$ProbeCtx$Tag.log"
$quoted = $args2 | ForEach-Object { $s = "$_"; if ($s -match '\s') { '"' + $s + '"' } else { $s } }
$p = Start-Process -FilePath $Exe -ArgumentList $quoted -WindowStyle Hidden -RedirectStandardError $log -RedirectStandardOutput "$log.out" -PassThru
[LlmKillJob]::Add($p.Handle)      # dies with this script
$t0 = Get-Date
while (((Get-Date) - $t0).TotalSeconds -lt 300 -and -not $p.HasExited -and (Get-ServerHealth) -ne 'ok') { Start-Sleep 2 }
if ($p.HasExited) { "ctx=$ProbeCtx$Tag FAILED to load:"; Get-Content $log -Tail 8; return }
$load = [int]((Get-Date) - $t0).TotalSeconds
if ($CapGB -gt 0) { [LlmKillJob]::CapRam($p.Handle, [long]($CapGB * 1GB)) }

$speed = ''
if ($Warm) {
    foreach ($round in 1..$Rounds) {
        $text = (Get-Content "$Root\panel.ps1" -Raw) * 2
        $body = @{ model = 'x'; max_tokens = 300; messages = @(@{ role = 'user'; content = "[$(Get-Random)] Summarize:`n$text" }) } | ConvertTo-Json -Depth 5
        $r = Invoke-RestMethod "http://127.0.0.1:$Port/v1/chat/completions" -Method Post -Body ([Text.Encoding]::UTF8.GetBytes($body)) -ContentType 'application/json; charset=utf-8' -TimeoutSec 900
        $speed += " | r{2}: pp {0:N0} tg {1:N1}" -f $r.timings.prompt_per_second, $r.timings.predicted_per_second, $round
    }
}
$p.Refresh()
$vram = (& nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits).Trim()
$availAfter = [math]::Round((Get-Counter '\Memory\Available MBytes').CounterSamples[0].CookedValue / 1024, 1)
"ctx={0,7}{6} load={1,3}s  ws={2,5:N1}GB  private={3,5:N1}GB  vram={4}MiB  sysAvail {7}->{8}GB {5}" -f `
    $ProbeCtx, $load, ($p.WorkingSet64 / 1GB), ($p.PrivateMemorySize64 / 1GB), $vram, $speed, $Tag, $availBefore, $availAfter
if ($Verbosity -ge 4) {
    Get-Content $log | Select-String 'overflowing|memory breakdown|CUDA0 \(|KV buffer size' | Select-Object -Last 6 | ForEach-Object { '   ' + ($_.Line -replace '^\S+ \w ', '') }
}
$p | Stop-Process -Force; $p.WaitForExit(15000) | Out-Null
