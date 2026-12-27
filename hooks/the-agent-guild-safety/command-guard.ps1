#Requires -Version 7.4
# safety.command-guard: preToolUse guard for commands that cannot be undone and for changes to TAG's own hooks.
# This file covers Git, GitHub and package publishing; path-guard.ps1 covers folders, TAG's files and teardown.
# Returns deny or no decision; never allow, ask, or modified input. Always exits 0: on this host a
# failing preToolUse hook denies every command.
# Not a security boundary. Not covered: dynamic command names or arguments, cmd /c, nested pwsh,
# Invoke-Expression, Start-Process, --%, git or shell aliases, scripts, and wrappers such as npx or uv run.
[CmdletBinding()]
param([switch]$LibraryOnly)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$script:CmdGuardClock = [System.Diagnostics.Stopwatch]::StartNew()

$script:CmdGuardInputLimit = 1048576
$script:CmdGuardTextLimit = 65536
# Unterminated nested expandable strings make the parser quadratic, so only this many '$(' are parsed.
$script:CmdGuardSubexpressionLimit = 1000
$script:CmdGuardDefaultDeadline = 3000
$script:CmdGuardStatusTimeout = 2000
$script:CmdGuardDirectoryCommands = @('set-location', 'cd', 'sl', 'chdir', 'push-location', 'pushd', 'pop-location', 'popd')
# Git subcommands that cannot change whether tracked files have uncommitted work.
$script:CmdGuardReadOnlyGit = @(
    'status', 'log', 'diff', 'show', 'rev-parse', 'rev-list', 'branch', 'tag', 'remote', 'fetch', 'config',
    'ls-files', 'ls-tree', 'ls-remote', 'describe', 'cat-file', 'reflog', 'blame', 'grep', 'shortlog',
    'for-each-ref', 'show-ref', 'merge-base', 'name-rev', 'count-objects', 'version', 'help'
)
# PowerShell compiles a function on its first call, so the larger checks run only for the names they know.
$script:CmdGuardPublishers = @('npm', 'pnpm', 'yarn', 'uv', 'twine', 'dotnet', 'cargo', 'py', 'python', 'docker', 'podman', 'vsce', 'ovsx',
    'publish-psresource', 'publish-module', 'publish-script')
$script:CmdGuardReason = @{
    Discard    = 'would discard work that cannot be recovered. Commit or stash (including untracked files) first instead.'
    History    = 'would rewrite or delete remote history.'
    Merge      = 'would merge into a shared branch.'
    Publish    = 'would publish or delete a release, package, or repository.'
    Delete     = 'would delete files that Git cannot restore, or a folder it could not check.'
    Tamper     = "would change TAG's own hooks, checks, or privacy settings."
    Teardown   = 'would tear down cloud or cluster resources, or erase a disk.'
    Unassessed = 'could not be assessed.'
}

# Tools of the GitHub MCP server that do what is blocked in the terminal. Hosts put the server's name in
# front. The hook registration holds the same list.
$script:CmdGuardToolCategory = [ordered]@{ merge_pull_request = 'Merge'; delete_repository = 'Publish' }

# Optional, so a missing file cannot take the Git checks down with it. 'tag-observe doctor' reports it.
$script:CmdGuardHasPathGuard = $false
try {
    . ([System.IO.Path]::Combine($PSScriptRoot, 'path-guard.ps1'))
    $script:CmdGuardHasPathGuard = $true
}
catch { $null = $_ }

function Get-CommandGuardToken {
    # Constant text of one command element; $null for anything only known at run time.
    param($Element)
    if ($Element -is [System.Management.Automation.Language.StringConstantExpressionAst]) { return $Element.Value }
    if ($Element -is [System.Management.Automation.Language.ExpandableStringExpressionAst]) {
        if ($Element.NestedExpressions.Count -eq 0) { return $Element.Value }
        return $null
    }
    if ($Element -is [System.Management.Automation.Language.CommandParameterAst] -or
        $Element -is [System.Management.Automation.Language.ConstantExpressionAst]) { return $Element.Extent.Text }
    $null
}

