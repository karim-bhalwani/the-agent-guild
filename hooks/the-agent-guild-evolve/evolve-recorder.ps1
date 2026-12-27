#Requires -Version 7.4
# Records a fixed code for a failed tool call when the user has turned TAG Evolve on.
# 'tag-evolve enable' registers it; without that, Copilot never starts it.
# It never decides anything: it always prints {} and exits 0.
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
    . (Join-Path $PSScriptRoot '..' 'the-agent-guild-observe' 'observe.ps1') *> $null
    . (Join-Path $PSScriptRoot 'evolve.ps1') *> $null
    Add-TagEvolveFailure -EventText $builder.ToString() *> $null
}
catch { $null = $_ }
exit 0
