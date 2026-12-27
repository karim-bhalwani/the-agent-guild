#Requires -Version 7.4
<#
.SYNOPSIS
    Install or refresh The Agent Guild core customizations.
.DESCRIPTION
    Brings TAG's files in the agents, hooks, instructions, skills, and mcp
    directories of the Copilot profile in line with this pack: adds new files,
    updates changed ones, and removes files that an earlier TAG version installed
    and this one no longer has. Files and links in those directories that did not
    come from TAG stay where they are. Other profile directories are not modified,
    except for the installer's own files under the profile's tag directory.

    tag\install-manifest.json records which files TAG installed. Before anything
    changes, the installer copies TAG files that you edited, and your files that
    have the same name as a TAG file, to tag\backups\<timestamp>-<id> in the
    profile and warns about them. If a copy fails, nothing is changed. The
    installer never deletes these backups. -WhatIf lists the files that would be
    copied.

    A profile with TAG but without a valid manifest is replaced as a whole once,
    because the installer cannot tell which files are yours. Every file that is not
    identical in this release is copied to the backup first.

    A packaged release contains release-files.sha256. If it is there, every file is
    checked against it before anything changes.

    -Uninstall removes TAG again. It moves the files that tag\install-manifest.json
    lists, and that you did not change, to tag\backups. It also removes the MCP
    registration and turns privacy mode off. Changed files, your own files, TAG's
    records, and the tag-data-privacy folder stay.

    The profile defaults to ~/.copilot and can be overridden with COPILOT_HOME
    or INSTALL_TARGET_ROOT. INSTALL_TARGET_ROOT takes precedence.
.EXAMPLE
    pwsh -NoProfile -File install.ps1 -WhatIf
.EXAMPLE
    pwsh -NoProfile -File install.ps1
.EXAMPLE
    pwsh -NoProfile -File install.ps1 -Uninstall -WhatIf
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [switch]$RegisterMcp,
    [switch]$UnregisterMcp,
    [switch]$BlockMssqlTool,
    [switch]$Uninstall
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($RegisterMcp -and $UnregisterMcp) {
    throw 'RegisterMcp and UnregisterMcp cannot be used together.'
}
if ($PSBoundParameters.ContainsKey('BlockMssqlTool') -and -not $RegisterMcp) {
    throw 'BlockMssqlTool requires RegisterMcp.'
}
if ($Uninstall -and ($RegisterMcp -or $UnregisterMcp)) {
    throw 'Uninstall cannot be used with RegisterMcp or UnregisterMcp. It removes the MCP registration too.'
}

$RepoRoot = (Resolve-Path -LiteralPath $PSScriptRoot).Path
$VersionMetadataPath = Join-Path $RepoRoot '.the-agent-guild-version'
$Components = @('agents', 'hooks', 'instructions', 'skills', 'mcp')

function Copy-TagMcpTree {
    [CmdletBinding()]
    param([string]$Source, [string]$Destination)

    foreach ($item in Get-ChildItem -LiteralPath $Source -Force) {
        if ($item.PSIsContainer) {
            if ($item.Name -in @('.venv', '__pycache__', '.pytest_cache', '.ruff_cache')) { continue }
            $child = Join-Path $Destination $item.Name
            New-Item -ItemType Directory -Path $child -Force | Out-Null
            Copy-TagMcpTree -Source $item.FullName -Destination $child
        }
        else {
            Copy-Item -LiteralPath $item.FullName -Destination $Destination -Force
        }
    }
}

function Assert-TagUnlinkedPath {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)

    $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if ($null -ne $item -and ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) {
        throw "Unsafe destination: symlink or junction detected at '$Path'."
    }
}

function Get-TagFileMap {
    # Relative path ('agents/x.agent.md') to SHA-256 for the files in the managed directories.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Root,
        [System.Collections.Generic.List[string]]$Linked
    )

    $comparer = if ($IsWindows) { [System.StringComparer]::OrdinalIgnoreCase } else { [System.StringComparer]::Ordinal }
    $map = [System.Collections.Generic.Dictionary[string, string]]::new($comparer)
    $pending = [System.Collections.Generic.Stack[string]]::new()
    foreach ($component in $Components) {
        if (Test-Path -LiteralPath (Join-Path $Root $component) -PathType Container) { $pending.Push($component) }
    }
    while ($pending.Count -gt 0) {
        $directory = $pending.Pop()
        foreach ($item in Get-ChildItem -LiteralPath (Join-Path $Root $directory) -Force) {
            $relative = "$directory/$($item.Name)"
            # A file can be a reparse point without being a link (cloud placeholders); those are still read.
            if (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -and
                ($item.PSIsContainer -or $item.LinkTarget)) {
                if ($null -ne $Linked) { $Linked.Add($relative) }
            }
            elseif ($item.PSIsContainer) {
                if ($item.Name -in @('__pycache__', '.pytest_cache', '.ruff_cache')) { continue }
                # TAG's own environments only; a personal MCP server keeps its environment.
                if ($relative -in @('mcp/.venv', 'mcp/tag-data-privacy/.venv')) { continue }
                $pending.Push($relative)
            }
            else {
                $stream = [System.IO.File]::OpenRead($item.FullName)
                try {
                    $map[$relative] = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($stream)).ToLowerInvariant()
                }
                finally { $stream.Dispose() }
            }
        }
    }
    return ,$map
}

function Read-TagInstallManifest {
    # Returns $null when the manifest is missing or invalid.
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    try {
        $manifest = [System.IO.File]::ReadAllText($Path) | ConvertFrom-Json -AsHashtable
        if ($manifest['version'] -ne 1 -or $manifest['files'] -isnot [System.Collections.IDictionary]) { return $null }
        $comparer = if ($IsWindows) { [System.StringComparer]::OrdinalIgnoreCase } else { [System.StringComparer]::Ordinal }
        $files = [System.Collections.Generic.Dictionary[string, string]]::new($comparer)
        foreach ($entry in $manifest['files'].GetEnumerator()) {
            if ($entry.Value -isnot [string] -or $entry.Value -notmatch '^[0-9a-f]{64}$') { return $null }
            $files[$entry.Key] = $entry.Value
        }
        return ,$files
    }
    catch {
        Write-Verbose "Ignoring the unreadable install record: $($_.Exception.Message)"
        return $null
    }
}

function Get-TagPersonalFile {
    # Installed files the new release would not reproduce and the previous install did not put there.
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][System.Collections.Generic.Dictionary[string, string]]$Current,
        [Parameter(Mandatory)][System.Collections.Generic.Dictionary[string, string]]$Release,
        [AllowNull()][System.Collections.Generic.Dictionary[string, string]]$Manifest
    )

    $personal = foreach ($entry in $Current.GetEnumerator()) {
        if ($Release.ContainsKey($entry.Key) -and $Release[$entry.Key] -eq $entry.Value) { continue }
        if ($null -ne $Manifest -and $Manifest.ContainsKey($entry.Key) -and $Manifest[$entry.Key] -eq $entry.Value) { continue }
        $entry.Key
    }
    return $personal | Sort-Object
}

