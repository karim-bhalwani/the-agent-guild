#Requires -Version 7.4
# Library for TAG Evolve: the switch, the project names, and the records. It needs observe.ps1 to be loaded first.
# New code here uses no regular expressions.

function Get-TagEvolveRoot {
    [CmdletBinding()]
    [OutputType([string])]
    param()
    return [System.IO.Path]::Combine([System.IO.Path]::GetDirectoryName((Get-TagObserveRoot)), 'evolve')
}

function Test-TagEvolveEnabled {
    # Turning Observe off pauses Evolve too.
    [CmdletBinding()]
    [OutputType([bool])]
    param()
    return ([System.IO.File]::Exists([System.IO.Path]::Combine((Get-TagEvolveRoot), 'enabled')) -and (Test-TagObserveEnabled))
}

function Test-TagEvolveName {
    # 1 to 32 lower-case ASCII letters, digits, or hyphens.
    [CmdletBinding()]
    [OutputType([bool])]
    param([AllowNull()][AllowEmptyString()][string]$Name)
    if ([string]::IsNullOrEmpty($Name) -or $Name.Length -gt 32) { return $false }
    foreach ($character in $Name.ToCharArray()) {
        if (-not ([char]::IsAsciiLetterLower($character) -or [char]::IsAsciiDigit($character) -or $character -eq '-')) { return $false }
    }
    return $true
}

function Read-TagEvolveProject {
    # The named folders. Throws when the file is there but not valid, so that nobody overwrites it.
    [CmdletBinding()]
    param()
    $path = [System.IO.Path]::Combine((Get-TagEvolveRoot), 'projects.json')
    if (-not [System.IO.File]::Exists($path)) { return }
    $data = ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText($path)) -AsHashtable -ErrorAction Stop
    if ($data -isnot [System.Collections.IDictionary] -or $data['version'] -ne 1 -or $data['projects'] -isnot [array]) {
        throw [System.FormatException]::new('projects.json is not valid.')
    }
    foreach ($project in $data['projects']) {
        if ($project -isnot [System.Collections.IDictionary] -or $project['root'] -isnot [string] -or
            -not [System.IO.Path]::IsPathFullyQualified($project['root']) -or -not (Test-TagEvolveName -Name $project['name'])) {
            throw [System.FormatException]::new('projects.json is not valid.')
        }
        [pscustomobject]@{ Root = $project['root']; Name = $project['name'] }
    }
}

function Get-TagEvolveProjectName {
    # The name of the deepest named folder that holds $Directory, or 'unnamed'.
    # Never makes a name from the folder, because a folder name can identify a customer.
    [CmdletBinding()]
    [OutputType([string])]
    param([AllowNull()][AllowEmptyString()][string]$Directory)
    $best = 'unnamed'
    try {
        if (-not $Directory -or -not [System.IO.Path]::IsPathFullyQualified($Directory)) { return $best }
        $separator = [System.IO.Path]::DirectorySeparatorChar
        $current = [System.IO.Path]::GetFullPath($Directory).TrimEnd($separator) + $separator
        $length = 0
        foreach ($project in @(Read-TagEvolveProject)) {
            $root = [System.IO.Path]::GetFullPath($project.Root).TrimEnd($separator) + $separator
            if ($root.Length -gt $length -and $current.StartsWith($root, [System.StringComparison]::OrdinalIgnoreCase)) {
                $best = $project.Name
                $length = $root.Length
            }
        }
    }
    catch { return 'unnamed' }
    return $best
}

function Test-TagEvolveCode {
    # The writer accepts only these codes, so no other text can reach a record.
    [CmdletBinding()]
    [OutputType([bool])]
    param([string]$Source, [AllowNull()][AllowEmptyString()][string]$Code)
    switch -CaseSensitive ($Source) {
        'tool' {
            return $Code -cin @(
                'view/parent-missing', 'view/file-missing', 'view/range-on-existing-file', 'view/file-present', 'view/other'
                'edit/parent-missing', 'edit/file-missing', 'edit/file-present', 'edit/other'
                'create/parent-missing', 'create/file-present', 'create/other'
                'apply_patch/failed', 'powershell/failed', 'skill/failed', 'mcp/failed', 'other/failed')
        }
        'check' {
            if ($Code -cin @('check/syntax', 'check/secret', 'check/local-links', 'check/skill-contract', 'ruff/invalid-syntax')) { return $true }
            if (-not $Code -or -not $Code.StartsWith('ruff/', [System.StringComparison]::Ordinal)) { return $false }
            # A Ruff rule: upper-case letters followed by digits, such as F401.
            $rule = $Code.Substring(5)
            $letters = 0
            while ($letters -lt $rule.Length -and [char]::IsAsciiLetterUpper($rule[$letters])) { $letters++ }
            if ($letters -eq 0 -or $letters -eq $rule.Length -or $rule.Length -gt 10) { return $false }
            for ($i = $letters; $i -lt $rule.Length; $i++) { if (-not [char]::IsAsciiDigit($rule[$i])) { return $false } }
            return $true
        }
        'gate' { return $Code -ceq 'gate/check-failed' }
        'session' { return $Code -ceq 'session/start' }
    }
    return $false
}

