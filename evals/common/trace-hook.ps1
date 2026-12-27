# TAG evaluation trace hook. Installed only into throwaway evaluation profiles.
# Appends each preToolUse payload to $env:TAG_EVAL_TRACE and never makes a decision.
# Parallel tool calls run this hook concurrently, so each append holds an exclusive
# lock; without it, simultaneous writes can overwrite part of another record.
try {
    $raw = [Console]::In.ReadToEnd()
    if ($env:TAG_EVAL_TRACE) {
        $line = [Text.Encoding]::UTF8.GetBytes(($raw -replace '\r?\n', ' ') + "`n")
        for ($attempt = 0; $attempt -lt 200; $attempt++) {
            try {
                $stream = [IO.File]::Open(
                    $env:TAG_EVAL_TRACE, [IO.FileMode]::Append, [IO.FileAccess]::Write, [IO.FileShare]::None
                )
                try { $stream.Write($line, 0, $line.Length) } finally { $stream.Dispose() }
                break
            } catch [System.IO.IOException] {
                Start-Sleep -Milliseconds 25
            }
        }
    }
} catch {
    # Tracing must never block a tool call; the runner reports a missing trace.
    $null = $_
}
'{}'
exit 0
