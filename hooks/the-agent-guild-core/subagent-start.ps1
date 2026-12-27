#Requires -Version 7.4
# core.subagent-start: puts the dispatch rules in front of every subagent's prompt.
# The text is fixed and the event is not read. Always exits 0.

try {
    [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
    $rules = @(
        'TAG dispatch rules for this subagent:'
        '- Work only on the task below. If it names allowed or forbidden paths, stay inside them.'
        '- Do not commit, push, merge, publish, or delete. Return a proposed action instead.'
        '- You cannot ask the user. If something you need is missing, stop and report it.'
        '- End with a status (DONE, DONE_WITH_CONCERNS, NEEDS_CONTEXT, or BLOCKED), any Task ID and Plan ID you were given, the files you changed, and the output of the checks you ran. Say so when you ran none.'
    ) -join "`n"
    [Console]::Out.WriteLine((ConvertTo-Json -InputObject ([ordered]@{ additionalContext = $rules }) -Compress))
}
catch { [Console]::Out.WriteLine('{}') }
exit 0