function Add-TagEvolveRecord {
    # Writes one line per different code. Can throw; callers must catch.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Source,
        [Parameter(Mandatory)][AllowEmptyCollection()][string[]]$Code,
        [AllowNull()][AllowEmptyString()][string]$Directory
    )
    if (-not (Test-TagEvolveEnabled)) { return }
    # No pipelines: the first use of a cmdlet is slow, and every hook call with a finding pays for it.
    $codes = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($item in $Code) { if (Test-TagEvolveCode -Source $Source -Code $item) { $null = $codes.Add($item) } }
    if (-not $codes.Count) { return }
    $project = Get-TagEvolveProjectName -Directory $Directory
    $fields = @(foreach ($item in $codes) { [ordered]@{ source = $Source; code = $item; project = $project } })
    Add-TagObserveRecord -FilePrefix 'evolve' -Root (Get-TagEvolveRoot) -Field $fields
}

function Get-TagEvolveRuffCode {
    # The rules in the output of 'ruff check --statistics --output-format json', at most 20.
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][string]$Statistics)
    $document = [System.Text.Json.JsonDocument]::Parse($Statistics)
    try {
        $rules = foreach ($entry in $document.RootElement.EnumerateArray()) { $entry.GetProperty('code').GetString() ?? 'invalid-syntax' }
        $rules | Select-Object -First 20 | ForEach-Object { "ruff/$_" }
    }
    finally { $document.Dispose() }
}

function Get-TagEvolveToolCode {
    # A code for a failed tool call, from the tool name and from what is on disk. Never from the error text.
    [CmdletBinding()]
    [OutputType([string])]
    param([AllowNull()][AllowEmptyString()][string]$Tool, [AllowNull()][object]$Arguments)
    if ($Tool -cin @('apply_patch', 'powershell', 'skill')) { return "$Tool/failed" }
    if ($Tool.StartsWith('tag-data-privacy-', [System.StringComparison]::Ordinal)) { return 'mcp/failed' }
    if ($Tool -cnotin @('view', 'edit', 'create')) { return 'other/failed' }
    $other = "$Tool/other"
    try {
        if ($Arguments -is [string]) { $Arguments = ConvertFrom-Json -InputObject $Arguments -AsHashtable -ErrorAction Stop }
        if ($Arguments -isnot [System.Collections.IDictionary]) { return $other }
        $path = $Arguments['path']
        if ($path -isnot [string] -or $path.Length -gt 1024 -or -not [System.IO.Path]::IsPathFullyQualified($path)) { return $other }
        $path = [System.IO.Path]::GetFullPath($path)
        # Only drives of this computer: asking for a network path can take long and can send credentials.
        $drive = [System.IO.Path]::GetPathRoot($path)
        if ($drive.Length -ne 3 -or $path.LastIndexOf(':') -ne 1 -or
            [System.IO.DriveInfo]::new($drive).DriveType -ne [System.IO.DriveType]::Fixed) { return $other }
        if ([System.IO.File]::Exists($path) -or [System.IO.Directory]::Exists($path)) {
            if ($Tool -ceq 'view' -and $null -ne $Arguments['view_range']) { return 'view/range-on-existing-file' }
            return "$Tool/file-present"
        }
        if (-not [System.IO.Directory]::Exists([System.IO.Path]::GetDirectoryName($path))) { return "$Tool/parent-missing" }
        if ($Tool -ceq 'create') { return $other }
        return "$Tool/file-missing"
    }
    catch { return $other }
}

function Add-TagEvolveFailure {
    # Records one failed tool call from the text of a postToolUseFailure event. Can throw; callers must catch.
    [CmdletBinding()]
    param([Parameter(Mandatory)][AllowEmptyString()][string]$EventText)
    if ($EventText.Length -gt 1048576 -or -not (Test-TagEvolveEnabled)) { return }
    $payload = ConvertFrom-Json -InputObject $EventText -AsHashtable -ErrorAction Stop
    if ($payload -isnot [System.Collections.IDictionary] -or $payload['toolName'] -isnot [string]) { return }
    $directory = if ($payload['cwd'] -is [string]) { $payload['cwd'] } else { '' }
    Add-TagEvolveRecord -Source 'tool' -Code (Get-TagEvolveToolCode -Tool $payload['toolName'] -Arguments $payload['toolArgs']) -Directory $directory
}
