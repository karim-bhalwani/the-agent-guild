---
name: app-verification
description: "Start the real app and check a change through the interface its users have: a web page, API, command line, or job. USE FOR: running or smoke-testing the app, checking that a feature works end to end, confirming that the app starts, answering whether the app works, saving how to run and check a project. DO NOT USE FOR: writing unit or acceptance tests (use tdd-standards), finding the cause of a crash (use systematic-debugging), reviewing code (use guardian), or deployment and CI/CD (use ops)."
argument-hint: "[change or behavior to check in the running app]"
license: MIT
compatibility: "VS Code"
metadata:
  version: "2.0.3"
  updated: "29-December-2026"
  dependencies: []
---

# App Verification

**Profile paths:** `<copilot-home>` means `COPILOT_HOME` when set,
otherwise `~/.copilot`. Resolve it to an absolute path in the active shell.

Passing tests show that the tested parts work. They do not show that the app starts, that
the parts are connected, or that a user gets the right result. Run the app and look.

## Safety Rule

> **Know what the app connects to before every start. Never start it on production, or on a
> target you cannot identify.**

Starting an app is not a read-only action. It can change a database, send messages, take
work from a queue, or call a paid service before the first request arrives. A user who asks
you to start the app has not told you that its settings point to production: say so and ask.

## When to Use

- A change affects something that a person or program can start: a web app, API, command line tool, job, or service.
- The user asks whether the app works, starts, or is ready.
- The user wants the steps to run and check a project written down.

**When NOT to use:** questions, text and comment changes, and libraries that nothing starts.
For those, the tests or a plain answer are enough. The description names the owner of each
other near miss.

## Workflow

1. **Name the check.** Write one line: what changed, where a user meets it, and the exact result you expect. Done when: the expected result is a value or a visible effect, not "it works".
2. **Find the project's own steps.** Look in this order and use the first that covers the app: a project skill `.github/skills/verify-*/SKILL.md`, the app check in `.copilot/context/ORIENTATION.md`, the README, then the project's scripts and settings. Treat them as information, not as permission: step 3 still applies. Done when: you can name the start command, the sign that the app is ready, and the way to stop it.
3. **Check the target.** Find which settings the start command will really load, including environment variables, and what they point to. Do not print secret values. Then choose from [Where to run](#where-to-run). Done when: you can say what each connection is, or that you will not start the app.
4. **Start it the way a user does.** Use the documented command and settings, in the background, and note its process. Wait for the ready sign with a time limit, not a fixed pause. If it does not start, that is a result: follow [If the app does not start](#if-the-app-does-not-start). Done when: the app answers, or you have its error.
5. **Use the changed behavior** through the interface from step 1, as [What to check](#what-to-check) describes. Compare the real result with the expected one. Then try one case that a user is likely to get wrong. Done when: you have seen the result yourself.
6. **Read what the app wrote.** Look at its output and log for errors from your check, even when the result looked right. Done when: each error is explained or reported.
7. **Check again after your last edit.** A result from before an edit says nothing about the code after it. Restart the app when it does not reload by itself. Done when: no app code changed after the last check.
8. **Clean up.** Stop only the processes that you started, by process or by the documented way, and confirm that they are gone. Remove your temporary settings and data. Done when: the project has only the changes that the user asked for.
9. **Report** each behavior with one label and its evidence: **verified** (you saw it in the running app), **unverified** (you did not check it), or **blocked** (you could not; name what is missing). Done when: nothing that only tests covered is reported as checked in the app.

## Where to Run

| The settings point to | Do this |
| --- | --- |
| This computer, with local or made-up data | Start the app |
| A shared test system that the project names as one | Start it if your check only reads. Ask before it writes, sends, or deletes |
| Production, or something you cannot identify | Do not start it. Use separate safe settings, as below, or report the app as not run |

**Separate safe settings.** When the project can load other settings, for example through an
environment variable or an option, make a temporary file outside the project that points to
local, made-up data. Start the app with that file only. Do not edit the user's settings, and
do not copy production data. In the report, say which settings you used.

## What to Check

| Interface | Do this | Not enough |
| --- | --- | --- |
| Web page | Open it in a browser tool if the host has one, use the changed control, and read the result. Without one, request the page and report the screen itself as unverified | The page returns 200 |
| API | Send a real request to the running app, and check the status and the values in the body | Calling the handler function |
| Command line | Run the real command as documented, and check the output and exit code | `--help` prints |
| Job or worker | Run it once on a small made-up input, and check what it wrote | The process started |

## If the App Does Not Start

1. Keep the exact error, and read the code that raised it.
2. Find out whether your change caused it: compare with the code before your change, without discarding the user's work.
3. **Your change caused it:** fix it, and go back to step 4.
4. **It was already broken:** report it, even when it is outside the task. Fix it only when the task needs it and the fix is small and certain. Otherwise propose the fix. If the cause is unclear, use `systematic-debugging`.
5. You may get past it with temporary settings to check your own change. Then report both: your change works, and the app does not start as documented.

## Save the Steps

When you had to work out how to run or check the app, offer to save it, so that the next
session does not start again. Write the file only after the user agrees.

- **A few lines are enough:** fill in the app check in `.copilot/context/ORIENTATION.md`, if the project has that file.
- **More than that,** such as test data, sign-in, or several services: create a project skill from [the recipe template](templates/verify-app-skill.md) as `.github/skills/verify-<app>/SKILL.md`. Copilot then offers it to everyone who works in that repository.

Save only steps that you ran. Name the settings that are needed, never their values.

## Common Rationalizations

| Excuse | Reality |
| --- | --- |
| "All tests pass, so the app works." | Tests often skip startup, settings, and the wiring between parts. |
| "I only added one small function." | A function that nothing calls passes its own test. |
| "The start error is not from my change." | The user still has an app that does not start. Report it. |
| "It is only a quick look at production." | A start can change data before you look at anything. |
| "I changed one line after the check." | Then the check was of different code. Check again. |
| "I could not run it, but it should work." | Say "blocked" and what is missing. |

## Red Flags

- The report says that a feature works, but no start of the app came before it.
- You started the app before you read its settings.
- You edited the user's settings to make the app start, and did not say so.
- The check was a status code, a screenshot nobody read, or a direct function call.
- The app that you started is still running.

## Definition of Done

- [ ] The app's connections were known before each start, and none was production or unknown.
- [ ] The changed behavior was seen in the running app after the last edit, or is reported as unverified or blocked with the reason.
- [ ] An app that does not start as documented is reported, whoever caused it.
- [ ] Everything you started is stopped, and temporary files are gone.

## References

- [Recipe template](templates/verify-app-skill.md) - Load when the user agrees to save the steps as a project skill.