function Test-TagProfileInstalled {
    # True when an earlier TAG version is in the profile, with or without an install record.
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory)][string]$Root)

    foreach ($name in @('.the-agent-guild-version', '.mega-minions-version', 'hooks/the-agent-guild-core', 'hooks/the-agent-guild-core.json', 'hooks/mega-minions-core.json')) {
        if (Test-Path -LiteralPath (Join-Path $Root $name)) { return $true }
    }
    return $false
}

function Get-TagInstallPlan {
    # Sorts the installed files that the release does not reproduce.
    # Keep: not from TAG, stays in place. Save: replaced or removed, so copied to the backup first.
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)][System.Collections.Generic.Dictionary[string, string]]$Current,
        [Parameter(Mandatory)][System.Collections.Generic.Dictionary[string, string]]$Release,
        [AllowNull()][System.Collections.Generic.Dictionary[string, string]]$Manifest,
        [bool]$KeepUnknown
    )

    $releaseFolders = [System.Collections.Generic.HashSet[string]]::new($Release.Comparer)
    foreach ($path in $Release.Keys) {
        for ($at = $path.LastIndexOf('/'); $at -gt 0; $at = $path.LastIndexOf('/', $at - 1)) { $null = $releaseFolders.Add($path.Substring(0, $at)) }
    }
    $keep = [System.Collections.Generic.List[string]]::new()
    $save = [System.Collections.Generic.List[string]]::new()
    foreach ($path in Get-TagPersonalFile -Current $Current -Release $Release -Manifest $Manifest) {
        # 'tag-observe enable-usage' and 'tag-evolve enable' put these there, and they are written again below.
        if ($path -in @('hooks/the-agent-guild-usage.json', 'hooks/the-agent-guild-evolve.json')) { continue }
        # A TAG hook file that the user renamed to turn it off. Installing turns it on again.
        $enabled = if ($path -match '^hooks/[^/]+\.json\.disabled$') { $path.Substring(0, $path.Length - '.disabled'.Length) } else { '' }
        $ownsEnabled = $enabled -and ($Release.ContainsKey($enabled) -or ($null -ne $Manifest -and $Manifest.ContainsKey($enabled)))
        if ($ownsEnabled -and $Current[$path] -in @(
                if ($Release.ContainsKey($enabled)) { $Release[$enabled] }
                if ($null -ne $Manifest -and $Manifest.ContainsKey($enabled)) { $Manifest[$enabled] })) { continue }

        $blocked = $Release.ContainsKey($path) -or $releaseFolders.Contains($path)
        for ($at = $path.LastIndexOf('/'); $at -gt 0 -and -not $blocked; $at = $path.LastIndexOf('/', $at - 1)) {
            $blocked = $Release.ContainsKey($path.Substring(0, $at))
        }
        $fromTag = $ownsEnabled -or ($null -ne $Manifest -and $Manifest.ContainsKey($path))
        if ($KeepUnknown -and -not $blocked -and -not $fromTag) { $keep.Add($path) } else { $save.Add($path) }
    }
    return @{ Keep = $keep.ToArray(); Save = $save.ToArray() }
}

function Assert-TagReleaseFile {
    # Checks the pack against release-files.sha256, which only a packaged release contains.
    # It finds damaged, changed, added, and missing files. It does not prove who made the archive.
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Root)

    $listPath = Join-Path $Root 'release-files.sha256'
    if (-not (Test-Path -LiteralPath $listPath -PathType Leaf)) {
        Write-Output 'This is not a packaged release (no release-files.sha256), so its files were not checked.'
        return
    }
    $comparer = if ($IsWindows) { [System.StringComparer]::OrdinalIgnoreCase } else { [System.StringComparer]::Ordinal }
    $expected = [System.Collections.Generic.Dictionary[string, string]]::new($comparer)
    foreach ($line in [System.IO.File]::ReadAllLines($listPath)) {
        if (-not $line) { continue }
        if ($line -cnotmatch '^([0-9a-f]{64})  ([^\\:]+)$') { throw 'release-files.sha256 is not valid. Download the release again.' }
        $expected[$Matches[2]] = $Matches[1]
    }
    $actual = Get-TagFileMap -Root $Root
    $problems = [System.Collections.Generic.List[string]]::new()
    foreach ($path in $actual.Keys) { if (-not $expected.ContainsKey($path)) { $problems.Add("$path (not in the release)") } }
    foreach ($entry in $expected.GetEnumerator()) {
        $file = Join-Path $Root $entry.Key
        $hash = if ($actual.ContainsKey($entry.Key)) { $actual[$entry.Key] }
        elseif (Test-Path -LiteralPath $file -PathType Leaf) { (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash }
        else { '' }
        if (-not $hash) { $problems.Add("$($entry.Key) (missing)") }
        elseif ($hash -ne $entry.Value) { $problems.Add("$($entry.Key) (changed)") }
    }
    if ($problems.Count -gt 0) {
        $shown = ($problems | Sort-Object | Select-Object -First 5) -join ', '
        if ($problems.Count -gt 5) { $shown += ", and $($problems.Count - 5) more" }
        throw "The release files do not match release-files.sha256: $shown. Nothing was changed. Download the release again. If you changed the files on purpose, delete release-files.sha256."
    }
    Write-Output "Checked $($expected.Count) release files against release-files.sha256."
}

function Save-TagPersonalFile {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$ProfileRoot,
        [Parameter(Mandatory)][string]$Destination,
        [Parameter(Mandatory)][string[]]$RelativePaths
    )

    foreach ($relative in $RelativePaths) {
        $target = Join-Path $Destination $relative
        $null = [System.IO.Directory]::CreateDirectory((Split-Path -Parent $target))
        Copy-Item -LiteralPath (Join-Path $ProfileRoot $relative) -Destination $target
    }
}

function Write-TagInstallManifest {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][System.Collections.Generic.Dictionary[string, string]]$Files
    )

    $sorted = [ordered]@{}
    foreach ($key in $Files.Keys | Sort-Object) { $sorted[$key] = $Files[$key] }
    $directory = Split-Path -Parent $Path
    $null = [System.IO.Directory]::CreateDirectory($directory)
    $temporary = Join-Path $directory ('.install-manifest-' + [guid]::NewGuid().ToString('N') + '.tmp')
    try {
        $json = [ordered]@{ version = 1; files = $sorted } | ConvertTo-Json -Depth 3
        [System.IO.File]::WriteAllText($temporary, $json, [System.Text.UTF8Encoding]::new($false))
        [System.IO.File]::Move($temporary, $Path, $true)
    }
    finally {
        if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -Force }
    }
}

