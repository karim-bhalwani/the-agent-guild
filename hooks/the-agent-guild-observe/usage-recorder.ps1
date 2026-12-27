#Requires -Version 7.4
# Records the use of TAG skills, subagents, and MCP tools when the user has turned usage on.
# 'tag-observe enable-usage' registers it; without that, Copilot never starts it.
# It never decides anything: it always prints {} and exits 0.
param([string]$EventName)

try {
    [Console]::InputEncoding = [System.Text.UTF8Encoding]::new($false)
    [Console]::Out.WriteLine('{}')
    $limit = 1048576
    $buffer = [char[]]::new(65536)
    $builder = [System.Text.StringBuilder]::new()
    while ($builder.Length -le $limit) {
        $read = [Console]::In.Read($buffer, 0, [Math]::Min($buffer.Length, $limit + 1 - $builder.Length))
        if ($read -eq 0) { break }
        $null = $builder.Append($buffer, 0, $read)
    }
    . (Join-Path $PSScriptRoot 'observe.ps1') *> $null
    . (Join-Path $PSScriptRoot 'usage.ps1') *> $null
    Add-TagRecorderUsage -EventName $EventName -EventText $builder.ToString() *> $null
}
catch { $null = $_ }
exit 0
