# Hook template

Use this folder to start a new hook. A hook is a small PowerShell script that Copilot runs
on an event, such as before a terminal command.

Version 2.0, updated 28 December 2026.

```mermaid
flowchart LR
    D["Decide: one problem,<br/>one event"] --> T["Write a<br/>failing test"]
    T --> S["Write the<br/>script"]
    S --> R["Register it"]
    R --> M["Measure<br/>the time"]
    M --> V["Independent<br/>review"]
    V --> L["Try it live in a<br/>disposable profile"]
```

This folder is not installed. The [hook design rules](../../docs/architecture.md#118-hook-design-rules)
say what every TAG hook must do. This page helps you to follow them.

## What is in the folder

| File | What it is |
| --- | --- |
| [example-session-start.ps1](example-session-start.ps1) | A tiny hook that adds one fixed sentence when a session starts |
| [example-session-start.json](example-session-start.json) | What its registration looks like |
| [example-session-start.Tests.ps1](example-session-start.Tests.ps1) | Its tests, which start a real process |

Run the example with Pester 5 and PowerShell 7.4:

```powershell
Invoke-Pester -Path .\templates\hook -Output Detailed
```

It changes nothing in your profile, and it does not start Copilot.

## Write your hook

1. **Decide.** Write down the problem, the event, what goes in, what comes out, and what the
   hook does **not** cover.
2. **Copy the test** to `tests\hooks\<category>\` and make it fail for your new behavior. It
   uses the [shared helpers](../../tests/hooks/HookTestHelpers.ps1).
3. **Copy the script** to `hooks\<category>\` and make the test pass.
4. **Register it.** Add it to `ci/generate_hook_registrations.py` and run that script. Do not
   edit `hooks\*.json` by hand.
5. **Measure it.** Set a time budget first, then time at least 100 real runs. Put the numbers
   in [measurements](../../docs/measurements.md).
6. **Get a review,** then try it live in a disposable profile. Passing tests do not prove that
   Copilot runs the hook.
7. **Add it to the [hook catalog](../../docs/architecture.md#11-hooks-subsystem).**

**Categories** are folders for source and tests: `core`, `data`, `safety`, `ai`, `observe`, and
`evolve`. They do not switch hooks on or off, and they are not permissions. Add a category only
with its first real hook.

## What may a hook return?

```mermaid
flowchart LR
    E["Event"] --> V{"An event this<br/>hook handles?"}
    V -->|"no"| N["Return {}<br/>no decision"]
    V -->|"yes"| C{"What did<br/>it find?"}
    C -->|"nothing"| N
    C -->|"a problem"| P["Warn, mask,<br/>or deny"]
    C -->|"it cannot tell"| U["Never report<br/>it as clean"]
```

- **Never return `allow`.** It gives a permission. `{}` means "no decision".
- **Return one JSON object,** and write diagnostics to stderr. Never include commands, file
  contents, paths, or secrets.
- **Do not copy the example's `exit 1` into a guard.** A failing `preToolUse` hook can block
  normal work.
- **Each event has its own rules.** Read the
  [official reference](https://docs.github.com/en/copilot/reference/hooks-reference) for yours.

A check has four possible results. Keep them apart:

| Result | Meaning |
| --- | --- |
| `CLEAN` | The check finished and found nothing |
| `FINDING` | The check found something |
| `SKIPPED` | Not something this hook looks at |
| `INCONCLUSIVE` | The check could not finish |

## Lessons we learned

**Read structure, not words.** `echo "git push --force"` is not a forced push.

- Parse JSON once, and compare exact field values. Use `ConvertFrom-Json -NoEnumerate`, so that
  a list with one item does not turn into that item.
- Use PowerShell's own parser for commands. Never run the input to find out what it means.
- Use regular expressions only for real text patterns, with a limit on size and time.
- Use file system functions for paths. Watch for links, junctions, spaces, and Unicode.

**Judge each match by itself.** A harmless example key must not hide a real key next to it.
Words such as `TEST` or `SAMPLE` do not make a value safe.

**Say when you do not know.** An alias, a wrapper, or a command built at run time can stay
unresolved. Do not call it safe.

**Set limits** on input, file size, time, and output, and test them.

**Set UTF-8 on both sides.** If only the parent process uses it, paths with special characters
break on Windows. Keep a test with real Unicode text.

**Expect parallel calls.** Two hooks can run at once, so avoid shared files.

**Keep an iterator's state** when you walk a Markdown tree. Copying it can loop forever.

## Test it

Use made-up data only, and never run a dangerous sample command. Cover:

- normal input, and harmless input that looks similar,
- broken input, and events for other tools,
- the exact output, the exit code, and what must **not** appear in it,
- every fallback, such as a missing or broken script or a missing tool, with the same output check,
- side effects, time limits, and two calls at the same time.

For a guard, label the good and bad examples **before** you write the code. Count wrong
refusals, missed cases, and unknown cases separately. No failures in a small set does not mean
no failures in real use.

## Record health with Observe

Observe is the only place where a hook may write a log. Add this to your script:

```powershell
$observeClock = [System.Diagnostics.Stopwatch]::StartNew()
try { . (Join-Path $PSScriptRoot '..\the-agent-guild-observe\observe.ps1') } catch { }
function Send-TagObserve {
    param([string]$EventName, [string]$Outcome, [string]$Decision, [string]$Category)
    try {
        if (Get-Command Write-TagObserveEvent -ErrorAction Ignore) {
            Write-TagObserveEvent -Hook '<name>' -Event $EventName -Outcome $Outcome `
                -Decision $Decision -Category $Category -ElapsedMilliseconds $observeClock.ElapsedMilliseconds
        }
    } catch { }
}
```

- Call `Send-TagObserve` after the output and before `exit`. Never pass text from the event.
- Add the hook's name to the lists in `observe.ps1` and `tag-observe.ps1`, both in
  `hooks/the-agent-guild-observe/`, and to their tests. Otherwise its records are dropped
  without a message.

## Before you ask for a review

- [ ] One problem, one event, and a clear answer for unknown input and errors
- [ ] The right category, and tests in the matching folder
- [ ] No hidden permission, file write, network call, or recorded content
- [ ] Observe knows the hook's name, if it records events
- [ ] Tests cover good, bad, private, and unexpected input
- [ ] The time, the limits, and how to turn it off are written down

How to install, turn off, and roll back hooks is in the [README](../../README.md#install) and the
[installation model](../../docs/architecture.md#7-installation-and-profile-model).

## Sources

Check these again when you change a hook:

- [VS Code hook configuration](https://code.visualstudio.com/docs/agent-customization/hooks)
- [Copilot hooks reference](https://docs.github.com/en/copilot/reference/hooks-reference)
- [PowerShell parser](https://learn.microsoft.com/en-us/dotnet/api/system.management.automation.language.parser.parseinput)
- [Markdown in PowerShell](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.utility/convertfrom-markdown)
- [Pester assertions](https://pester.dev/docs/v5/commands/Should)