function Assert-TagJsonTree {
    [CmdletBinding()]
    param([AllowNull()][System.Text.Json.Nodes.JsonNode]$Node)

    if ($Node -is [System.Text.Json.Nodes.JsonObject]) {
        foreach ($entry in $Node.GetEnumerator()) {
            Assert-TagJsonTree -Node $entry.Value
        }
    }
    elseif ($Node -is [System.Text.Json.Nodes.JsonArray]) {
        foreach ($child in $Node) {
            Assert-TagJsonTree -Node $child
        }
    }
}

function Read-TagMcpConfig {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) {
        return ,([System.Text.Json.Nodes.JsonObject]::new())
    }
    try {
        $options = [System.Text.Json.JsonDocumentOptions]::new()
        $options.MaxDepth = 1000
        $root = [System.Text.Json.Nodes.JsonNode]::Parse(
            [System.IO.File]::ReadAllText($Path), $null, $options
        )
        if ($root -isnot [System.Text.Json.Nodes.JsonObject]) {
            throw 'The root must be an object.'
        }
        Assert-TagJsonTree -Node $root
        if ($root.ContainsKey('mcpServers') -and
            $root['mcpServers'] -isnot [System.Text.Json.Nodes.JsonObject]) {
            throw 'mcpServers must be an object.'
        }
        return ,$root
    }
    catch {
        throw 'Invalid mcp-config.json: expected a JSON object with an object-valued mcpServers.'
    }
}

function Test-TagMcpRegistered {
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory)][System.Text.Json.Nodes.JsonObject]$Root)

    return ($null -ne $Root['mcpServers'] -and $Root['mcpServers'].ContainsKey('tag-data-privacy'))
}

function Get-TagMcpEntry {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$DataRoot,
        [Parameter(Mandatory)][string[]]$Arguments,
        [string[]]$EnvironmentNames = @()
    )

    $environment = [ordered]@{
        TAG_DP_CONFIG = (Join-Path $DataRoot 'config.json')
        UV_PROJECT_ENVIRONMENT = (Join-Path $DataRoot '.venv')
        # uv 0.11 renamed this setting. Older versions know only the first name.
        UV_NATIVE_TLS = '1'
        UV_SYSTEM_CERTS = '1'
    }
    foreach ($name in $EnvironmentNames) {
        if ($name -cmatch '^[A-Z][A-Z0-9_]{0,63}$' -and -not $environment.Contains($name)) {
            $environment[$name] = '${' + $name + '}'
        }
    }
    $entry = [ordered]@{
        type = 'stdio'
        command = 'uv'
        args = $Arguments
        env = $environment
        tools = @('list_sources', 'list_tables', 'describe_table', 'list_relationships', 'check_query',
            'list_extracts', 'read_extract', 'create_synthetic', 'query_synthetic')
    }
    return ,([System.Text.Json.Nodes.JsonNode]::Parse(($entry | ConvertTo-Json -Depth 10)))
}

function Invoke-TagMcpProcess {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string[]]$Arguments,
        [ValidateRange(1, 2147483)][int]$TimeoutSeconds = 120,
        [Parameter(Mandatory)][string]$TimeoutMessage
    )

    $uv = Get-Command uv -ErrorAction Stop
    $uvPath = $uv.Source
    if ([string]::IsNullOrWhiteSpace($uvPath)) {
        throw 'uv must resolve to an executable on PATH.'
    }

    $startInfo = [System.Diagnostics.ProcessStartInfo]::new()
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $startInfo.RedirectStandardInput = $true
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $startInfo.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $startInfo.StandardErrorEncoding = [System.Text.Encoding]::UTF8
    if ([System.IO.Path]::GetExtension($uvPath) -in @('.cmd', '.bat')) {
        $startInfo.FileName = [System.Environment]::GetEnvironmentVariable('ComSpec')
        $commandArgs = $Arguments | ForEach-Object {
            if ($_ -match '[\s"&|<>^()%!]') { '"' + ($_ -replace '"', '""') + '"' } else { $_ }
        }
        $command = '"' + $uvPath + '" ' + ($commandArgs -join ' ')
        $startInfo.Arguments = '/d /s /c "' + $command + '"'
    }
    else {
        $startInfo.FileName = $uvPath
        foreach ($argument in $Arguments) {
            $startInfo.ArgumentList.Add($argument)
        }
    }

    $process = [System.Diagnostics.Process]::new()
    $process.StartInfo = $startInfo
    try {
        if (-not $process.Start()) {
            throw 'Could not start uv.'
        }
        $process.StandardInput.Close()
        $stdoutTask = $process.StandardOutput.ReadToEndAsync()
        $stderrTask = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit($TimeoutSeconds * 1000)) {
            try {
                if (-not $process.HasExited) {
                    $process.Kill($true)
                }
                $null = $process.WaitForExit(5000)
            }
            catch {
                throw $TimeoutMessage
            }
            throw $TimeoutMessage
        }
        return [pscustomobject]@{
            ExitCode = $process.ExitCode
            Stdout   = $stdoutTask.GetAwaiter().GetResult()
            Stderr   = $stderrTask.GetAwaiter().GetResult()
        }
    }
    finally {
        $process.Dispose()
    }
}

function Invoke-TagMcpStartup {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][string]$DataRoot,
        [Parameter(Mandatory)][string[]]$Arguments,
        [ValidateRange(1, 2147483)][int]$TimeoutSeconds = 120
    )

    $oldConfig = $env:TAG_DP_CONFIG
    $oldEnvironment = $env:UV_PROJECT_ENVIRONMENT
    $oldTls = $env:UV_NATIVE_TLS
    $oldCerts = $env:UV_SYSTEM_CERTS
    try {
        $env:TAG_DP_CONFIG = Join-Path $DataRoot 'config.json'
        $env:UV_PROJECT_ENVIRONMENT = Join-Path $DataRoot '.venv'
        $env:UV_NATIVE_TLS = '1'
        $env:UV_SYSTEM_CERTS = '1'
        $project = Join-Path $Root 'mcp\tag-data-privacy'
        & uv sync --project $project --locked --no-dev | Out-Host
        if ($LASTEXITCODE -ne 0) {
            throw 'uv sync failed. Close VS Code and Copilot CLI and try again.'
        }
        $startup = Invoke-TagMcpProcess -Arguments $Arguments -TimeoutSeconds $TimeoutSeconds -TimeoutMessage 'The tag-data-privacy test start did not finish within 120 seconds. Antivirus scanning can cause this; check your antivirus and try again.'
        $startup.Stdout | Out-Host
        $startup.Stderr | Out-Host
        if ($startup.ExitCode -ne 0) {
            throw 'The tag-data-privacy test start failed.'
        }
        $envNames = Invoke-TagMcpProcess -Arguments (@($Arguments) + @('--env-names')) -TimeoutSeconds $TimeoutSeconds -TimeoutMessage 'The tag-data-privacy --env-names call did not finish within 120 seconds.'
        $envNames.Stderr | Out-Host
        if ($envNames.ExitCode -ne 0) {
            Write-Warning 'Invalid tag-data-privacy config.json; registering without source environment references.'
            return @()
        }
        return @($envNames.Stdout -split '\r?\n' | Where-Object { $_ -ne '' })
    }
    finally {
        $env:TAG_DP_CONFIG = $oldConfig
        $env:UV_PROJECT_ENVIRONMENT = $oldEnvironment
        $env:UV_NATIVE_TLS = $oldTls
        $env:UV_SYSTEM_CERTS = $oldCerts
    }
}

