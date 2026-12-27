# Sample Prompt

A well-structured prompt has four parts, in this order: the whole task, the context, the finish line, and when to stop.

```text
Task: Summarize the attached incident report for the engineering leads.

Context:
[Attach or paste the document. Attach charts and screenshots instead of retyping them.]

Done means:
- Exactly 3 factual bullets: what failed, the root cause, and the follow-up owner
- Each bullet quotes or cites the section it comes from
- A final line lists anything you couldn't confirm from the document

Stop and ask only if the document names no root cause.
```

Quality criteria:

- The finish line is observable (count, format, citation), not "make it good"
- No "think step by step" lines; ask for a short rationale only if you need one
- Gaps are reported, not filled in


