<#
.SYNOPSIS
  Smoke test for the control panel and its API. Run it after changing panel.ps1, panel.html or config.ps1.
.DESCRIPTION
  The test starts its own hidden panel, by default on port 8079: CLOSE "LLM Server" FIRST,
  or use -PanelPort 18079 to test a DIFFERENT copy (e.g. a git clone) on spare ports (18079 + 18080) while
  your install keeps running. It refuses to run while this same install's model is loaded.
  Default (about 15 s, no GPU use): pages, API, security checks, RAM-slider planner, settings round trip
  (your settings.json is restored afterwards), agents list, clean shutdown.
  -WithModel (about 2 min more): also loads the model with your saved RAM setting, runs the test prompt,
  then hard-kills the panel and checks that the job object took llama-server down with it.
.EXAMPLE
  .\dev\smoke-test.ps1
  .\dev\smoke-test.ps1 -WithModel
  .\dev\smoke-test.ps1 -PanelPort 18079     # a second copy, next to a running LLM Server of another install
#>
param([switch]$WithModel, [int]$PanelPort = 8079)
$ErrorActionPreference = 'Stop'
$Root = Split-Path $PSScriptRoot -Parent
$Base = "http://localhost:$PanelPort"
$H = @{ 'X-LLM-Panel' = '1' }
$script:pass = 0; $script:fail = 0

function Check([string]$name, [scriptblock]$test) {
    try {
        $r = & $test
        if ($r -eq $false) { throw 'returned false' }
        Write-Host "  PASS  $name" -ForegroundColor Green; $script:pass++
    } catch {
        Write-Host "  FAIL  $name : $($_.Exception.Message)" -ForegroundColor Red; $script:fail++
    }
}
function Get-StatusCode([string]$url, [string]$method = 'GET', [hashtable]$headers = @{}, [string]$hostHeader = $null) {
    $req = [System.Net.HttpWebRequest]::Create($url)
    $req.Method = $method; $req.Timeout = 5000
    if ($hostHeader) { $req.Host = $hostHeader }
    foreach ($k in $headers.Keys) { $req.Headers[$k] = $headers[$k] }
    if ($method -eq 'POST') { $req.ContentLength = 0 }
    try { $resp = $req.GetResponse(); $code = [int]$resp.StatusCode; $resp.Close(); return $code }
    catch [System.Net.WebException] { if ($_.Exception.Response) { return [int]$_.Exception.Response.StatusCode }; throw }
}
function Post-Json([string]$path, $obj) {
    Invoke-RestMethod "$Base$path" -Method Post -Headers $H -ContentType 'application/json' -Body ($obj | ConvertTo-Json -Compress) -TimeoutSec 30
}

# ---- preconditions ----
if (Get-NetTCPConnection -LocalPort $PanelPort -State Listen -ErrorAction SilentlyContinue) { Write-Host "Port $PanelPort is in use: close LLM Server first, or use -PanelPort 18079." -ForegroundColor Red; exit 1 }
if ($WithModel -and (Get-Process llama-server -ErrorAction SilentlyContinue)) { Write-Host 'llama-server is running: close LLM Server first.' -ForegroundColor Red; exit 1 }
# The test panel stops any llama-server of THIS install when it starts, so never run it next to this install's own server.
if (Get-Process llama-server -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq "$Root\bin\llama-server.exe" }) {
    Write-Host 'This install''s model is running: close LLM Server first. (-PanelPort only helps when testing a different copy.)' -ForegroundColor Red; exit 1
}

