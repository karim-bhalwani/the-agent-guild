#Requires -Version 7.4
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SourceRoot,
    [Parameter(Mandatory)][string]$ProfileRoot
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true

$maximumPathDepth = 64
$maximumTreeEntries = 1000
$maximumTreeBytes = 67108864
$maximumRelativePathLength = 256
$maximumDetailPaths = 8
$maximumOutputCharacters = 65536

function Add-UniqueValue {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.Generic.List[string]]$List,
        [Parameter(Mandatory)][string]$Value
    )

    if (-not $List.Contains($Value)) { $List.Add($Value) }
}

function Get-RootAssessment {
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Name
    )

    if (-not [System.IO.Path]::IsPathFullyQualified($Path)) {
        return @{ Status = 'OUT_OF_SCOPE'; Path = $null; Issue = "${Name}_ROOT_NOT_ABSOLUTE" }
    }
    try {
        $fullPath = [System.IO.Path]::GetFullPath($Path)
    }
    catch [System.ArgumentException], [System.NotSupportedException], [System.IO.PathTooLongException] {
        return @{ Status = 'OUT_OF_SCOPE'; Path = $null; Issue = "${Name}_ROOT_INVALID" }
    }

    $volumeRoot = [System.IO.Path]::GetPathRoot($fullPath)
    if ($volumeRoot.Length -ne 3 -or $volumeRoot[1] -ne ':' -or
        [System.IO.DriveInfo]::new($volumeRoot).DriveType -ne [System.IO.DriveType]::Fixed) {
        return @{ Status = 'OUT_OF_SCOPE'; Path = $null; Issue = "${Name}_ROOT_NOT_LOCAL" }
    }
    $segments = @($fullPath.Substring($volumeRoot.Length).Split(
        [char[]]@('\'), [System.StringSplitOptions]::RemoveEmptyEntries
    ))
    if ($segments.Count -eq 0 -or $segments.Count -gt $maximumPathDepth) {
        return @{ Status = 'OUT_OF_SCOPE'; Path = $null; Issue = "${Name}_ROOT_DEPTH_UNSUPPORTED" }
    }

    $cursor = $volumeRoot
    for ($index = 0; $index -lt $segments.Count; $index++) {
        $cursor = [System.IO.Path]::Combine($cursor, $segments[$index])
        try {
            $entry = Get-Item -LiteralPath $cursor -Force -ErrorAction Stop
        }
        catch [System.Management.Automation.ItemNotFoundException] {
            return @{ Status = 'MISSING'; Path = $fullPath; Issue = $null }
        }
        catch [System.Management.Automation.DriveNotFoundException],
            [System.UnauthorizedAccessException], [System.IO.IOException],
            [System.ArgumentException], [System.NotSupportedException],
            [System.Security.SecurityException] {
            return @{ Status = 'INCONCLUSIVE'; Path = $null; Issue = "${Name}_ROOT_UNREADABLE" }
        }

        if (($entry.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            return @{ Status = 'OUT_OF_SCOPE'; Path = $null; Issue = "${Name}_ROOT_REPARSE_POINT" }
        }
        if ($index -lt $segments.Count - 1 -and -not $entry.PSIsContainer) {
            return @{ Status = 'OUT_OF_SCOPE'; Path = $null; Issue = "${Name}_ROOT_COMPONENT_INVALID" }
        }
        if ($index -eq $segments.Count - 1 -and -not $entry.PSIsContainer) {
            return @{ Status = 'OUT_OF_SCOPE'; Path = $null; Issue = "${Name}_ROOT_NOT_DIRECTORY" }
        }
    }

    return @{ Status = 'VALID'; Path = $fullPath; Issue = $null }
}

function Test-PathOverlap {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)][string]$First,
        [Parameter(Mandatory)][string]$Second
    )

    $firstPath = $First.TrimEnd([char[]]@('\'))
    $secondPath = $Second.TrimEnd([char[]]@('\'))
    $comparison = [System.StringComparison]::OrdinalIgnoreCase
    if ($firstPath.Equals($secondPath, $comparison)) { return $true }
    $firstPrefix = $firstPath + '\'
    $secondPrefix = $secondPath + '\'
    return $firstPath.StartsWith($secondPrefix, $comparison) -or
        $secondPath.StartsWith($firstPrefix, $comparison)
}

function Get-FileDigest {
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][ValidateRange(0, 67108864)][long]$MaximumBytes
    )

    $algorithm = [System.Security.Cryptography.IncrementalHash]::CreateHash(
        [System.Security.Cryptography.HashAlgorithmName]::SHA256
    )
    $stream = $null
    try {
        $stream = [System.IO.File]::Open(
            $Path,
            [System.IO.FileMode]::Open,
            [System.IO.FileAccess]::Read,
            [System.IO.FileShare]::Read
        )
        $buffer = [byte[]]::new(65536)
        $length = [long]0
        while ($true) {
            $remaining = $MaximumBytes - $length
            $readLimit = [int][Math]::Min($buffer.Length, $remaining + 1)
            $read = $stream.Read($buffer, 0, $readLimit)
            if ($read -eq 0) { break }
            if ($length + $read -gt $MaximumBytes) {
                throw [System.IO.InvalidDataException]::new()
            }
            $algorithm.AppendData($buffer, 0, $read)
            $length += $read
        }
        return @{
            Hash = [Convert]::ToHexString($algorithm.GetHashAndReset()).ToLowerInvariant()
            Length = $length
        }
    }
    finally {
        if ($null -ne $stream) { $stream.Dispose() }
        $algorithm.Dispose()
    }
}

function Get-TreeInventory {
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)][string]$HooksRoot,
        [Parameter(Mandatory)][bool]$RootExists
    )

    $files = [System.Collections.Generic.Dictionary[string, string]]::new(
        [System.StringComparer]::Ordinal
    )
    $problem = $null
    if (-not $RootExists) {
        return @{ Status = 'MISSING'; Files = $files; Problem = $problem }
    }

    try {
        $hooksEntry = Get-Item -LiteralPath $HooksRoot -Force -ErrorAction Stop
    }
    catch [System.Management.Automation.ItemNotFoundException] {
        return @{ Status = 'MISSING'; Files = $files; Problem = $problem }
    }
    catch [System.Management.Automation.DriveNotFoundException],
        [System.UnauthorizedAccessException], [System.IO.IOException],
        [System.Security.SecurityException], [System.ArgumentException],
        [System.NotSupportedException] {
        return @{ Status = 'INCONCLUSIVE'; Files = $files; Problem = 'HOOKS_ROOT_UNREADABLE' }
    }
    if (-not $hooksEntry.PSIsContainer) {
        return @{ Status = 'OUT_OF_SCOPE'; Files = $files; Problem = 'HOOKS_ROOT_NOT_DIRECTORY' }
    }
    if (($hooksEntry.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        return @{ Status = 'OUT_OF_SCOPE'; Files = $files; Problem = 'HOOKS_ROOT_REPARSE_POINT' }
    }

    $stack = [System.Collections.Generic.Stack[string]]::new()
    $stack.Push($HooksRoot)
    $entryCount = 0
    $totalBytes = [long]0
    while ($stack.Count -gt 0) {
        $directory = $stack.Pop()
        try {
            foreach ($entryPath in [System.IO.Directory]::EnumerateFileSystemEntries($directory)) {
                $entryCount++
                if ($entryCount -gt $maximumTreeEntries) {
                    return @{ Status = 'OUT_OF_SCOPE'; Files = $files; Problem = 'TREE_ENTRY_LIMIT' }
                }

                $attributes = [System.IO.File]::GetAttributes($entryPath)
                if (($attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
                    return @{ Status = 'OUT_OF_SCOPE'; Files = $files; Problem = 'TREE_REPARSE_POINT' }
                }
                if (($attributes -band [System.IO.FileAttributes]::Directory) -ne 0) {
                    $stack.Push($entryPath)
                    continue
                }

                $relativePath = [System.IO.Path]::GetRelativePath($HooksRoot, $entryPath).Replace('\', '/')
                if ($relativePath.Length -gt $maximumRelativePathLength) {
                    return @{ Status = 'OUT_OF_SCOPE'; Files = $files; Problem = 'RELATIVE_PATH_LIMIT' }
                }
                $digest = Get-FileDigest -Path $entryPath `
                    -MaximumBytes ($maximumTreeBytes - $totalBytes)
                $totalBytes += $digest.Length
                $files.Add($relativePath, $digest.Hash)
            }
        }
        catch [System.IO.InvalidDataException] {
            return @{ Status = 'OUT_OF_SCOPE'; Files = $files; Problem = 'TREE_BYTE_LIMIT' }
        }
        catch [System.UnauthorizedAccessException], [System.IO.IOException],
            [System.Security.SecurityException], [System.ArgumentException],
            [System.NotSupportedException] {
            return @{ Status = 'INCONCLUSIVE'; Files = $files; Problem = 'TREE_UNREADABLE' }
        }
    }

    return @{ Status = 'VALID'; Files = $files; Problem = $problem }
}

function Get-BoundedUtf8Text {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][ValidateRange(1, 65536)][int]$MaximumBytes
    )

    $stream = [System.IO.File]::Open(
        $Path,
        [System.IO.FileMode]::Open,
        [System.IO.FileAccess]::Read,
        [System.IO.FileShare]::Read
    )
    try {
        if ($stream.Length -gt $MaximumBytes) { throw [System.IO.InvalidDataException]::new() }
        $buffer = [byte[]]::new($MaximumBytes + 1)
        $length = 0
        while ($length -lt $buffer.Length) {
            $read = $stream.Read($buffer, $length, $buffer.Length - $length)
            if ($read -eq 0) { break }
            $length += $read
        }
        if ($length -gt $MaximumBytes) { throw [System.IO.InvalidDataException]::new() }
        $offset = if ($length -ge 3 -and $buffer[0] -eq 239 -and
            $buffer[1] -eq 187 -and $buffer[2] -eq 191) { 3 } else { 0 }
        return [System.Text.UTF8Encoding]::new($false, $true).GetString(
            $buffer, $offset, $length - $offset
        )
    }
    finally {
        $stream.Dispose()
    }
}

function Get-JsonPropertyMap {
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([Parameter(Mandatory)][System.Text.Json.JsonElement]$Element)

    if ($Element.ValueKind -ne [System.Text.Json.JsonValueKind]::Object) {
        return @{ Valid = $false; Properties = $null }
    }
    $properties = [System.Collections.Generic.Dictionary[string, System.Text.Json.JsonElement]]::new(
        [System.StringComparer]::Ordinal
    )
    foreach ($property in $Element.EnumerateObject()) {
        if ($properties.ContainsKey($property.Name)) {
            return @{ Valid = $false; Properties = $null }
        }
        $properties.Add($property.Name, $property.Value)
    }
    return @{ Valid = $true; Properties = $properties }
}

function Test-CoreRegistration {
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][ValidateSet('SOURCE', 'PROFILE')][string]$RootKind
    )

    $issuePrefix = if ($RootKind -eq 'SOURCE') { 'SOURCE_' } else { '' }
    try {
        $registrationEntry = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    }
    catch [System.Management.Automation.ItemNotFoundException] {
        return @{ Status = 'INVALID'; Issues = @("${issuePrefix}REGISTRATION_MISSING") }
    }
    catch [System.Management.Automation.DriveNotFoundException],
        [System.UnauthorizedAccessException], [System.IO.IOException],
        [System.Security.SecurityException], [System.ArgumentException],
        [System.NotSupportedException] {
        return @{ Status = 'INCONCLUSIVE'; Issues = @("${issuePrefix}REGISTRATION_UNREADABLE") }
    }
    if (($registrationEntry.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        return @{ Status = 'OUT_OF_SCOPE'; Issues = @('REGISTRATION_REPARSE_POINT') }
    }
    if ($registrationEntry.PSIsContainer) {
        return @{ Status = 'INVALID'; Issues = @("${issuePrefix}REGISTRATION_MALFORMED") }
    }

    $document = $null
    try {
        $json = Get-BoundedUtf8Text -Path $Path -MaximumBytes 65536
        $options = [System.Text.Json.JsonDocumentOptions]::new()
        $options.MaxDepth = 16
        $document = [System.Text.Json.JsonDocument]::Parse($json, $options)
    }
    catch [System.Text.Json.JsonException], [System.Text.DecoderFallbackException],
        [System.IO.InvalidDataException] {
        return @{ Status = 'INVALID'; Issues = @("${issuePrefix}REGISTRATION_MALFORMED") }
    }

    $issues = [System.Collections.Generic.List[string]]::new()
    try {
        $rootMap = Get-JsonPropertyMap -Element $document.RootElement
        if (-not $rootMap.Valid) {
            Add-UniqueValue -List $issues -Value "${issuePrefix}REGISTRATION_STRUCTURE_INVALID"
            return @{ Status = 'INVALID'; Issues = $issues.ToArray() }
        }
        $rootProperties = $rootMap.Properties
        if (-not $rootProperties.ContainsKey('version') -or
            $rootProperties['version'].ValueKind -ne [System.Text.Json.JsonValueKind]::Number -or
            $rootProperties['version'].GetRawText() -cne '1' -or
            -not $rootProperties.ContainsKey('hooks')) {
            Add-UniqueValue -List $issues -Value "${issuePrefix}REGISTRATION_STRUCTURE_INVALID"
            return @{ Status = 'INVALID'; Issues = $issues.ToArray() }
        }

        $eventsMap = Get-JsonPropertyMap -Element $rootProperties['hooks']
        if (-not $eventsMap.Valid) {
            Add-UniqueValue -List $issues -Value "${issuePrefix}REGISTRATION_STRUCTURE_INVALID"
            return @{ Status = 'INVALID'; Issues = $issues.ToArray() }
        }
        $events = $eventsMap.Properties
        $expectedEvents = @('sessionStart', 'postToolUse')
        if ($events.Count -ne $expectedEvents.Count -or
            @($expectedEvents | Where-Object { -not $events.ContainsKey($_) }).Count -gt 0) {
            Add-UniqueValue -List $issues -Value "${issuePrefix}REGISTRATION_EVENT_MISMATCH"
        }

        $specifications = @(
            @{
                Event = 'sessionStart'
                Script = 'session-start.ps1'
                Matcher = $null
                Fields = @('type', 'powershell', 'timeoutSec')
            },
            @{
                Event = 'postToolUse'
                Script = 'file-advisors.ps1'
                Matcher = '^(?:create|edit|apply_patch)$'
                Fields = @('type', 'matcher', 'powershell', 'timeoutSec')
            }
        )
        $seenCommands = [System.Collections.Generic.HashSet[string]]::new(
            [System.StringComparer]::Ordinal
        )
        foreach ($specification in $specifications) {
            if (-not $events.ContainsKey($specification.Event)) { continue }
            $eventElement = $events[$specification.Event]
            if ($eventElement.ValueKind -ne [System.Text.Json.JsonValueKind]::Array) {
                Add-UniqueValue -List $issues -Value "${issuePrefix}REGISTRATION_STRUCTURE_INVALID"
                continue
            }
            if ($eventElement.GetArrayLength() -ne 1) {
                $issue = if ($eventElement.GetArrayLength() -gt 1) {
                    "${issuePrefix}REGISTRATION_DUPLICATE"
                } else {
                    "${issuePrefix}REGISTRATION_ENTRY_MISSING"
                }
                Add-UniqueValue -List $issues -Value $issue
                continue
            }
            $entryMap = Get-JsonPropertyMap -Element $eventElement[0]
            if (-not $entryMap.Valid) {
                Add-UniqueValue -List $issues -Value "${issuePrefix}REGISTRATION_STRUCTURE_INVALID"
                continue
            }
            $entry = $entryMap.Properties
            if ($entry.Count -ne $specification.Fields.Count -or
                @($specification.Fields | Where-Object { -not $entry.ContainsKey($_) }).Count -gt 0) {
                Add-UniqueValue -List $issues -Value "${issuePrefix}REGISTRATION_STRUCTURE_INVALID"
                continue
            }
            if ($entry['type'].ValueKind -ne [System.Text.Json.JsonValueKind]::String -or
                $entry['type'].GetString() -cne 'command' -or
                $entry['powershell'].ValueKind -ne [System.Text.Json.JsonValueKind]::String) {
                Add-UniqueValue -List $issues -Value "${issuePrefix}REGISTRATION_TARGET_MISMATCH"
                continue
            }

            $command = $entry['powershell'].GetString()
            $commandTemplate = @'
& (Join-Path -Path $(if ($env:COPILOT_HOME) { $env:COPILOT_HOME } elseif ($env:USERPROFILE) { Join-Path $env:USERPROFILE '.copilot' } else { Join-Path $HOME '.copilot' }) -ChildPath 'hooks' -AdditionalChildPath 'the-agent-guild-core', '__SCRIPT__')
'@
            $expectedCommand = $commandTemplate.Trim().Replace('__SCRIPT__', $specification.Script)
            if ($command -cne $expectedCommand -or -not $seenCommands.Add($command)) {
                $issue = if ($seenCommands.Contains($command)) {
                    "${issuePrefix}REGISTRATION_DUPLICATE"
                } else {
                    "${issuePrefix}REGISTRATION_TARGET_MISMATCH"
                }
                Add-UniqueValue -List $issues -Value $issue
            }
            if ($entry['timeoutSec'].ValueKind -ne [System.Text.Json.JsonValueKind]::Number -or
                $entry['timeoutSec'].GetRawText() -cne '5') {
                Add-UniqueValue -List $issues -Value "${issuePrefix}REGISTRATION_STRUCTURE_INVALID"
            }
            if ($null -ne $specification.Matcher -and
                ($entry['matcher'].ValueKind -ne [System.Text.Json.JsonValueKind]::String -or
                    $entry['matcher'].GetString() -cne $specification.Matcher)) {
                Add-UniqueValue -List $issues -Value "${issuePrefix}REGISTRATION_MATCHER_INVALID"
            }
        }
    }
    finally {
        $document.Dispose()
    }

    return @{
        Status = if ($issues.Count -eq 0) { 'VALID' } else { 'INVALID' }
        Issues = $issues.ToArray()
    }
}

function Get-VersionMarkerAssessment {
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][ValidateSet('SOURCE', 'PROFILE')][string]$RootKind
    )

    $missingIssue = if ($RootKind -eq 'SOURCE') { 'SOURCE_MARKER_MISSING' } else { 'PROFILE_MARKER_MISSING' }
    $invalidIssue = if ($RootKind -eq 'SOURCE') { 'SOURCE_MARKER_INVALID' } else { 'VERSION_MARKER_INVALID' }
    try {
        $markerEntry = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    }
    catch [System.Management.Automation.ItemNotFoundException] {
        return @{ Status = 'MISSING'; Issue = $missingIssue; Hash = $null }
    }
    catch [System.Management.Automation.DriveNotFoundException],
        [System.UnauthorizedAccessException], [System.IO.IOException],
        [System.Security.SecurityException], [System.ArgumentException],
        [System.NotSupportedException] {
        return @{ Status = 'INCONCLUSIVE'; Issue = 'VERSION_MARKER_UNREADABLE'; Hash = $null }
    }

    try {
        if (($markerEntry.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            return @{ Status = 'OUT_OF_SCOPE'; Issue = 'VERSION_MARKER_REPARSE_POINT'; Hash = $null }
        }
        if ($markerEntry.PSIsContainer) {
            return @{ Status = 'INVALID'; Issue = $invalidIssue; Hash = $null }
        }
        $text = Get-BoundedUtf8Text -Path $Path -MaximumBytes 4096
        $metadata = ConvertFrom-StringData -StringData $text -ErrorAction Stop
        if ($metadata['version'] -notmatch '^\d+(?:\.\d+)*$' -or
            [string]::IsNullOrWhiteSpace($metadata['updated'])) {
            return @{ Status = 'INVALID'; Issue = $invalidIssue; Hash = $null }
        }
        $digest = Get-FileDigest -Path $Path -MaximumBytes 4096
        return @{ Status = 'VALID'; Issue = $null; Hash = $digest.Hash }
    }
    catch [System.IO.InvalidDataException], [System.Text.DecoderFallbackException],
        [System.ArgumentException], [System.Management.Automation.RuntimeException] {
        return @{ Status = 'INVALID'; Issue = $invalidIssue; Hash = $null }
    }
}

function Get-VerificationOutput {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$Status,
        [Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.Generic.List[string]]$Missing,
        [Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.Generic.List[string]]$Changed,
        [Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.Generic.List[string]]$Unexpected,
        [Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.Generic.List[string]]$Extra,
        [Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.Generic.List[string]]$Issues
    )

    $summary = switch ($Status) {
        'MATCH' { 'Installed Core hooks match the selected source.' }
        'DRIFT' { 'Installed Core hooks differ from the selected source.' }
        'INCONCLUSIVE' { 'Installed Core hooks could not be verified.' }
        'OUT_OF_SCOPE' { 'Selected roots are outside the supported local filesystem scope.' }
    }
    $sortedMissing = $Missing.ToArray()
    $sortedChanged = $Changed.ToArray()
    $sortedUnexpected = $Unexpected.ToArray()
    $sortedExtra = $Extra.ToArray()
    $sortedIssues = $Issues.ToArray()
    [System.Array]::Sort($sortedMissing, [System.StringComparer]::Ordinal)
    [System.Array]::Sort($sortedChanged, [System.StringComparer]::Ordinal)
    [System.Array]::Sort($sortedUnexpected, [System.StringComparer]::Ordinal)
    [System.Array]::Sort($sortedExtra, [System.StringComparer]::Ordinal)
    [System.Array]::Sort($sortedIssues, [System.StringComparer]::Ordinal)
    $result = [ordered]@{
        status = $Status
        summary = $summary
        missing = [ordered]@{ count = $Missing.Count; paths = @($sortedMissing | Select-Object -First $maximumDetailPaths); truncated = $Missing.Count -gt $maximumDetailPaths }
        changed = [ordered]@{ count = $Changed.Count; paths = @($sortedChanged | Select-Object -First $maximumDetailPaths); truncated = $Changed.Count -gt $maximumDetailPaths }
        unexpected = [ordered]@{ count = $Unexpected.Count; paths = @($sortedUnexpected | Select-Object -First $maximumDetailPaths); truncated = $Unexpected.Count -gt $maximumDetailPaths }
        extra = [ordered]@{ count = $Extra.Count; paths = @($sortedExtra | Select-Object -First $maximumDetailPaths); truncated = $Extra.Count -gt $maximumDetailPaths }
        issues = @($sortedIssues)
    }
    $serialized = ConvertTo-Json -InputObject $result -Depth 5 -Compress
    if ($serialized.Length -le $maximumOutputCharacters) { return $serialized }

    foreach ($detail in @($result.missing, $result.changed, $result.unexpected, $result.extra)) {
        $detail.paths = @()
        $detail.truncated = $true
    }
    Add-UniqueValue -List $Issues -Value 'OUTPUT_DETAIL_LIMIT'
    $sortedIssues = $Issues.ToArray()
    [System.Array]::Sort($sortedIssues, [System.StringComparer]::Ordinal)
    $result.issues = @($sortedIssues)
    return ConvertTo-Json -InputObject $result -Depth 5 -Compress
}

$missingPaths = [System.Collections.Generic.List[string]]::new()
$changedPaths = [System.Collections.Generic.List[string]]::new()
$extraPaths = [System.Collections.Generic.List[string]]::new()
$unexpectedPaths = [System.Collections.Generic.List[string]]::new()
$issues = [System.Collections.Generic.List[string]]::new()
$status = 'MATCH'

try {
    $sourceAssessment = Get-RootAssessment -Path $SourceRoot -Name 'SOURCE'
    $profileAssessment = Get-RootAssessment -Path $ProfileRoot -Name 'PROFILE'
    foreach ($assessment in @($sourceAssessment, $profileAssessment)) {
        if ($assessment.Issue) { Add-UniqueValue -List $issues -Value $assessment.Issue }
    }

    if ($sourceAssessment.Status -eq 'OUT_OF_SCOPE' -or
        $profileAssessment.Status -eq 'OUT_OF_SCOPE') {
        $status = 'OUT_OF_SCOPE'
    }
    elseif ($sourceAssessment.Status -eq 'INCONCLUSIVE' -or
        $profileAssessment.Status -eq 'INCONCLUSIVE') {
        $status = 'INCONCLUSIVE'
    }
    elseif ($sourceAssessment.Status -ne 'VALID') {
        Add-UniqueValue -List $issues -Value 'SOURCE_ROOT_MISSING'
        $status = 'INCONCLUSIVE'
    }
    elseif (Test-PathOverlap -First $sourceAssessment.Path -Second $profileAssessment.Path) {
        Add-UniqueValue -List $issues -Value 'ROOTS_OVERLAP'
        $status = 'OUT_OF_SCOPE'
    }
    elseif ($profileAssessment.Status -eq 'MISSING') {
        Add-UniqueValue -List $issues -Value 'PROFILE_ROOT_MISSING'
    }

    if ($status -eq 'MATCH') {
        $sourceHooks = Join-Path $sourceAssessment.Path 'hooks'
        $profileHooks = Join-Path $profileAssessment.Path 'hooks'
        $sourceInventory = Get-TreeInventory -HooksRoot $sourceHooks -RootExists $true
        $profileInventory = Get-TreeInventory -HooksRoot $profileHooks `
            -RootExists ($profileAssessment.Status -eq 'VALID')
        foreach ($inventory in @($sourceInventory, $profileInventory)) {
            if ($inventory.Problem) { Add-UniqueValue -List $issues -Value $inventory.Problem }
        }
        if ($sourceInventory.Status -eq 'OUT_OF_SCOPE' -or
            $profileInventory.Status -eq 'OUT_OF_SCOPE') {
            $status = 'OUT_OF_SCOPE'
        }
        elseif ($sourceInventory.Status -eq 'INCONCLUSIVE' -or
            $profileInventory.Status -eq 'INCONCLUSIVE') {
            $status = 'INCONCLUSIVE'
        }
        elseif ($sourceInventory.Status -ne 'VALID') {
            Add-UniqueValue -List $issues -Value 'SOURCE_HOOKS_MISSING'
            $status = 'INCONCLUSIVE'
        }
        else {
            foreach ($path in $sourceInventory.Files.Keys) {
                if (-not $profileInventory.Files.ContainsKey($path)) {
                    Add-UniqueValue -List $missingPaths -Value $path
                }
                elseif ($profileInventory.Files[$path] -cne $sourceInventory.Files[$path]) {
                    Add-UniqueValue -List $changedPaths -Value $path
                }
            }
            foreach ($path in $profileInventory.Files.Keys) {
                # 'tag-observe enable-usage' and 'tag-evolve enable' copy these registrations from the shipped templates.
                $template = switch -CaseSensitive ($path) {
                    'the-agent-guild-usage.json' { 'the-agent-guild-observe/usage-registration.json.template' }
                    'the-agent-guild-evolve.json' { 'the-agent-guild-evolve/evolve-registration.json.template' }
                    default { '' }
                }
                if ($template -and $sourceInventory.Files[$template] -ceq $profileInventory.Files[$path]) { continue }
                if (-not $sourceInventory.Files.ContainsKey($path)) {
                    # The installer keeps your own hooks. Only a file under one of TAG's names is a fault.
                    if ($path.StartsWith('the-agent-guild-', [System.StringComparison]::OrdinalIgnoreCase)) {
                        Add-UniqueValue -List $unexpectedPaths -Value $path
                    }
                    else { Add-UniqueValue -List $extraPaths -Value $path }
                }
            }
            if ($missingPaths.Count -gt 0 -or $changedPaths.Count -gt 0 -or
                $unexpectedPaths.Count -gt 0) {
                Add-UniqueValue -List $issues -Value 'HOOK_FILE_DRIFT'
                $status = 'DRIFT'
            }
        }

        if ($sourceInventory.Status -eq 'VALID') {
            $sourceRegistration = Test-CoreRegistration -Path (
                Join-Path $sourceHooks 'the-agent-guild-core.json'
            ) -RootKind SOURCE
            foreach ($issue in $sourceRegistration.Issues) {
                Add-UniqueValue -List $issues -Value $issue
            }
            foreach ($path in @(
                'the-agent-guild-core/session-start.ps1',
                'the-agent-guild-core/file-advisors.ps1'
            )) {
                if (-not $sourceInventory.Files.ContainsKey($path)) {
                    Add-UniqueValue -List $issues -Value 'SOURCE_SCRIPT_TARGET_MISSING'
                    $sourceRegistration.Status = 'INVALID'
                }
            }
            if ($sourceRegistration.Status -eq 'OUT_OF_SCOPE') {
                $status = 'OUT_OF_SCOPE'
            }
            elseif ($sourceRegistration.Status -ne 'VALID' -and $status -ne 'OUT_OF_SCOPE') {
                $status = 'INCONCLUSIVE'
            }
        }
        if ($profileInventory.Status -in @('VALID', 'MISSING')) {
            $profileRegistration = Test-CoreRegistration -Path (
                Join-Path $profileHooks 'the-agent-guild-core.json'
            ) -RootKind PROFILE
            foreach ($issue in $profileRegistration.Issues) {
                Add-UniqueValue -List $issues -Value $issue
            }
            foreach ($path in @(
                'the-agent-guild-core/session-start.ps1',
                'the-agent-guild-core/file-advisors.ps1'
            )) {
                if (-not $profileInventory.Files.ContainsKey($path)) {
                    Add-UniqueValue -List $issues -Value 'SCRIPT_TARGET_MISSING'
                }
            }
            if ($profileRegistration.Status -eq 'OUT_OF_SCOPE') {
                $status = 'OUT_OF_SCOPE'
            }
            elseif ($profileRegistration.Status -eq 'INCONCLUSIVE') {
                if ($status -ne 'OUT_OF_SCOPE') { $status = 'INCONCLUSIVE' }
            }
            elseif ($profileRegistration.Status -ne 'VALID' -or
                $issues.Contains('SCRIPT_TARGET_MISSING')) {
                if ($status -notin @('OUT_OF_SCOPE', 'INCONCLUSIVE')) { $status = 'DRIFT' }
            }
        }

        $sourceMarker = Get-VersionMarkerAssessment -Path (
            Join-Path $sourceAssessment.Path '.the-agent-guild-version'
        ) -RootKind SOURCE
        $profileMarker = Get-VersionMarkerAssessment -Path (
            Join-Path $profileAssessment.Path '.the-agent-guild-version'
        ) -RootKind PROFILE
        foreach ($marker in @($sourceMarker, $profileMarker)) {
            if ($marker.Issue) { Add-UniqueValue -List $issues -Value $marker.Issue }
        }
        if ($sourceMarker.Status -eq 'OUT_OF_SCOPE' -or
            $profileMarker.Status -eq 'OUT_OF_SCOPE') {
            $status = 'OUT_OF_SCOPE'
        }
        elseif ($sourceMarker.Status -eq 'INCONCLUSIVE' -or
            $profileMarker.Status -eq 'INCONCLUSIVE') {
            if ($status -ne 'OUT_OF_SCOPE') { $status = 'INCONCLUSIVE' }
        }
        elseif ($sourceMarker.Status -ne 'VALID') {
            if ($status -ne 'OUT_OF_SCOPE') { $status = 'INCONCLUSIVE' }
        }
        elseif ($profileMarker.Status -ne 'VALID') {
            if ($status -notin @('INCONCLUSIVE', 'OUT_OF_SCOPE')) { $status = 'DRIFT' }
        }
        elseif ($sourceMarker.Hash -cne $profileMarker.Hash) {
            Add-UniqueValue -List $issues -Value 'VERSION_MARKER_MISMATCH'
            if ($status -notin @('INCONCLUSIVE', 'OUT_OF_SCOPE')) { $status = 'DRIFT' }
        }
    }
}
catch [System.UnauthorizedAccessException], [System.IO.IOException],
    [System.Security.SecurityException], [System.ArgumentException],
    [System.NotSupportedException], [System.Management.Automation.DriveNotFoundException] {
    Add-UniqueValue -List $issues -Value 'FILESYSTEM_UNREADABLE'
    $status = 'INCONCLUSIVE'
}

$exitCode = switch ($status) {
    'MATCH' { 0 }
    'DRIFT' { 1 }
    'INCONCLUSIVE' { 2 }
    'OUT_OF_SCOPE' { 3 }
}
[Console]::Out.WriteLine((Get-VerificationOutput -Status $status -Missing $missingPaths `
    -Changed $changedPaths -Unexpected $unexpectedPaths -Extra $extraPaths -Issues $issues))
exit $exitCode
