# Headless Ghidra + GhidraMCP server on http://127.0.0.1:8089 (no GUI).
# The agent can import a binary, run auto-analysis, decompile, rename, etc. through the MCP bridge.
# Don't run it while the Ghidra GUI has its own GhidraMCP server started (both use port 8089).
param([int]$Port = 8089, [string]$MaxMem = '6g')

$Root   = Split-Path $PSScriptRoot -Parent
$Ghidra = "$Root\tools\ghidra"
$Data   = "$Root\tools\ghidra-data"
$Jar    = Get-ChildItem "$Ghidra\Ghidra\Extensions\GhidraMCP\lib\GhidraMCP-*.jar" -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty FullName
if (-not $Jar) { throw "GhidraMCP is not installed in $Ghidra. Run install.ps1 (with the reverse-engineering tools)." }
$Java   = if (Test-Path "$Root\tools\jdk\bin\java.exe") { "$Root\tools\jdk\bin\java.exe" } else { 'java' }

$jars = @($Jar)
foreach ($group in 'Framework', 'Features', 'Processors') {
    $jars += Get-ChildItem "$Ghidra\Ghidra\$group\*\lib\*.jar" | ForEach-Object FullName
}
$env:CLASSPATH = $jars -join ';'     # via env var: the list is too long for a command line
New-Item -ItemType Directory -Force "$Data\temp", "$Data\settings", "$Data\cache" | Out-Null

$Host.UI.RawUI.WindowTitle = "Ghidra MCP headless (port $Port) - close to stop"
Write-Host "Ghidra MCP headless server on http://127.0.0.1:$Port  (close this window to stop it)" -ForegroundColor Green
# -D arguments are quoted: PowerShell 5.1 splits an unquoted -Dfoo.bar=x at the dot.
& $Java "-Xmx$MaxMem" '-XX:+UseG1GC' `
    "-Dghidra.home=$Ghidra" '-Dapplication.name=GhidraMCP' `
    "-Djava.io.tmpdir=$Data/temp" "-Djdk.net.unixdomain.tmpdir=$Data/temp" `
    "-Dapplication.settingsdir=$Data/settings" "-Dapplication.cachedir=$Data/cache" "-Dapplication.tempdir=$Data/temp" `
    com.xebyte.headless.GhidraMCPHeadlessServer --bind 127.0.0.1 --port $Port
