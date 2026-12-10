<#
.SYNOPSIS
  Speed benchmark against the RUNNING model server (start it from the panel first).
.DESCRIPTION
  Sends a fresh, uncached prompt of about -PromptKTokens thousand tokens and asks for -GenTokens tokens back,
  -Rounds times. Prints prompt-processing (pp) and generation (tg) speed per round. Round 1 after a model
  start is always slow (cold SSD reads); judge by rounds 2+.
.EXAMPLE
  .\dev\bench.ps1
  .\dev\bench.ps1 -PromptKTokens 30 -Rounds 2
#>
param([int]$PromptKTokens = 8, [int]$GenTokens = 200, [int]$Rounds = 3, [int]$Port = 8080)
$ErrorActionPreference = 'Stop'

$src = Get-Content "$PSScriptRoot\..\docs\guide.html" -Raw          # ~9k tokens of varied text
$text = ''
while ($text.Length -lt $PromptKTokens * 1000 * 3.5) { $text += $src }
$text = $text.Substring(0, [int]($PromptKTokens * 1000 * 3.5))

$headers = @{}
if ((Test-Path "$PSScriptRoot\..\logs\server.mode") -and (Get-Content "$PSScriptRoot\..\logs\server.mode" -Raw).Trim() -eq 'lan') {
    $headers.Authorization = 'Bearer ' + (Get-Content "$PSScriptRoot\..\api-key.txt" -Raw).Trim()
}
foreach ($r in 1..$Rounds) {
    $prompt = "[$([guid]::NewGuid())]`n$text`n`nSummarize the above in two sentences."   # the guid defeats the prompt cache
    $body = @{ model = 'x'; max_tokens = $GenTokens; messages = @(@{ role = 'user'; content = $prompt }) } | ConvertTo-Json -Depth 5
    # PowerShell 5.1 sends string bodies as Latin-1: always send UTF-8 bytes
    $res = Invoke-RestMethod "http://127.0.0.1:$Port/v1/chat/completions" -Method Post -Headers $headers `
        -Body ([Text.Encoding]::UTF8.GetBytes($body)) -ContentType 'application/json; charset=utf-8' -TimeoutSec 1800
    $t = $res.timings
    $acc = if ($t.draft_n) { ' | MTP accept {0:P0}' -f ($t.draft_n_accepted / $t.draft_n) } else { '' }
    "round {0}: pp {1,6} tok @ {2,6:N0} t/s | tg {3,4} tok @ {4,5:N1} t/s{5}" -f $r, $t.prompt_n, $t.prompt_per_second, $t.predicted_n, $t.predicted_per_second, $acc
}