$settingsBackup = if (Test-Path "$Root\settings.json") { Get-Content "$Root\settings.json" -Raw } else { $null }
$ps = "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe"
$env:LLM_PANEL_PORT = "$PanelPort"; $env:LLM_PORT = "$(if ($PanelPort -eq 8079) { 8080 } else { $PanelPort + 1 })"
$panel = Start-Process $ps -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$Root\panel.ps1`"", '-NoModel', '-NoBrowser' -WindowStyle Hidden -PassThru
Remove-Item Env:LLM_PANEL_PORT, Env:LLM_PORT
try {
    for ($i = 0; $i -lt 40; $i++) { Start-Sleep -Milliseconds 250; try { $null = Invoke-RestMethod "$Base/api/ping" -TimeoutSec 1; break } catch {} }

    Write-Host "`nPages" -ForegroundColor Cyan
    Check 'GET / serves the panel'            { (Invoke-WebRequest "$Base/" -UseBasicParsing).Content -match 'Local LLM control' }
    Check 'GET /guide serves the user guide'  { (Invoke-WebRequest "$Base/guide" -UseBasicParsing).Content -match 'user guide' }
    Check 'GET /dev serves the developer docs' { (Invoke-WebRequest "$Base/dev" -UseBasicParsing).Content -match 'developer' }
    Check 'unknown path -> 404'               { (Get-StatusCode "$Base/nope") -eq 404 }

    Write-Host "`nSecurity" -ForegroundColor Cyan
    Check 'POST without X-LLM-Panel -> 403'   { (Get-StatusCode "$Base/api/stop" 'POST') -eq 403 }
    Check 'foreign Host header -> 403'        { (Get-StatusCode "http://127.0.0.1:$PanelPort/api/ping" 'GET' @{} "evil.example:$PanelPort") -eq 403 }
    Check 'panel not reachable on LAN IP'     {
        $ip = (Invoke-RestMethod "$Base/api/status").lan_ip
        if (-not $ip) { return $true }
        try { $null = Invoke-WebRequest "http://${ip}:$PanelPort/api/ping" -UseBasicParsing -TimeoutSec 2; $false } catch { $true }
    }

    Write-Host "`nStatus" -ForegroundColor Cyan
    $st = Invoke-RestMethod "$Base/api/status"
    Check 'status: model stopped (-NoModel)'  { $st.state -eq 'stopped' }
    Check 'status: GPU info present'          { $st.gpu.total_mb -gt 0 }
    Check 'status: reports the model'         { $st.PSObject.Properties.Name -contains 'model_name' }

    Write-Host "`nRAM slider planner" -ForegroundColor Cyan
    $cfg = Invoke-RestMethod "$Base/api/settings"
    Check 'settings: tiers and perf points'   { $cfg.tiers.Count -ge 2 -and $cfg.perf.Count -ge 2 -and $cfg.perf[0].gb -gt 0 }
    Check 'settings: min < max <= total'      { $cfg.min_gb -lt $cfg.max_gb -and $cfg.max_gb -le $cfg.total_gb }
    foreach ($t in $cfg.tiers) {
        $tier = $t
        Check "slider $($tier.min_gb) GB -> ctx $($tier.ctx)" { $r = Post-Json '/api/settings' @{ ram_gb = $tier.min_gb }; $r.result -eq 'saved' -and $r.plan.ctx -eq $tier.ctx }
    }
    Check 'slider clamps below minimum'       { (Post-Json '/api/settings' @{ ram_gb = 1 }).plan.ram_gb -eq $cfg.min_gb }
    Check 'top of slider = no limit'          { (Post-Json '/api/settings' @{ ram_gb = 999 }).plan.unlimited -eq $true }
    Check '1M button -> ctx 1048576, no limit' { $r = Post-Json '/api/settings' @{ mode = '1m' }; $r.plan.ctx -eq 1048576 -and $r.plan.unlimited }
    Check 'slider leaves 1M mode'             { $r = Post-Json '/api/settings' @{ ram_gb = 20 }; $r.plan.mode -eq '' -and (Invoke-RestMethod "$Base/api/settings").mode -eq '' }

    Write-Host "`nModels" -ForegroundColor Cyan
    $md = Invoke-RestMethod "$Base/api/models"
    Check 'models: folder and list'           { $md.dir -and $null -ne $md.models }
    Check 'models: missing folder -> error'   { try { $null = Post-Json '/api/models/dir' @{ dir = 'Z:\does\not\exist' }; $false } catch { $true } }
    Check 'models: file outside folder -> refused' { try { $null = Post-Json '/api/models/select' @{ path = "$env:WINDIR\notepad.exe" }; $false } catch { $true } }
    $tmp = Join-Path $env:TEMP "llm-smoke-models-$PID"
    New-Item -ItemType Directory -Force "$tmp\sub" | Out-Null
    foreach ($n in 'One-Q4_K_M.gguf', 'mmproj-One-f16.gguf', 'sub\Two-00001-of-00002.gguf', 'sub\Two-00002-of-00002.gguf', 'sub\Three-00001-of-00003.gguf') { Set-Content "$tmp\$n" 'x' }
    try {
        $null = Post-Json '/api/models/dir' @{ dir = $tmp }
        $l = @((Invoke-RestMethod "$Base/api/models").models)
        Check 'models: scan groups splits, skips mmproj' { $l.Count -eq 3 -and ($l | Where-Object name -eq 'Two').complete -and -not ($l | Where-Object name -eq 'Three').complete }
        Check 'models: incomplete model refused'  { try { $null = Post-Json '/api/models/select' @{ path = ($l | Where-Object name -eq 'Three').path }; $false } catch { $true } }
        $one = ($l | Where-Object name -eq 'One-Q4_K_M').path
        Check 'models: select saves (model stopped)' { (Post-Json '/api/models/select' @{ path = $one }).result -eq 'saved' -and (Invoke-RestMethod "$Base/api/models").selected -eq $one }
        Check 'models: RAM slider keeps the choice' { $null = Post-Json '/api/settings' @{ ram_gb = 16 }; (Get-Content "$Root\settings.json" -Raw | ConvertFrom-Json).model -eq $one }
        Check 'models: status shows an untuned model' { $s2 = Invoke-RestMethod "$Base/api/status"; $s2.model_name -eq 'One-Q4_K_M' -and $s2.model_tuned -eq $false }
        Check 'models: back to the default folder' { (Post-Json '/api/models/dir' @{ dir = '' }).dir -eq "$Root\models" }
    } finally { Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue }
    # put the user's model choice back before the agent / model checks
    if ($null -ne $settingsBackup) { Set-Content "$Root\settings.json" $settingsBackup -Encoding utf8 -NoNewline } else { Remove-Item "$Root\settings.json" -ErrorAction SilentlyContinue }

    Write-Host "`nAgents" -ForegroundColor Cyan
    $ag = Invoke-RestMethod "$Base/api/agents"
    Check 'agents list has the 6 tools'       { $ag.agents.Count -eq 6 }
    Check 'unknown agent -> error'            { try { $null = Post-Json '/api/agents/start' @{ id = 'nope' }; $false } catch { $true } }
    Check 'bad project folder -> error'       { try { $null = Post-Json '/api/agents/start' @{ id = 'code-web'; folder = 'Z:\does\not\exist' }; $false } catch { $true } }

    if ($WithModel) {
        Write-Host "`nModel (this loads the model)" -ForegroundColor Cyan
        if ($settingsBackup) { Set-Content "$Root\settings.json" $settingsBackup -Encoding utf8 -NoNewline }
        $null = Post-Json '/api/start' @{ lan = $false }
        $t0 = Get-Date
        do { Start-Sleep 3; $st = Invoke-RestMethod "$Base/api/status" } while ($st.state -ne 'ready' -and -not $st.crashed -and ((Get-Date) - $t0).TotalSeconds -lt 240)
        Check "model ready ($([int]((Get-Date) - $t0).TotalSeconds)s)" { $st.state -eq 'ready' }
        $plan = Invoke-RestMethod "$Base/api/settings"
        Check 'running context = planned context' { $st.ctx -eq $plan.applied.ctx }
        Check 'RAM cap respected'                 { $plan.applied.unlimited -or $st.ram_gb -le $plan.applied.ram_gb + 0.2 }
        $t = Invoke-RestMethod "$Base/api/test" -Method Post -Headers $H -TimeoutSec 300
        Check "test prompt answered ($($t.gen_tps) tok/s)" { $t.ok -and $t.content.Length -gt 0 }
        Write-Host '  ...hard-killing the panel to test the job object' -ForegroundColor DarkGray
        Stop-Process -Id $panel.Id -Force; Start-Sleep 4
        Check 'llama-server died with the panel'  { -not (Get-Process llama-server -ErrorAction SilentlyContinue) }
    } else {
        Write-Host "`nShutdown" -ForegroundColor Cyan
        $null = Invoke-RestMethod "$Base/api/panel/quit" -Method Post -Headers $H -TimeoutSec 5
        Start-Sleep 2
    }
    Check "panel port $PanelPort released"     { -not (Get-NetTCPConnection -LocalPort $PanelPort -State Listen -ErrorAction SilentlyContinue) }
} finally {
    if (-not $panel.HasExited) { Stop-Process -Id $panel.Id -Force -ErrorAction SilentlyContinue }
    if ($null -ne $settingsBackup) { Set-Content "$Root\settings.json" $settingsBackup -Encoding utf8 -NoNewline } else { Remove-Item "$Root\settings.json" -ErrorAction SilentlyContinue }
}
$color = if ($script:fail) { 'Red' } else { 'Green' }
Write-Host ("`n{0} passed, {1} failed" -f $script:pass, $script:fail) -ForegroundColor $color
exit $script:fail