function Write-TagMcpConfig {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][System.Text.Json.Nodes.JsonObject]$Root
    )

    $options = [System.Text.Json.JsonSerializerOptions]::new()
    $options.WriteIndented = $true
    $options.MaxDepth = 1000
    $options.Encoder = [System.Text.Encodings.Web.JavaScriptEncoder]::UnsafeRelaxedJsonEscaping
    $temporary = Join-Path (Split-Path -Parent $Path) ('.tag-mcp-' + [guid]::NewGuid().ToString('N') + '.tmp')
    try {
        [System.IO.File]::WriteAllText($temporary, $Root.ToJsonString($options), [System.Text.UTF8Encoding]::new($false))
        [System.IO.File]::Move($temporary, $Path, $true)
    }
    finally {
        if (Test-Path -LiteralPath $temporary) {
            Remove-Item -LiteralPath $temporary -Force
        }
    }
}

function Set-TagMcpRegistration {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Flag,
        [Parameter(Mandatory)][System.Text.Json.Nodes.JsonObject]$Root,
        [AllowNull()][System.Text.Json.Nodes.JsonNode]$Entry,
        [bool]$FlagEnabled
    )

    if (-not $PSCmdlet.ShouldProcess($Path, 'Update MCP registration and privacy flag')) { return }
    $hadFile = Test-Path -LiteralPath $Path -PathType Leaf
    $oldFile = if ($hadFile) { [System.IO.File]::ReadAllBytes($Path) } else { $null }
    $flagExisted = Test-Path -LiteralPath $Flag
    $hadFlag = Test-Path -LiteralPath $Flag -PathType Leaf
    $oldFlag = if ($hadFlag) { [System.IO.File]::ReadAllBytes($Flag) } else { $null }
    try {
        if ($FlagEnabled) {
            if (-not $hadFlag) { [System.IO.File]::WriteAllBytes($Flag, [byte[]]@()) }
        }
        elseif ($hadFlag) {
            Remove-Item -LiteralPath $Flag -Force
        }
        if ($null -ne $Entry) {
            if ($null -eq $Root['mcpServers']) {
                $Root['mcpServers'] = [System.Text.Json.Nodes.JsonObject]::new()
            }
            $Root['mcpServers']['tag-data-privacy'] = $Entry
            Write-TagMcpConfig -Path $Path -Root $Root
        }
        elseif ($null -ne $Root['mcpServers'] -and $Root['mcpServers'].ContainsKey('tag-data-privacy')) {
            $null = $Root['mcpServers'].Remove('tag-data-privacy')
            Write-TagMcpConfig -Path $Path -Root $Root
        }
    }
    catch {
        $registrationError = $_
        $rollbackErrors = [System.Collections.Generic.List[string]]::new()
        try {
            if ($hadFlag) { [System.IO.File]::WriteAllBytes($Flag, $oldFlag) }
            elseif (-not $flagExisted -and (Test-Path -LiteralPath $Flag)) { Remove-Item -LiteralPath $Flag -Force }
        }
        catch { $rollbackErrors.Add("flag: $($_.Exception.Message)") }
        try {
            if ($hadFile) {
                $current = if (Test-Path -LiteralPath $Path -PathType Leaf) { [System.IO.File]::ReadAllBytes($Path) } else { $null }
                if ($null -eq $current -or [Convert]::ToBase64String($current) -cne [Convert]::ToBase64String($oldFile)) {
                    [System.IO.File]::WriteAllBytes($Path, $oldFile)
                }
            }
            elseif (Test-Path -LiteralPath $Path) { Remove-Item -LiteralPath $Path -Force }
        }
        catch { $rollbackErrors.Add("mcp-config.json: $($_.Exception.Message)") }
        if ($rollbackErrors.Count -gt 0) {
            throw "Registration failed: $($registrationError.Exception.Message). Rollback incomplete: $($rollbackErrors -join '; ')"
        }
        throw $registrationError
    }
}

function Get-TagUninstallPlan {
    # Remove: installed by TAG and unchanged. Edited: from TAG, but changed by the user.
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)][System.Collections.Generic.Dictionary[string, string]]$Current,
        [Parameter(Mandatory)][System.Collections.Generic.Dictionary[string, string]]$Manifest
    )

    # What 'tag-observe enable-usage' and 'tag-evolve enable' copy from an installed template.
    $copies = @{
        'hooks/the-agent-guild-usage.json' = 'hooks/the-agent-guild-observe/usage-registration.json.template'
        'hooks/the-agent-guild-evolve.json' = 'hooks/the-agent-guild-evolve/evolve-registration.json.template'
    }
    $remove = [System.Collections.Generic.List[string]]::new()
    $edited = [System.Collections.Generic.List[string]]::new()
    foreach ($path in $Current.Keys | Sort-Object) {
        $source = if ($Manifest.ContainsKey($path)) { $path }
        elseif ($copies.ContainsKey($path)) { $copies[$path] }
        # A TAG hook file that the user renamed to turn it off.
        elseif ($path -match '^hooks/[^/]+\.json\.disabled$') { $path.Substring(0, $path.Length - '.disabled'.Length) }
        else { '' }
        if (-not $source -or -not $Manifest.ContainsKey($source)) { continue }
        if ($Manifest[$source] -eq $Current[$path]) { $remove.Add($path) } else { $edited.Add($path) }
    }
    # Registrations go first. If the process stops halfway, no hook is left that starts a missing script.
    return @{
        Remove = @($remove | Where-Object { $_ -match '^hooks/[^/]+$' }) + @($remove | Where-Object { $_ -notmatch '^hooks/[^/]+$' })
        Edited = $edited.ToArray()
        Other = $Current.Count - $remove.Count - $edited.Count
    }
}

