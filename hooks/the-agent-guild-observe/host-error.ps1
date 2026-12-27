#Requires -Version 7.4
# observe.host-error: records that Copilot reported an error, so that it does not vanish.
# Keeps only where the error happened, never its message, name, or stack. Always prints {} and exits 0.

$clock = [System.Diagnostics.Stopwatch]::StartNew()
try {
    [Console]::InputEncoding = [System.Text.UTF8Encoding]::new($false)
    [Console]::Out.WriteLine('{}')
    $limit = 1048576
    $buffer = [char[]]::new(8192)
    $builder = [System.Text.StringBuilder]::new()
    while ($builder.Length -le $limit) {
        $read = [Console]::In.Read($buffer, 0, [Math]::Min($buffer.Length, $limit + 1 - $builder.Length))
        if ($read -eq 0) { break }
        $null = $builder.Append($buffer, 0, $read)
    }
    $category = 'OtherError'
    $document = [System.Text.Json.JsonDocument]::Parse($builder.ToString())
    try {
        $context = [System.Text.Json.JsonElement]::new()
        if ($document.RootElement.TryGetProperty('errorContext', [ref]$context)) {
            $category = switch -CaseSensitive ("$context") {
                'model_call' { 'ModelCall' }
                'tool_execution' { 'ToolExecution' }
                'system' { 'System' }
                'user_input' { 'UserInput' }
                default { 'OtherError' }
            }
        }
    }
    finally { $document.Dispose() }
    . (Join-Path $PSScriptRoot 'observe.ps1') *> $null
    Write-TagObserveEvent -Hook 'host-error' -Event 'hook.completed' -Outcome 'FINDING' `
        -Category $category -ElapsedMilliseconds $clock.ElapsedMilliseconds *> $null
}
catch { $null = $_ }
exit 0
