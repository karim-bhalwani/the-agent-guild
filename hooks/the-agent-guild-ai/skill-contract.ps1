#Requires -Version 7.4
# ai.skill-contract: warns when an edited SKILL.md has a problem that makes Copilot leave the skill out.
# Each rule was seen in a live check of VS Code 1.151.1, where the error went only to a log file.
# The documentation also forbids a missing or different name, but VS Code loads those skills, so they are not reported.
# A library: the-agent-guild-core/file-advisors.ps1 loads it for a SKILL.md edit, so no extra process starts.
# It reads only simple top-level fields. When a value needs a real YAML parser, it says nothing.

function Get-SkillContractValue {
    # A one-line YAML value as @{ State; Text }. State: text, unknown, or invalid.
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([AllowEmptyString()][string]$Raw)

    $value = $Raw.Trim()
    if ($value -cmatch '^"([^"\\]*)"\s*(?:\s#.*)?$' -or $value -cmatch "^'([^']*)'\s*(?:\s#.*)?`$") {
        return @{ State = 'text'; Text = $Matches[1] }
    }
    if ($value -cmatch '^["''|>&*!%@`{\[]') { return @{ State = 'unknown'; Text = '' } }
    # Matches one character before '#', not a run of spaces, which would take quadratic time.
    $value = ($value -creplace '(?:^|\s)#.*$', '').TrimEnd()
    return @{ State = if ($value -cmatch ':(?:\s|$)') { 'invalid' } else { 'text' }; Text = $value }
}

function Get-SkillContractIssue {
    # The issue code for one file, or nothing. Nothing for a path that is not a skill.
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][string]$RelativePath, [AllowEmptyString()][string]$Text)

    if ($RelativePath -notmatch '^(?:\.(?:github|claude|agents)\\)?skills\\[^\\]+\\SKILL\.md$') { return }
    $lines = $Text.Replace("`r`n", "`n").Split("`n")
    if ([string]::IsNullOrWhiteSpace($lines[0]) -and -not [string]::IsNullOrWhiteSpace($Text)) { return }
    $end = -1
    if ($lines[0].TrimEnd() -ceq '---') {
        for ($index = 1; $index -lt $lines.Count; $index++) {
            if ($lines[$index].TrimEnd() -ceq '---') { $end = $index; break }
        }
    }
    if ($end -lt 0) { return 'frontmatter-missing' }

    $fields = [System.Collections.Generic.Dictionary[string, hashtable]]::new([System.StringComparer]::Ordinal)
    $current = $null
    for ($index = 1; $index -lt $end; $index++) {
        $line = $lines[$index]
        if ([string]::IsNullOrWhiteSpace($line) -or $line[0] -eq '#') { continue }
        if ($line[0] -in ' ', "`t", '-') {
            # A list, a nested field, or text that continues on the next line.
            if ($null -eq $current) { return }
            $current.State = 'unknown'
            continue
        }
        if ($line -cnotmatch '^([A-Za-z0-9_-]+)[ \t]*:(?:[ \t](.*))?$') { return }
        $name = $Matches[1]
        $current = Get-SkillContractValue -Raw "$($Matches[2])"
        if ($current.State -ceq 'invalid') { return 'frontmatter-yaml' }
        if (-not $fields.TryAdd($name, $current)) { return }
    }
    if ($fields.ContainsKey('description') -and $fields['description'].State -ceq 'text' -and
        $fields['description'].Text.Length -gt 1024) { return 'description-long' }
}

function Get-SkillContractMessage {
    # One fixed sentence per issue, without text from the file.
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][string]$Issue)

    $reasons = @{
        'frontmatter-missing' = 'it must start with a YAML frontmatter block between two --- lines'
        'frontmatter-yaml' = 'a frontmatter value contains a colon followed by a space or line end, so it needs quotes'
        'description-long' = 'the description may have at most 1024 characters'
    }
    return "ai.skill-contract: Copilot will not load this skill: $($reasons[$Issue])."
}