function Remove-TagEmptyFolder {
    # Removes the folders that held TAG files, if nothing but Python's cache is left in them.
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)][string]$ProfileRoot, [Parameter(Mandatory)][string[]]$RelativePaths)

    $folders = [System.Collections.Generic.HashSet[string]]::new()
    foreach ($path in $RelativePaths) {
        for ($at = $path.LastIndexOf('/'); $at -gt 0; $at = $path.LastIndexOf('/', $at - 1)) { $null = $folders.Add($path.Substring(0, $at)) }
    }
    foreach ($folder in $folders | Sort-Object -Property Length -Descending) {
        $path = Join-Path $ProfileRoot $folder
        if (-not (Test-Path -LiteralPath $path -PathType Container) -or -not $PSCmdlet.ShouldProcess($path, 'Remove empty folder')) { continue }
        $cache = Join-Path $path '__pycache__'
        if ((Test-Path -LiteralPath $cache -PathType Container) -and
            -not ((Get-Item -LiteralPath $cache -Force).Attributes -band [System.IO.FileAttributes]::ReparsePoint) -and
            -not (Get-ChildItem -LiteralPath $cache -Force | Where-Object { $_.PSIsContainer -or $_.Extension -ne '.pyc' })) {
            Remove-Item -LiteralPath $cache -Recurse -Force
        }
        if (-not (Get-ChildItem -LiteralPath $path -Force)) { Remove-Item -LiteralPath $path -Force }
    }
}

function Invoke-TagUninstall {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$ProfileRoot,
        [Parameter(Mandatory)][string]$ManifestPath,
        [Parameter(Mandatory)][string]$SavedRoot,
        [Parameter(Mandatory)][string]$McpPath,
        [Parameter(Mandatory)][string]$PrivacyFlag
    )

    $manifest = Read-TagInstallManifest -Path $ManifestPath
    if ($null -eq $manifest -or $manifest.Count -eq 0 -or @($manifest.Keys | Where-Object {
                $_ -notmatch '^(?:agents|hooks|instructions|skills|mcp)(?:/[^/\\:]+)+$' -or $_ -match '/\.{1,2}(?:/|$)' }).Count -gt 0) {
        throw "There is no valid install record at '$ManifestPath', so TAG's files cannot be told apart from yours. Nothing was changed. Run a plain install first, then uninstall."
    }
    $config = Read-TagMcpConfig -Path $McpPath
    $plan = Get-TagUninstallPlan -Current (Get-TagFileMap -Root $ProfileRoot) -Manifest $manifest
    if ($plan.Edited.Count -gt 0) {
        Write-Warning ("These TAG files stay, because you changed them. Delete them yourself if you do not need them:" + [Environment]::NewLine +
            (($plan.Edited | ForEach-Object { "  $_" }) -join [Environment]::NewLine))
    }
    $folder = Join-Path $SavedRoot ((Get-Date -Format 'yyyyMMdd-HHmmss') + '-uninstall-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    if (-not $PSCmdlet.ShouldProcess($ProfileRoot, "Remove $($plan.Remove.Count) unchanged TAG files, after moving them to '$folder', and the tag-data-privacy MCP registration")) {
        foreach ($path in $plan.Remove) { Write-Verbose "Would remove $path" }
        return
    }

    $extra = @('.the-agent-guild-version', 'tag/install-manifest.json') | Where-Object { Test-Path -LiteralPath (Join-Path $ProfileRoot $_) -PathType Leaf }
    $moved = [System.Collections.Generic.List[string]]::new()
    try {
        # A move keeps the file until the end, so the copy and the way back are the same thing.
        foreach ($path in @($plan.Remove) + @($extra)) {
            $target = Join-Path $folder $path
            $null = [System.IO.Directory]::CreateDirectory((Split-Path -Parent $target))
            Move-Item -LiteralPath (Join-Path $ProfileRoot $path) -Destination $target
            $moved.Add($path)
        }
        # The registration goes last, because it restores itself.
        if ((Test-TagMcpRegistered -Root $config) -or (Test-Path -LiteralPath $PrivacyFlag -PathType Leaf)) {
            Set-TagMcpRegistration -Path $McpPath -Flag $PrivacyFlag -Root $config -Entry $null -FlagEnabled $false
        }
    }
    catch {
        $uninstallError = $_.Exception.Message
        $rollbackErrors = [System.Collections.Generic.List[string]]::new()
        foreach ($path in $moved) {
            try { Move-Item -LiteralPath (Join-Path $folder $path) -Destination (Join-Path $ProfileRoot $path) }
            catch { $rollbackErrors.Add("${path}: $($_.Exception.Message)") }
        }
        if ($rollbackErrors.Count -gt 0) {
            throw "Uninstall failed: $uninstallError. Not every file could be put back. Recover them from '$folder'. Errors: $($rollbackErrors -join '; ')"
        }
        try {
            if (Test-Path -LiteralPath $folder) { Remove-Item -LiteralPath $folder -Recurse -Force }
            if ((Test-Path -LiteralPath $SavedRoot) -and -not (Get-ChildItem -LiteralPath $SavedRoot -Force)) { Remove-Item -LiteralPath $SavedRoot -Force }
        }
        catch { Write-Warning "Could not remove the empty folders at '$folder': $($_.Exception.Message)" }
        throw "Uninstall failed, and every file was put back: $uninstallError"
    }

    try {
        Remove-TagEmptyFolder -ProfileRoot $ProfileRoot -RelativePaths (@($plan.Remove) + @('agents/x', 'hooks/x', 'instructions/x', 'skills/x', 'mcp/x'))
    }
    catch { Write-Warning "TAG was removed, but some empty folders remain: $($_.Exception.Message)" }
    Write-Output "Removed $($plan.Remove.Count) TAG files from $ProfileRoot. A copy is in '$folder'."
    if ($plan.Other -gt 0) { Write-Output "Kept $($plan.Other) file(s) that are not from TAG." }
    Write-Output "TAG's records in the 'tag' folder and your data in the 'tag-data-privacy' folder also stay. Delete them yourself if you do not need them."
    Write-Output 'Start a new Copilot session to finish.'
}

function Write-TagPrivacyOffWarning {
    [CmdletBinding()]
    param()

    Write-Warning @'
TAG data privacy mode is OFF. Copilot can still read real database rows through the mssql extension and terminal clients.
To turn it on, run: pwsh -NoProfile -File .\install.ps1 -RegisterMcp -BlockMssqlTool
Then start a new Copilot session.
'@
}

$defaultUserProfile = @(
    $env:USERPROFILE
    $env:HOME
    [Environment]::GetFolderPath([Environment+SpecialFolder]::UserProfile)
) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -First 1
$ProfileRoot = if ($env:INSTALL_TARGET_ROOT) {
    $env:INSTALL_TARGET_ROOT
}
elseif ($env:COPILOT_HOME) {
    $env:COPILOT_HOME
}
elseif ($defaultUserProfile) {
    Join-Path $defaultUserProfile '.copilot'
}
else {
    throw 'Cannot determine the user profile for the default install target.'
}

