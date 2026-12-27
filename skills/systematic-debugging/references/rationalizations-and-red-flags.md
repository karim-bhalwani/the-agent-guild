# Common Rationalizations and Red Flags

## Common Rationalizations (and Why They Fail)

| Rationalization                                             | Why It Fails                                          | Required Response                                                        |
| ----------------------------------------------------------- | ----------------------------------------------------- | ------------------------------------------------------------------------ |
| "It's probably X, let me just change it"                    | Unverified hypothesis becomes a random mutation       | Form a hypothesis, test it first                                         |
| "One more fix attempt" after 3 failures                     | You are debugging a symptom, not the cause            | Stop. Run Phase 1 again from scratch                                     |
| "This is a simple fix, investigation would take too long"   | Simple-looking bugs routinely have non-obvious causes | Simple bugs take ~5 min to investigate; wrong fixes cost hours of rework |
| "We made a similar change last time"                        | Bugs in complex systems are context-sensitive         | Confirm the exact same context applies before copying                    |
| "I already know what's wrong"                               | Confirmation bias leads to missed root causes         | Still run Phase 1; let evidence confirm or refute                        |
| "Let me try a slightly different approach" after 3 failures | Without root cause, all approaches are guesses        | Three failures -> architectural escalation, not a fourth guess           |

## Red Flags

Stop and re-read the Iron Law if you notice yourself doing any of these:

- Editing a file without knowing which test will fail if the edit is wrong
- Running the same failing command twice with only minor parameter changes
- Asking "what else could I try?" instead of "what does the evidence say?"
- Fixing in multiple locations simultaneously (one fix at a time)
- Declaring "fixed" before a test or fresh evidence confirms it
