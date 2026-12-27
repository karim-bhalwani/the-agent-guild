---
name: "PowerShell Coding Standards"
description: "PowerShell 7 conventions: strict mode, advanced functions, ShouldProcess, safe path and command handling, object output, and PSScriptAnalyzer."
applyTo: "**/*.ps1, **/*.psm1, **/*.psd1"
version: "2.0.1"
updated: "28-December-2026"
---

# PowerShell Coding Standards

## Style

- Target PowerShell 7.4+ (`pwsh`) unless the repo declares another minimum with `#Requires -Version`. No Windows-PowerShell-only cmdlets.
- Use approved verbs (`Get-Verb`) and full cmdlet names, not aliases.
- Run `Invoke-ScriptAnalyzer` (PSScriptAnalyzer) with the repo's settings file on changed scripts; it owns formatting and naming style.
- Quote string literals with single quotes unless interpolation is needed.

## Strictness & Errors

- Every script starts with `Set-StrictMode -Version Latest` and `$ErrorActionPreference = 'Stop'`. Override per call with `-ErrorAction SilentlyContinue` only on best-effort calls.
- In new scripts, set `$PSNativeCommandUseErrorActionPreference = $true` so failing native commands throw. Otherwise check `$LASTEXITCODE` after every native call.
- Never swallow errors silently; log them or rethrow.

## Functions and Parameters

- Give every function `[CmdletBinding()]` and a `param()` block; do not parse `$args` manually.
- Add `SupportsShouldProcess` to functions that change state, and guard the change with `$PSCmdlet.ShouldProcess()`.
- Type every parameter (`[string]`, `[hashtable]`, `[switch]`). Mark required params with `[Parameter(Mandatory)]`.
- Prefer `[switch]` over `[bool]` for flags.

## Safety and Output

- Build paths with `Join-Path`, and pass data-derived paths with `-LiteralPath`.
- Never call `Invoke-Expression` on data or user input. Call commands directly with argument arrays or splatting.
- Output objects to the pipeline. Use `Write-Verbose` or `Write-Information` for diagnostics, not `Write-Host`, except for messages that must always be visible to the user.