function Write-ReleaseBanner {
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute(
        'PSAvoidUsingWriteHost', '',
        Justification = 'The release banner is displayed in color.'
    )]
    param(
        [Parameter(Mandatory)][string]$Version,
        [Parameter(Mandatory)][string]$Updated
    )

    Write-Host ''
    Write-Host ' +----------------------------------------+' -ForegroundColor Magenta
    Write-Host '  _____  _    ____ ' -ForegroundColor Yellow
    Write-Host ' |_   _|/ \  / ___|' -ForegroundColor Yellow
    Write-Host '   | | / _ \| |  _ ' -ForegroundColor Yellow
    Write-Host '   | |/ ___ \ |_| |' -ForegroundColor Yellow
    Write-Host '   |_/_/   \_\____|' -ForegroundColor Yellow
    Write-Host ''
    Write-Host '          T H E   A G E N T   G U I L D' -ForegroundColor Cyan
    Write-Host ' +----------------------------------------+' -ForegroundColor Magenta
    Write-Host (" Installer v{0} | Updated {1}" -f $Version, $Updated) -ForegroundColor Blue
    Write-Host ''
}

function Resolve-TagInstallTarget {
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][string]$Target)

    $fullTarget = [System.IO.Path]::GetFullPath($Target)
    $pathRoot = [System.IO.Path]::GetPathRoot($fullTarget)
    if (-not $pathRoot) {
        throw "Unsafe install target '$Target': cannot determine filesystem root."
    }

    $relativeSegments = @($fullTarget.Substring($pathRoot.Length) -split '[\\/]' | Where-Object { $_ })
    if ($relativeSegments.Count -lt 2) {
        throw "Unsafe install target '$Target': target is a filesystem root or is too shallow."
    }

    $existingAncestor = $fullTarget
    $missingSegments = [System.Collections.Generic.Stack[string]]::new()
    while (-not (Test-Path -LiteralPath $existingAncestor)) {
        $leaf = Split-Path -Path $existingAncestor -Leaf
        if (-not $leaf) {
            throw "Unsafe install target '$Target': no existing parent can be validated."
        }
        $missingSegments.Push($leaf)
        $existingAncestor = Split-Path -Path $existingAncestor -Parent
    }

    $cursor = $existingAncestor
    while ($cursor -and $cursor -ne [System.IO.Path]::GetPathRoot($cursor)) {
        $item = Get-Item -LiteralPath $cursor -Force -ErrorAction Stop
        if (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw "Unsafe install target '$Target': symlink or junction detected at '$cursor'."
        }
        $cursor = Split-Path -Path $cursor -Parent
    }

    $canonicalTarget = (Resolve-Path -LiteralPath $existingAncestor -ErrorAction Stop).Path
    foreach ($segment in $missingSegments) {
        $canonicalTarget = Join-Path $canonicalTarget $segment
    }
    $canonicalTarget = [System.IO.Path]::GetFullPath($canonicalTarget).TrimEnd(
        [System.IO.Path]::DirectorySeparatorChar,
        [System.IO.Path]::AltDirectorySeparatorChar
    )
    $comparison = if ($IsWindows) {
        [System.StringComparison]::OrdinalIgnoreCase
    }
    else {
        [System.StringComparison]::Ordinal
    }

    function Test-TagPathSameOrAncestor {
        [CmdletBinding()]
        [OutputType([bool])]
        param(
            [Parameter(Mandatory)][string]$Ancestor,
            [Parameter(Mandatory)][string]$Descendant
        )
        if ($Ancestor.Equals($Descendant, $comparison)) { return $true }
        $prefix = $Ancestor.TrimEnd(
            [System.IO.Path]::DirectorySeparatorChar,
            [System.IO.Path]::AltDirectorySeparatorChar
        ) + [System.IO.Path]::DirectorySeparatorChar
        return $Descendant.StartsWith($prefix, $comparison)
    }

    $profileCandidates = @(
        $env:USERPROFILE
        $env:HOME
        [Environment]::GetFolderPath([Environment+SpecialFolder]::UserProfile)
    ) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique
    foreach ($profileCandidate in $profileCandidates) {
        $canonicalProfile = [System.IO.Path]::GetFullPath($profileCandidate).TrimEnd(
            [System.IO.Path]::DirectorySeparatorChar,
            [System.IO.Path]::AltDirectorySeparatorChar
        )
        if (Test-TagPathSameOrAncestor -Ancestor $canonicalTarget -Descendant $canonicalProfile) {
            throw "Unsafe install target '$Target': target contains the user profile."
        }
    }

    if ((Test-TagPathSameOrAncestor -Ancestor $canonicalTarget -Descendant $RepoRoot) -or
        (Test-TagPathSameOrAncestor -Ancestor $RepoRoot -Descendant $canonicalTarget)) {
        throw "Unsafe install target '$Target': target overlaps the source repository."
    }

    return $canonicalTarget
}

foreach ($component in $Components) {
    $source = Join-Path $RepoRoot $component
    if (-not (Test-Path -LiteralPath $source -PathType Container)) {
        throw "Required source directory is missing: $source"
    }
}
if (-not (Test-Path -LiteralPath $VersionMetadataPath -PathType Leaf)) {
    throw "Release version marker not found: $VersionMetadataPath"
}
$versionMetadata = Get-Content -LiteralPath $VersionMetadataPath -Raw | ConvertFrom-StringData
if ($versionMetadata['version'] -notmatch '^\d+(?:\.\d+)*$' -or
    [string]::IsNullOrWhiteSpace($versionMetadata['updated'])) {
    throw "Invalid release version marker: $VersionMetadataPath"
}
Write-ReleaseBanner -Version $versionMetadata['version'] -Updated $versionMetadata['updated']

$ProfileRoot = Resolve-TagInstallTarget -Target $ProfileRoot
if (-not $Uninstall) { Assert-TagReleaseFile -Root $RepoRoot }
foreach ($name in @($Components) + @('.the-agent-guild-version')) {
    $destination = Join-Path $ProfileRoot $name
    if (Test-Path -LiteralPath $destination) {
        $item = Get-Item -LiteralPath $destination -Force
        if (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw "Unsafe destination: symlink or junction detected at '$destination'."
        }
        if ($name -in $Components -and -not $item.PSIsContainer) {
            throw "Expected a destination directory: $destination"
        }
        if ($name -notin $Components -and $item.PSIsContainer) {
            throw "Expected a destination file: $destination"
        }
    }
}