function Get-CommandGuardInvocation {
    # Normalized command name and argument tokens of one CommandAst.
    param($Command)
    $elements = $Command.CommandElements
    $first = Get-CommandGuardToken $elements[0]
    $name = ''
    if ($first) {
        $name = $first.Split([char[]]@('\', '/'))[-1].ToLowerInvariant()
        foreach ($extension in '.exe', '.cmd', '.bat', '.ps1') {
            if ($name.EndsWith($extension)) { $name = $name.Substring(0, $name.Length - $extension.Length); break }
        }
    }
    $arguments = [System.Collections.Generic.List[object]]::new()
    for ($i = 1; $i -lt $elements.Count; $i++) {
        $element = $elements[$i]
        if ($element -is [System.Management.Automation.Language.ArrayLiteralAst]) {
            foreach ($item in $element.Elements) { $arguments.Add((Get-CommandGuardToken $item)) }
        }
        else { $arguments.Add((Get-CommandGuardToken $element)) }
    }
    @{ Name = $name; Arguments = $arguments.ToArray(); Ast = $Command }
}

function Test-CommandGuardLongOption {
    # True when $Token is $Option or an abbreviation of it at least $Minimum characters long.
    param([string]$Token, [string]$Option, [int]$Minimum)
    $name = $Token.Split('=')[0].ToLowerInvariant()
    $name.Length -ge $Minimum -and $Option.StartsWith($name, [System.StringComparison]::Ordinal)
}

function Read-CommandGuardOption {
    # Splits tokens into long options, short flag letters and positionals. $ValueShort letters and
    # $ValueLong options consume a value; $null tokens (run-time values) are kept as positionals.
    param([AllowEmptyCollection()][object[]]$Tokens = @(), [string]$ValueShort = '', [string[]]$ValueLong = @())
    $long = [System.Collections.Generic.List[string]]::new()
    $short = [System.Text.StringBuilder]::new()
    $positional = [System.Collections.Generic.List[object]]::new()
    $afterDash = [System.Collections.Generic.List[object]]::new()
    $literal = $false
    for ($i = 0; $i -lt $Tokens.Count; $i++) {
        $token = $Tokens[$i]
        if ($literal) { $afterDash.Add($token); $positional.Add($token); continue }
        if ($null -eq $token -or -not $token.StartsWith('-') -or $token.Length -lt 2) { $positional.Add($token); continue }
        if ($token -eq '--') { $literal = $true; continue }
        if ($token.StartsWith('--')) {
            $long.Add($token.ToLowerInvariant())
            if ($token.ToLowerInvariant() -in $ValueLong) { $i++ }
            continue
        }
        for ($c = 1; $c -lt $token.Length; $c++) {
            $null = $short.Append($token[$c])
            if ($ValueShort.IndexOf($token[$c]) -ge 0) {
                if ($c -eq $token.Length - 1) { $i++ }
                break
            }
        }
    }
    @{ Long = $long.ToArray(); Short = $short.ToString(); Positional = $positional.ToArray(); AfterDash = $afterDash.ToArray() }
}

function Test-CommandGuardAnyLong {
    param([AllowEmptyCollection()][string[]]$Long = @(), [string]$Option, [int]$Minimum)
    foreach ($token in $Long) {
        if (Test-CommandGuardLongOption -Token $token -Option $Option -Minimum $Minimum) { return $true }
    }
    $false
}

function Test-CommandGuardWhatIf {
    # True for a PowerShell cmdlet that only previews: -WhatIf or a short form of it, but not -WhatIf:$false.
    param([AllowEmptyCollection()][object[]]$Tokens = @())
    foreach ($token in $Tokens) {
        if ($null -eq $token -or $token.Length -lt 3) { continue }
        if ($token -eq '-wi' -or $token -eq '-WhatIf:$true' -or '-whatif'.StartsWith($token.ToLowerInvariant(), [System.StringComparison]::Ordinal)) { return $true }
    }
    $false
}

function Get-CommandGuardGitCall {
    # Separates Git global options from the subcommand and its arguments.
    param([AllowEmptyCollection()][object[]]$Tokens = @())
    $call = @{ Directories = [System.Collections.Generic.List[string]]::new(); DirectoryKnown = $true; NoRequireForce = $false; Subcommand = ''; Rest = @() }
    $i = 0
    while ($i -lt $Tokens.Count) {
        $token = $Tokens[$i]
        $value = if ($i + 1 -lt $Tokens.Count) { $Tokens[$i + 1] } else { $null }
        if ($null -eq $token) { $call.DirectoryKnown = $false; $i++; continue }
        if ($token -ceq '-C') {
            if ($null -eq $value) { $call.DirectoryKnown = $false } else { $call.Directories.Add($value) }
            $i += 2; continue
        }
        if ($token -ceq '-c') {
            if ($value -like 'core.worktree=*' -or $value -like 'core.bare=*') { $call.DirectoryKnown = $false }
            if ($value -eq 'clean.requireForce=false') { $call.NoRequireForce = $true }
            $i += 2; continue
        }
        if ($token -in @('--git-dir', '--work-tree')) { $call.DirectoryKnown = $false; $i += 2; continue }
        if ($token -like '--git-dir=*' -or $token -like '--work-tree=*') { $call.DirectoryKnown = $false; $i++; continue }
        if ($token -in @('--namespace', '--super-prefix', '--config-env', '--attr-source')) { $i += 2; continue }
        if ($token.StartsWith('-')) { $i++; continue }
        $call.Subcommand = $token.ToLowerInvariant()
        if ($i + 1 -lt $Tokens.Count) { $call.Rest = @($Tokens[($i + 1)..($Tokens.Count - 1)]) }
        break
    }
    $call
}

function Get-CommandGuardGitFinding {
    # @{ Category; CheckTree } for a guarded Git command, otherwise $null.
    param([hashtable]$Call)
    $rest = @($Call.Rest)
    $discard = @{ Category = 'Discard'; CheckTree = $true }
    switch ($Call.Subcommand) {
        'reset' {
            $options = Read-CommandGuardOption -Tokens $rest
            if (Test-CommandGuardAnyLong -Long $options.Long -Option '--hard' -Minimum 3) { return $discard }
        }
        'checkout' {
            $options = Read-CommandGuardOption -Tokens $rest -ValueShort 'bB'
            if ($options.Short.Contains('f') -or (Test-CommandGuardAnyLong -Long $options.Long -Option '--force' -Minimum 3)) { return $discard }
            if ($options.AfterDash.Count -gt 0 -or (Test-CommandGuardAnyLong -Long $options.Long -Option '--pathspec-from-file' -Minimum 8)) { return $discard }
            if (@($options.Positional | Where-Object { $_ -in @('.', './', '.\', ':/') }).Count -gt 0) { return $discard }
        }
        'switch' {
            $options = Read-CommandGuardOption -Tokens $rest -ValueShort 'cC'
            if ($options.Short.Contains('f') -or $options.Long -contains '--force' -or
                (Test-CommandGuardAnyLong -Long $options.Long -Option '--discard-changes' -Minimum 4)) { return $discard }
        }
        'restore' {
            $options = Read-CommandGuardOption -Tokens $rest -ValueShort 's' -ValueLong '--source'
            if ($options.Long -contains '--help') { return $null }
            if ($options.Positional.Count -eq 0 -and -not $options.Short.Contains('p') -and
                -not (Test-CommandGuardAnyLong -Long $options.Long -Option '--pathspec-from-file' -Minimum 8)) { return $null }
            $staged = $options.Short.Contains('S') -or (Test-CommandGuardAnyLong -Long $options.Long -Option '--staged' -Minimum 4)
            $worktree = $options.Short.Contains('W') -or (Test-CommandGuardAnyLong -Long $options.Long -Option '--worktree' -Minimum 3)
            if ($worktree -or -not $staged) { return $discard }
        }
        'clean' {
            $options = Read-CommandGuardOption -Tokens $rest -ValueShort 'e' -ValueLong '--exclude'
            $force = $Call.NoRequireForce -or $options.Short.Contains('f') -or
                (Test-CommandGuardAnyLong -Long $options.Long -Option '--force' -Minimum 3)
            $dryRun = $options.Short.Contains('n') -or (Test-CommandGuardAnyLong -Long $options.Long -Option '--dry-run' -Minimum 3)
            if ($force -and -not $dryRun) { return @{ Category = 'Discard'; CheckTree = $false } }
        }
        'stash' {
            $action = @($rest | Where-Object { $_ -notin @('-q', '--quiet') } | Select-Object -First 1)
            if ($action.Count -gt 0 -and $action[0] -in @('drop', 'clear')) { return @{ Category = 'Discard'; CheckTree = $false } }
        }
        'worktree' {
            # Git itself removes a clean worktree without --force.
            $options = Read-CommandGuardOption -Tokens $rest
            # Not [0]: with no arguments that throws, and an error here lets the whole command line through.
            if (($options.Positional | Select-Object -First 1) -eq 'remove' -and ($options.Short.Contains('f') -or
                    (Test-CommandGuardAnyLong -Long $options.Long -Option '--force' -Minimum 3))) { return @{ Category = 'Discard'; CheckTree = $false } }
        }
        'push' {
            $options = Read-CommandGuardOption -Tokens $rest -ValueShort 'o' -ValueLong '--push-option', '--repo', '--receive-pack', '--exec'
            $history = $options.Short.Contains('f') -or $options.Short.Contains('d') -or $options.Long -contains '--force' -or
                (Test-CommandGuardAnyLong -Long $options.Long -Option '--mirror' -Minimum 3) -or
                (Test-CommandGuardAnyLong -Long $options.Long -Option '--delete' -Minimum 4) -or
                @($options.Positional | Where-Object { $_ -and $_.Length -gt 1 -and ($_[0] -eq '+' -or $_[0] -eq ':') }).Count -gt 0
            # --prune deletes every remote branch that has no local copy.
            if (-not $history -and (Test-CommandGuardAnyLong -Long $options.Long -Option '--prune' -Minimum 4) -and
                -not $options.Short.Contains('n') -and -not (Test-CommandGuardAnyLong -Long $options.Long -Option '--dry-run' -Minimum 4)) { $history = $true }
            if ($history) { return @{ Category = 'History'; CheckTree = $false } }
        }
    }
    $null
}

function Get-CommandGuardGhDeleteCategory {
    # What a DELETE call to this GitHub API path removes, or '' for things such as comments and labels.
    param([string]$Path)
    $prefix = 'https://api.github.com/'
    if ($Path.StartsWith($prefix, [System.StringComparison]::Ordinal)) { $Path = $Path.Substring($prefix.Length) }
    $parts = @($Path.Trim('/').Split('/'))
    if ($parts[0] -in @('orgs', 'users', 'user') -and $parts -contains 'packages') { return 'Publish' }
    if ($parts[0] -ne 'repos') { return '' }
    if ($parts.Count -eq 3) { return 'Publish' }
    if ($parts.Count -ge 5 -and $parts[3] -eq 'releases') { return 'Publish' }
    if ($parts.Count -ge 6 -and $parts[3] -eq 'git' -and $parts[4] -eq 'refs') { return 'History' }
    ''
}

function Get-CommandGuardGhCategory {
    param([AllowEmptyCollection()][object[]]$Tokens = @())
    if ($Tokens -contains '--help') { return '' }
    $positional = [System.Collections.Generic.List[object]]::new()
    $method = $null
    $hasMethod = $false
    $hasFields = $false
    # A forced update of a branch, or a body in a file that this check does not read.
    $mayForce = $false
    for ($i = 0; $i -lt $Tokens.Count; $i++) {
        $token = $Tokens[$i]
        if ($null -eq $token -or -not $token.StartsWith('-')) { $positional.Add($token); continue }
        $option = $token
        $attached = $null
        if ($token.StartsWith('--')) {
            $equals = $token.IndexOf('=')
            if ($equals -gt 0) { $option = $token.Substring(0, $equals); $attached = $token.Substring($equals + 1) }
        }
        elseif ($token.Length -gt 2) { $option = $token.Substring(0, 2); $attached = $token.Substring(2).TrimStart('=') }
        $takesValue = $option -cin @('-R', '--repo', '-X', '--method', '-f', '-F', '--field', '--raw-field', '--input', '-H', '--header',
            '-q', '--jq', '-t', '--template', '-p', '--preview', '--hostname', '--cache')
        $value = $attached
        if ($takesValue -and $null -eq $attached -and $i + 1 -lt $Tokens.Count) { $i++; $value = $Tokens[$i] }
        if ($option -cin @('-X', '--method')) { $hasMethod = $true; $method = $value }
        if ($option -cin @('-f', '-F', '--field', '--raw-field', '--input')) { $hasFields = $true }
        if ($option -ceq '--input' -or ($option -cin @('-f', '-F', '--field', '--raw-field') -and $value -eq 'force=true')) { $mayForce = $true }
    }
    if ($positional.Count -lt 2) { return '' }
    $area = $positional[0]
    $verb = $positional[1]
    if ($area -eq 'pr' -and $verb -eq 'merge') { return 'Merge' }
    if ($area -in @('release', 'repo') -and $verb -eq 'delete') { return 'Publish' }
    if ($area -eq 'api' -and $verb) {
        $path = $verb.Split([char[]]@('?', '#'))[0].TrimEnd('/').ToLowerInvariant()
        # A method that is only known at run time counts as DELETE.
        if ($hasMethod -and ($null -eq $method -or $method -eq 'DELETE')) {
            $category = Get-CommandGuardGhDeleteCategory -Path $path
            if ($category) { return $category }
        }
        if ($method -eq 'PATCH' -and $mayForce -and (Get-CommandGuardGhDeleteCategory -Path $path) -eq 'History') { return 'History' }
        if (-not ($path.EndsWith('/merge') -or $path.EndsWith('/merges'))) { return '' }
        $write = if ($hasMethod) { $null -eq $method -or $method -in @('POST', 'PUT', 'PATCH', 'DELETE') } else { $hasFields }
        if ($write) { return 'Merge' }
    }
    ''
}

function Test-CommandGuardPublish {
    param([string]$Name, [AllowEmptyCollection()][object[]]$Tokens = @())
    if ($Tokens -contains '--help') { return $false }
    $valueLong = @('--prefix', '--registry', '--userconfig', '--loglevel', '--tag', '--access', '--otp', '--workspace', '--filter',
        '--dir', '--cwd', '--directory', '--project', '--python', '--config-file', '--cache-dir', '--color', '--manifest-path', '--config')
    $valueShort = switch ($Name) { 'npm' { 'wC' } 'pnpm' { 'CF' } 'cargo' { 'ZC' } default { '' } }
    if ($Name.StartsWith('publish-')) { return -not (Test-CommandGuardWhatIf -Tokens $Tokens) }
    if ($Name -in @('docker', 'podman')) {
        $options = Read-CommandGuardOption -Tokens $Tokens -ValueShort 'cHl' -ValueLong '--context', '--config', '--host', '--log-level', '--connection', '--url'
        $words = @($options.Positional)
        return $words.Count -gt 0 -and ($words[0] -eq 'push' -or ($words.Count -gt 1 -and $words[0] -eq 'image' -and $words[1] -eq 'push'))
    }
    if ($Name -in @('vsce', 'ovsx')) {
        # ovsx takes its options before the subcommand too.
        $options = Read-CommandGuardOption -Tokens $Tokens -ValueShort 'pr' -ValueLong '--pat', '--registryUrl'
        return ($options.Positional | Select-Object -First 1) -in @('publish', 'unpublish')
    }
    $isPython = $Name -eq 'py' -or $Name -eq 'python' -or $Name.StartsWith('python3')
    if ($isPython) {
        $module = [Array]::IndexOf([object[]]$Tokens, '-m')
        if ($module -lt 0 -or $module + 2 -ge $Tokens.Count -or $Tokens[$module + 1] -ne 'twine') { return $false }
        for ($i = 0; $i -lt $module; $i++) {
            if ($Tokens[$i] -cin @('-X', '-W')) { $i++; continue }
            if ($null -eq $Tokens[$i] -or -not $Tokens[$i].StartsWith('-')) { return $false }
        }
        $Name = 'twine'
        $Tokens = @($Tokens[($module + 2)..($Tokens.Count - 1)])
    }
    if ($Name -notin @('npm', 'pnpm', 'yarn', 'uv', 'twine', 'dotnet', 'cargo')) { return $false }
    $options = Read-CommandGuardOption -Tokens $Tokens -ValueShort $valueShort -ValueLong $valueLong
    $words = @($options.Positional)
    if ($Name -eq 'cargo' -and $words.Count -gt 0 -and "$($words[0])".StartsWith('+')) { $words = @($words | Select-Object -Skip 1) }
    $first = if ($words.Count -gt 0) { $words[0] } else { '' }
    $second = if ($words.Count -gt 1) { $words[1] } else { '' }
    $dryRun = $options.Long -contains '--dry-run' -or $options.Long -contains '--dry-run=true'
    switch ($Name) {
        { $_ -in 'npm', 'pnpm', 'yarn' } {
            $publish = $first -eq 'publish' -or ($Name -eq 'yarn' -and (($first -eq 'npm' -and $second -eq 'publish') -or
                    ($first -eq 'workspace' -and $words.Count -gt 2 -and $words[2] -eq 'publish')))
            return $publish -and -not $dryRun
        }
        'uv' { return $first -eq 'publish' -and -not $dryRun }
        'twine' { return $first -eq 'upload' }
        'dotnet' { return $first -eq 'nuget' -and $second -eq 'push' }
        'cargo' { return $first -eq 'publish' -and -not $dryRun -and -not $options.Short.Contains('n') }
    }
    $false
}

function Get-CommandGuardFinding {
    param([hashtable]$Invocation)
    $name = $Invocation.Name
    if ($name -eq 'git') { return Get-CommandGuardGitFinding -Call (Get-CommandGuardGitCall -Tokens $Invocation.Arguments) }
    $category = if ($name -eq 'gh') { Get-CommandGuardGhCategory -Tokens $Invocation.Arguments }
    elseif (($name -in $script:CmdGuardPublishers -or $name.StartsWith('python3')) -and
        (Test-CommandGuardPublish -Name $name -Tokens $Invocation.Arguments)) { 'Publish' }
    else { '' }
    if ($category) { return @{ Category = $category; CheckTree = $false } }
    $null
}

function Test-CommandGuardStraightLine {
    # True when a command always runs, in order: no block, branch, loop or '||' encloses it.
    param($Ast)
    $node = $Ast.Parent
    while ($null -ne $node.Parent) {
        if ($node -is [System.Management.Automation.Language.PipelineChainAst]) {
            if ($node.Operator.ToString() -ne 'AndAnd') { return $false }
        }
        elseif ($node -isnot [System.Management.Automation.Language.PipelineAst] -and
            $node -isnot [System.Management.Automation.Language.NamedBlockAst]) { return $false }
        $node = $node.Parent
    }
    $true
}

function Resolve-CommandGuardLocation {
    # New directory after a location command, or '' when it cannot be known.
    param([hashtable]$Invocation, [string]$Directory)
    if (-not $Directory -or $Invocation.Name -in @('pop-location', 'popd')) { return '' }
    if (-not (Test-CommandGuardStraightLine -Ast $Invocation.Ast)) { return '' }
    $tokens = @($Invocation.Arguments)
    if ($tokens.Count -eq 2 -and $tokens[0] -in @('-Path', '-LiteralPath')) { $tokens = @($tokens[1]) }
    if ($tokens.Count -ne 1) { return '' }
    $target = $tokens[0]
    if (-not $target -or $target -in @('-', '+') -or $target.StartsWith('-') -or $target.StartsWith('~') -or
        $target.IndexOfAny([char[]]@('*', '?', '[')) -ge 0) { return '' }
    [System.IO.Path]::GetFullPath($target.Replace('\', [System.IO.Path]::DirectorySeparatorChar), $Directory)
}

function Invoke-CommandGuardStatus {
    # Porcelain status, or $null when it cannot be determined. Never writes. Tracked files only,
    # or with $Paths also untracked and ignored files under those paths, separated by NUL.
    param([string]$Directory, [int]$TimeoutMilliseconds, [string[]]$Paths = @())
    $process = $null
    try {
        if (-not [System.IO.Directory]::Exists($Directory)) { return $null }
        # Resolved from PATH only, so a git.exe planted in the working directory is not started.
        $git = @(Get-Command git -CommandType Application -ErrorAction Stop)[0].Source
        $start = [System.Diagnostics.ProcessStartInfo]::new()
        $start.FileName = $git
        $arguments = @('--no-optional-locks', '-c', 'core.fsmonitor=false')
        $arguments += if ($Paths.Count -eq 0) { @('status', '--porcelain', '--untracked-files=no') }
        else { @('--literal-pathspecs', 'status', '--porcelain', '-z', '--untracked-files=all', '--ignored=matching', '--') + $Paths }
        foreach ($argument in $arguments) { $start.ArgumentList.Add($argument) }
        $start.WorkingDirectory = $Directory
        $start.UseShellExecute = $false
        $start.CreateNoWindow = $true
        $start.RedirectStandardInput = $true
        $start.RedirectStandardOutput = $true
        $start.RedirectStandardError = $true
        $clock = [System.Diagnostics.Stopwatch]::StartNew()
        $process = [System.Diagnostics.Process]::Start($start)
        $process.StandardInput.Close()
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $null = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit($TimeoutMilliseconds)) {
            $process.Kill($true)
            return $null
        }
        $left = [Math]::Max(0, $TimeoutMilliseconds - [int]$clock.ElapsedMilliseconds)
        if (-not $stdout.Wait($left) -or $process.ExitCode -ne 0) { return $null }
        $stdout.Result
    }
    catch { $null }
    finally { if ($null -ne $process) { $process.Dispose() } }
}

function Get-CommandGuardResult {
    param([string]$Outcome, [string]$CategoryKey = '')
    $decision = if ($Outcome -in @('FINDING', 'INCONCLUSIVE-recognized')) { 'deny' } else { 'none' }
    [pscustomobject]@{ Outcome = $Outcome; Decision = $decision; CategoryKey = $CategoryKey }
}

function Get-CommandGuardShellResult {
    param([string]$Source, [string]$Cwd, [hashtable]$State)
    $tokens = $null
    $errors = $null
    $cut = [Math]::Min($Source.Length, $script:CmdGuardTextLimit)
    $at = -1
    for ($n = 0; $n -le $script:CmdGuardSubexpressionLimit; $n++) {
        $at = $Source.IndexOf('$(', $at + 1, [System.StringComparison]::Ordinal)
        if ($at -lt 0) { break }
    }
    if ($at -ge 0) { $cut = [Math]::Min($cut, $at) }
    $oversized = $Source.Length -gt $cut
    $text = if ($oversized) { $Source.Substring(0, $cut) } else { $Source }
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($text, [ref]$tokens, [ref]$errors)
    # One walk, sorted by kind. A search per kind costs far more in a process that starts for every call.
    $found = [System.Collections.Generic.List[object]]::new()
    $assignments = [System.Collections.Generic.List[object]]::new()
    $writes = [System.Collections.Generic.List[object]]::new()
    foreach ($node in $ast.FindAll({ $true }, $true)) {
        if ($node -is [System.Management.Automation.Language.CommandAst]) { $found.Add($node) }
        elseif ($node -is [System.Management.Automation.Language.AssignmentStatementAst] -or
            $node -is [System.Management.Automation.Language.ForEachStatementAst]) { $assignments.Add($node) }
        elseif ($node -is [System.Management.Automation.Language.FileRedirectionAst] -or
            $node -is [System.Management.Automation.Language.InvokeMemberExpressionAst]) { $writes.Add($node) }
    }
    [object[]]$commands = $found.ToArray()
    $offsets = [int[]]::new($commands.Count)
    for ($i = 0; $i -lt $commands.Count; $i++) { $offsets[$i] = $commands[$i].Extent.StartOffset }
    [Array]::Sort($offsets, $commands)

    $directory = $Cwd
    # A Git environment override set in the same line points Git somewhere else.
    foreach ($assignment in $assignments) {
        if ($assignment -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $assignment.Left.Extent.Text.StartsWith('$env:GIT_', [System.StringComparison]::OrdinalIgnoreCase)) { $directory = '' }
    }
    $treeTouched = $false
    $checked = $false
    $context = $null
    # An error in one check or command must not stop the checks of the rest of the line.
    $checkFailed = $false
    if ($script:CmdGuardHasPathGuard) {
        $category = ''
        try {
            $context = Get-PathGuardContext -Assignments $assignments -Directory $directory -State $State
            if ($writes.Count -gt 0) { $category = Get-PathGuardExpressionCategory -Writes $writes -Context $context }
        }
        catch {
            if ($State.Recognized) { throw }
            $checkFailed = $true
        }
        if ($category) { return Get-CommandGuardResult 'FINDING' $category }
    }
    foreach ($command in $commands) {
        if ($State.Clock.ElapsedMilliseconds -ge $State.Deadline -and $State.Deadline -gt 0) {
            if ($State.Recognized) { return Get-CommandGuardResult 'INCONCLUSIVE-recognized' 'Unassessed' }
            return Get-CommandGuardResult 'INCONCLUSIVE-unrecognized'
        }
        $invocation = $null
        $finding = $null
        try {
            $invocation = Get-CommandGuardInvocation -Command $command
            if ($invocation.Name -in $script:CmdGuardDirectoryCommands) {
                $known = $directory
                $directory = ''
                $directory = Resolve-CommandGuardLocation -Invocation $invocation -Directory $known
                continue
            }
            $finding = Get-CommandGuardFinding -Invocation $invocation
        }
        catch {
            if ($State.Recognized) { throw }
            $checkFailed = $true
            continue
        }
        if ($null -ne $finding) {
            $State.Recognized = $true
            if ($oversized) { return Get-CommandGuardResult 'INCONCLUSIVE-recognized' 'Unassessed' }
            if (-not $finding.CheckTree) { return Get-CommandGuardResult 'FINDING' $finding.Category }
        }
        if ($null -ne $context) {
            $context.Directory = $directory
            $category = ''
            try { $category = Get-PathGuardCategory -Invocation $invocation -Context $context }
            catch {
                if ($State.Recognized) { throw }
                $checkFailed = $true
            }
            if ($category) { return Get-CommandGuardResult 'FINDING' $category }
        }
        if ($invocation.Name -ne 'git') { continue }
        $call = Get-CommandGuardGitCall -Tokens $invocation.Arguments
        if ($null -ne $finding) {
            $target = if ($call.DirectoryKnown -and -not $treeTouched) { $directory } else { '' }
            foreach ($part in $call.Directories) {
                if ($target) { $target = [System.IO.Path]::GetFullPath($part, $target) }
            }
            if (-not $target) { return Get-CommandGuardResult 'FINDING' $finding.Category }
            $budget = [Math]::Min($script:CmdGuardStatusTimeout, $State.Deadline - $State.Clock.ElapsedMilliseconds)
            if ($budget -le 0) { return Get-CommandGuardResult 'INCONCLUSIVE-recognized' 'Unassessed' }
            $status = Invoke-CommandGuardStatus -Directory $target -TimeoutMilliseconds $budget
            if ($null -eq $status -or $status.Trim()) { return Get-CommandGuardResult 'FINDING' $finding.Category }
            $checked = $true
        }
        if ($call.Subcommand -and $call.Subcommand -notin $script:CmdGuardReadOnlyGit) { $treeTouched = $true }
    }
    if ($checkFailed) { return Get-CommandGuardResult 'INCONCLUSIVE-unrecognized' }
    if ($checked) { return Get-CommandGuardResult 'CLEAN' }
    Get-CommandGuardResult 'SKIPPED'
}

function Get-CommandGuardDecision {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$EventText,
        [int]$DeadlineMilliseconds = $script:CmdGuardDefaultDeadline
    )
    $state = @{ Clock = [System.Diagnostics.Stopwatch]::StartNew(); Deadline = $DeadlineMilliseconds; Recognized = $false }
    try {
        if ($EventText.Length -gt $script:CmdGuardInputLimit) { return Get-CommandGuardResult 'INCONCLUSIVE-unrecognized' }
        $payload = ConvertFrom-Json -InputObject $EventText -AsHashtable -NoEnumerate -ErrorAction Stop
        if ($payload -isnot [System.Collections.IDictionary] -or $payload['toolName'] -isnot [string]) {
            return Get-CommandGuardResult 'INCONCLUSIVE-unrecognized'
        }
        $cwd = if ($payload['cwd'] -is [string] -and [System.IO.Path]::IsPathFullyQualified($payload['cwd'])) { $payload['cwd'] } else { '' }
        if ($payload['toolName'] -cin @('create', 'edit', 'apply_patch') -and $script:CmdGuardHasPathGuard) {
            $category = Get-PathGuardEditCategory -Payload $payload -Directory $cwd
            if ($category) { return Get-CommandGuardResult 'FINDING' $category }
            return Get-CommandGuardResult 'SKIPPED'
        }
        foreach ($tool in $script:CmdGuardToolCategory.Keys) {
            if ($payload['toolName'] -ceq $tool -or $payload['toolName'].EndsWith("-$tool", [System.StringComparison]::Ordinal) -or
                $payload['toolName'].EndsWith("_$tool", [System.StringComparison]::Ordinal)) {
                return Get-CommandGuardResult 'FINDING' $script:CmdGuardToolCategory[$tool]
            }
        }
        if ($payload['toolName'] -cne 'powershell') { return Get-CommandGuardResult 'SKIPPED' }
        $toolArgs = $payload['toolArgs']
        # Copilot's hook format also allows the arguments as JSON text.
        if ($toolArgs -is [string]) { $toolArgs = ConvertFrom-Json -InputObject $toolArgs -AsHashtable -NoEnumerate -ErrorAction Stop }
        if ($toolArgs -isnot [System.Collections.IDictionary] -or $toolArgs['command'] -isnot [string]) {
            return Get-CommandGuardResult 'INCONCLUSIVE-unrecognized'
        }
        Get-CommandGuardShellResult -Source $toolArgs['command'] -Cwd $cwd -State $state
    }
    catch {
        if ($state.Recognized) { return Get-CommandGuardResult 'INCONCLUSIVE-recognized' 'Unassessed' }
        Get-CommandGuardResult 'INCONCLUSIVE-unrecognized'
    }
}

function ConvertTo-CommandGuardOutput {
    param([Parameter(Mandatory)]$Result)
    if ($Result.Decision -ne 'deny') { return '{}' }
    $reason = "TAG command safety blocked a command that $($script:CmdGuardReason[$Result.CategoryKey]) Do not retry it another way. " +
        'Show the user the exact command and what would be lost so they can run it themselves.'
    [ordered]@{ permissionDecision = 'deny'; permissionDecisionReason = $reason } | ConvertTo-Json -Compress
}

if ($LibraryOnly) { return }

try { . (Join-Path $PSScriptRoot '..\the-agent-guild-observe\observe.ps1') } catch { $null = $_ }
function Send-TagObserve {
    param([string]$EventName, [string]$Outcome, [string]$Decision, [string]$Category)
    try {
        if (Get-Command Write-TagObserveEvent -ErrorAction Ignore) {
            Write-TagObserveEvent -Hook 'command-guard' -Event $EventName -Outcome $Outcome `
                -Decision $Decision -Category $Category -ElapsedMilliseconds $script:CmdGuardClock.ElapsedMilliseconds
        }
    }
    catch { $null = $_ }
}

$output = '{}'
$result = $null
try {
    [Console]::InputEncoding = [System.Text.UTF8Encoding]::new($false)
    [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
    $buffer = [char[]]::new(8192)
    $builder = [System.Text.StringBuilder]::new()
    while ($builder.Length -le $script:CmdGuardInputLimit) {
        $read = [Console]::In.Read($buffer, 0, [Math]::Min($buffer.Length, $script:CmdGuardInputLimit + 1 - $builder.Length))
        if ($read -eq 0) { break }
        $null = $builder.Append($buffer, 0, $read)
    }
    $remaining = [int]($script:CmdGuardDefaultDeadline - $script:CmdGuardClock.ElapsedMilliseconds)
    $result = Get-CommandGuardDecision -EventText $builder.ToString() -DeadlineMilliseconds $remaining
    $output = ConvertTo-CommandGuardOutput -Result $result
}
catch {
    $output = '{}'
}
[Console]::Out.WriteLine($output)
if ($null -ne $result) {
    Send-TagObserve -EventName 'safeguard.decision' -Outcome $result.Outcome `
        -Decision $result.Decision -Category $result.CategoryKey
}
else {
    Send-TagObserve -EventName 'hook.error' -Outcome 'failed' -Decision 'none'
}
exit 0
