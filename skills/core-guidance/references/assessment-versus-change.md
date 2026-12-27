# Assessment Versus Change Authority

## Overview

Distinguish strictly between read-only evaluation/diagnosis tasks and modifying operations. This prevents unintended side-effects, unsolicited refactoring, and unexpected working tree mutations.

## Policy Rules

1. **Read-Only Assessment**:
   - Queries requesting audit, exploration, review, security analysis, or performance assessment are read-only.
   - Do not create, modify, rename, or delete files during an assessment turn unless specifically asked to apply fixes.
   - Summarize findings, risks, and proposed remedies without making premature mutations.

2. **Explicit Change Authorization**:
   - Code or configuration changes require an explicit user request, an approved spec, an assigned plan task, or a clear change command.
   - Confine modifications to the requested scope.
   - Do not perform unsolicited stylistic reformatting, whitespace cleanups, or unrelated refactoring across unaffected files.

3. **Safe Fallbacks**:
   - When in doubt whether a prompt is asking for analysis vs modification, provide the analysis first and present concrete proposed changes for user confirmation.