$mcpPath = Join-Path $ProfileRoot 'mcp-config.json'
$dataRoot = Join-Path $ProfileRoot 'tag-data-privacy'
$privacyFlag = Join-Path $dataRoot 'block-mssql-tool'
Assert-TagUnlinkedPath -Path $dataRoot
Assert-TagUnlinkedPath -Path $mcpPath
$tagRoot = Join-Path $ProfileRoot 'tag'
$savedRoot = Join-Path $tagRoot 'backups'
$manifestPath = Join-Path $tagRoot 'install-manifest.json'
foreach ($path in @($tagRoot, $savedRoot, $manifestPath)) {
    Assert-TagUnlinkedPath -Path $path
}
foreach ($path in @($tagRoot, $savedRoot)) {
    if (Test-Path -LiteralPath $path -PathType Leaf) { throw "Expected a destination directory: $path" }
}
if ($Uninstall) {
    Invoke-TagUninstall -ProfileRoot $ProfileRoot -ManifestPath $manifestPath -SavedRoot $savedRoot -McpPath $mcpPath -PrivacyFlag $privacyFlag
    return
}
$blockWasSpecified = $PSBoundParameters.ContainsKey('BlockMssqlTool')
$mcpConfig = $null
$wasRegistered = $false
if (($RegisterMcp -or $UnregisterMcp) -and -not $WhatIfPreference) {
    if ($RegisterMcp -and -not (Get-Command uv -ErrorAction SilentlyContinue)) {
        throw 'RegisterMcp requires uv on PATH.'
    }
    $mcpConfig = Read-TagMcpConfig -Path $mcpPath
    $wasRegistered = Test-TagMcpRegistered -Root $mcpConfig
}

if ($PSCmdlet.ShouldProcess($ProfileRoot, 'Install or update TAG files in agents, hooks, instructions, skills, and mcp')) {
    New-Item -ItemType Directory -Path $ProfileRoot -Force | Out-Null
    $transactionRoot = Join-Path $ProfileRoot ('.tag-install-' + [guid]::NewGuid().ToString('N'))
    $stagedRoot = Join-Path $transactionRoot 'staged'
    $backupRoot = Join-Path $transactionRoot 'backup'
    $names = @($Components) + @('.the-agent-guild-version')
    $installed = [System.Collections.Generic.List[string]]::new()
    $backedUp = [System.Collections.Generic.List[string]]::new()
    $savedPath = $null
    $personal = @()
    $kept = @()
    $movedLinks = [System.Collections.Generic.List[string]]::new()

    try {
        New-Item -ItemType Directory -Path $stagedRoot, $backupRoot -Force | Out-Null
        foreach ($component in $Components) {
            $source = Join-Path $RepoRoot $component
            $staged = Join-Path $stagedRoot $component
            New-Item -ItemType Directory -Path $staged -Force | Out-Null
            if ($component -eq 'mcp') {
                Copy-TagMcpTree -Source $source -Destination $staged
            }
            else {
                Get-ChildItem -LiteralPath $source -Force | ForEach-Object {
                    Copy-Item -LiteralPath $_.FullName -Destination $staged -Recurse -Force
                }
            }
            if ($IsWindows) {
                Get-ChildItem -LiteralPath $staged -Recurse -File -Force |
                    Unblock-File -ErrorAction Stop
            }
        }
        Copy-Item -LiteralPath $VersionMetadataPath -Destination (Join-Path $stagedRoot '.the-agent-guild-version') -Force

        # Copy what the swap would lose, and stage what it must keep, before any live change.
        $release = Get-TagFileMap -Root $stagedRoot
        $manifest = Read-TagInstallManifest -Path $manifestPath
        $keepUnknown = $null -ne $manifest -or -not (Test-TagProfileInstalled -Root $ProfileRoot)
        $linked = [System.Collections.Generic.List[string]]::new()
        $current = Get-TagFileMap -Root $ProfileRoot -Linked $linked
        $plan = Get-TagInstallPlan -Current $current -Release $release -Manifest $manifest -KeepUnknown $keepUnknown
        $personal = @($plan.Save)
        $kept = @($plan.Keep)
        if ($kept.Count -gt 0) { Save-TagPersonalFile -ProfileRoot $ProfileRoot -Destination $stagedRoot -RelativePaths $kept }
        # The usage and Evolve recorders are registered only while the user has turned them on.
        foreach ($recorder in @(
                @{ Flag = 'observe/usage-enabled'; Template = 'the-agent-guild-observe/usage-registration.json.template'; Name = 'the-agent-guild-usage.json' }
                @{ Flag = 'evolve/enabled'; Template = 'the-agent-guild-evolve/evolve-registration.json.template'; Name = 'the-agent-guild-evolve.json' }
            )) {
            $template = Join-Path $stagedRoot 'hooks' $recorder.Template
            if ((Test-Path -LiteralPath (Join-Path $tagRoot $recorder.Flag) -PathType Leaf) -and (Test-Path -LiteralPath $template -PathType Leaf)) {
                Copy-Item -LiteralPath $template -Destination (Join-Path $stagedRoot 'hooks' $recorder.Name)
            }
        }
        if ($linked.Count -gt 0 -and -not $keepUnknown) {
            Write-Warning "Links in the managed directories are not copied and will be removed (their targets are not touched): $($linked -join ', ')"
        }
        if ($personal.Count -gt 0) {
            $createdRoots = @(@($savedRoot, $tagRoot) | Where-Object { -not (Test-Path -LiteralPath $_) })
            $savedPath = Join-Path $savedRoot ((Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
            try {
                Save-TagPersonalFile -ProfileRoot $ProfileRoot -Destination $savedPath -RelativePaths $personal
            }
            catch {
                $copyError = $_.Exception.Message
                $partial = $savedPath
                $savedPath = $null
                try {
                    if (Test-Path -LiteralPath $partial) { Remove-Item -LiteralPath $partial -Recurse -Force }
                    foreach ($path in $createdRoots) {
                        if ((Test-Path -LiteralPath $path) -and -not (Get-ChildItem -LiteralPath $path -Force)) {
                            Remove-Item -LiteralPath $path -Force
                        }
                    }
                }
                catch {
                    Write-Warning "Could not remove the incomplete backup at '$partial': $($_.Exception.Message)"
                }
                throw "Could not copy your files to '$partial', so nothing was changed: $copyError"
            }
        }

        foreach ($name in $names) {
            $destination = Join-Path $ProfileRoot $name
            if (Test-Path -LiteralPath $destination) {
                Move-Item -LiteralPath $destination -Destination (Join-Path $backupRoot $name)
                $backedUp.Add($name)
            }
            Move-Item -LiteralPath (Join-Path $stagedRoot $name) -Destination $destination
            $installed.Add($name)
        }
        if ($keepUnknown) {
            foreach ($link in $linked) {
                $destination = Join-Path $ProfileRoot $link
                if (Test-Path -LiteralPath $destination) {
                    Write-Warning "The link '$link' was replaced, because this TAG version has a file or folder of that name. Its target was not touched."
                    continue
                }
                $null = [System.IO.Directory]::CreateDirectory((Split-Path -Parent $destination))
                Move-Item -LiteralPath (Join-Path $backupRoot $link) -Destination $destination
                $movedLinks.Add($link)
            }
        }
    }
    catch {
        $installError = $_
        $savedNote = if ($savedPath) { " A copy of your files is in '$savedPath'." } else { '' }
        $rollbackErrors = [System.Collections.Generic.List[string]]::new()
        # Links were moved, not copied, so they go back before their folders do.
        foreach ($link in $movedLinks) {
            try { Move-Item -LiteralPath (Join-Path $ProfileRoot $link) -Destination (Join-Path $backupRoot $link) }
            catch { $rollbackErrors.Add("${link}: $($_.Exception.Message)") }
        }
        for ($index = $names.Count - 1; $index -ge 0; $index--) {
            $name = $names[$index]
            $destination = Join-Path $ProfileRoot $name
            try {
                if ($installed.Contains($name)) {
                    Remove-Item -LiteralPath $destination -Recurse -Force
                }
                if ($backedUp.Contains($name)) {
                    Move-Item -LiteralPath (Join-Path $backupRoot $name) -Destination $destination
                }
            }
            catch {
                $rollbackErrors.Add("${name}: $($_.Exception.Message)")
            }
        }
        if ($rollbackErrors.Count -gt 0) {
            throw "Install failed: $($installError.Exception.Message). Rollback incomplete. Recover previous files from '$backupRoot'. Errors: $($rollbackErrors -join '; ')$savedNote"
        }
        if (Test-Path -LiteralPath $transactionRoot) {
            try {
                Remove-Item -LiteralPath $transactionRoot -Recurse -Force
            }
            catch {
                Write-Warning "Could not remove temporary installer files at '$transactionRoot': $($_.Exception.Message)"
            }
        }
        throw "Install failed; previous profile restored: $($installError.Exception.Message)$savedNote"
    }

    try {
        Remove-Item -LiteralPath $transactionRoot -Recurse -Force
    }
    catch {
        Write-Warning "Install succeeded, but previous files remain at '$backupRoot': $($_.Exception.Message)"
    }
    try {
        Write-TagInstallManifest -Path $manifestPath -Files $release
    }
    catch {
        Write-Warning "Install succeeded, but the install record '$manifestPath' could not be written, so the next install may copy more files than needed: $($_.Exception.Message)"
    }
    if ($savedPath) {
        $note = "Copied $($personal.Count) file(s) that this install replaced or removed to '$savedPath'."
        if ($null -eq $manifest) {
            $note += ' There was no valid install record, so some of these may be files from an older TAG version.'
        }
        $note += [Environment]::NewLine + (($personal | Select-Object -First 10 | ForEach-Object { "  $_" }) -join [Environment]::NewLine)
        if ($personal.Count -gt 10) { $note += [Environment]::NewLine + "  and $($personal.Count - 10) more" }
        Write-Warning $note
    }
    if ($kept.Count -gt 0) { Write-Output "Kept $($kept.Count) file(s) in these folders that are not from TAG." }
    foreach ($component in $Components) {
        Write-Output "Installed $component to $(Join-Path $ProfileRoot $component)"
    }
    Write-Output "Installed version $($versionMetadata['version']) to $ProfileRoot"

    if ($RegisterMcp) {
        try {
            New-Item -ItemType Directory -Path $dataRoot, (Join-Path $dataRoot 'extracts'), (Join-Path $dataRoot 'synthetic') -Force | Out-Null
            $userConfig = Join-Path $dataRoot 'config.json'
            if (-not (Test-Path -LiteralPath $userConfig)) {
                Copy-Item -LiteralPath (Join-Path $ProfileRoot 'mcp\tag-data-privacy\config.empty.json') -Destination $userConfig
            }
            $registeredArgs = @('run', '--project', (Join-Path $ProfileRoot 'mcp\tag-data-privacy'), '--locked', '--no-dev', '--quiet', 'tag-data-privacy')
            $environmentNames = @(Invoke-TagMcpStartup -Root $ProfileRoot -DataRoot $dataRoot -Arguments $registeredArgs)
            $entry = Get-TagMcpEntry -DataRoot $dataRoot -Arguments $registeredArgs -EnvironmentNames $environmentNames
            $flagWasOn = Test-Path -LiteralPath $privacyFlag -PathType Leaf
            $flagEnabled = if ($blockWasSpecified) { [bool]$BlockMssqlTool } elseif ($wasRegistered) { $flagWasOn } else { $true }
            Set-TagMcpRegistration -Path $mcpPath -Flag $privacyFlag -Root $mcpConfig -Entry $entry -FlagEnabled $flagEnabled
            if ($flagEnabled -and -not $flagWasOn) {
                Write-Output 'Direct database queries by Copilot are now blocked. To opt out, run: pwsh -NoProfile -File .\install.ps1 -RegisterMcp -BlockMssqlTool:$false'
            }
            if (-not $flagEnabled) { Write-TagPrivacyOffWarning }
        }
        catch {
            throw "The pack is installed but the server is not registered. $($_.Exception.Message)"
        }
    }
    elseif ($UnregisterMcp) {
        Set-TagMcpRegistration -Path $mcpPath -Flag $privacyFlag -Root $mcpConfig -Entry $null -FlagEnabled $false
    }
    elseif (Test-Path -LiteralPath $mcpPath -PathType Leaf) {
        try {
            $plainConfig = Read-TagMcpConfig -Path $mcpPath
            if ((Test-TagMcpRegistered -Root $plainConfig) -and -not (Test-Path -LiteralPath $privacyFlag -PathType Leaf)) {
                Write-TagPrivacyOffWarning
            }
        }
        catch {
            Write-Verbose 'Skipping the privacy mode check because mcp-config.json is unreadable or invalid.'
        }
    }
}
elseif ($WhatIfPreference) {
    $release = Get-TagFileMap -Root $RepoRoot
    $manifest = Read-TagInstallManifest -Path $manifestPath
    $current = Get-TagFileMap -Root $ProfileRoot
    $keepUnknown = $null -ne $manifest -or -not (Test-TagProfileInstalled -Root $ProfileRoot)
    foreach ($relative in (Get-TagInstallPlan -Current $current -Release $release -Manifest $manifest -KeepUnknown $keepUnknown).Save) {
        $null = $PSCmdlet.ShouldProcess((Join-Path $ProfileRoot $relative), "Save a copy under '$savedRoot' before replacing")
    }
    if ($RegisterMcp -or $UnregisterMcp) {
        $null = $PSCmdlet.ShouldProcess($mcpPath, 'Update MCP registration and privacy flag')
    }
}
