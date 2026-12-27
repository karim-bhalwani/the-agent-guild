#Requires -Version 7.4
# safety.path-guard: library for command-guard.ps1. Finds commands that delete folders, groups of files, or
# database files that Git cannot restore (Delete), change TAG's own hooks, checks, privacy flag, or Evolve files (Tamper), or tear down cloud or
# cluster resources or erase a disk (Teardown). Reads file metadata and runs git status; never changes anything.
# Not a security boundary. Not covered: deletes of one file that is no database, nested pwsh, Invoke-Expression,
# Start-Process, scripts, other languages, short (8.3) names, and links that point into the profile.

# Stands for text only known at run time. Compare it ordinally: culture rules ignore this character.
$script:PathGuardUnknown = [string][char]0
$script:PathGuardValueLimit = 32
$script:PathGuardEntryLimit = 500
$script:PathGuardScanLimit = 5000
$script:PathGuardProfileRoot = [System.IO.Path]::GetDirectoryName([System.IO.Path]::GetDirectoryName($PSScriptRoot))
$script:PathGuardTempRoots = @([System.IO.Path]::GetTempPath())
$script:PathGuardWildcards = [char[]]@('*', '?', '[')
# Folders that a build or package tool creates again.
$script:PathGuardRegenerable = @(
    'node_modules', '.venv', 'venv', '__pycache__', 'obj', '.pytest_cache', '.ruff_cache', '.mypy_cache', '.tox', '.nox',
    '.gradle', '.next', '.nuxt', '.turbo', '.parcel-cache', '.nyc_output', 'htmlcov', 'testresults'
)
# These names can also hold real work, so they count only when Git ignores them.
$script:PathGuardIgnoredOutput = @('bin', 'build', 'dist', 'out', 'target', 'coverage', 'artifacts')
# Files that Git ignores with these endings are leftovers, not work.
$script:PathGuardDisposable = @('.pyc', '.pyo', '.log', '.tmp', '.cache')
# One such file is a whole database.
$script:PathGuardDatabases = @('.db', '.sqlite', '.sqlite3', '.mdf')
$script:PathGuardTestOutput = @('tmp', 'temp', 'test-results', 'test-output')
$script:PathGuardRemovers = @('remove-item', 'rm', 'ri', 'rd', 'del', 'erase', 'rmdir')
$script:PathGuardSources = @('get-childitem', 'gci', 'ls', 'dir', 'get-item', 'gi')
$script:PathGuardSwitches = @('recurse', 'force', 'whatif', 'confirm', 'verbose', 'debug', 'passthru', 'noclobber', 'nonewline', 'append',
    'asbytestream', 'container', 'directory', 'file', 'hidden', 'readonly', 'system', 'name', 'usetransaction', 'followsymlink')
$script:PathGuardTeardowns = @('terraform', 'tofu', 'terragrunt', 'pulumi', 'az', 'azd', 'kubectl')
# Azure resources that hold data or run a service. Small settings such as a firewall rule are left alone.
$script:PathGuardAzureDeletes = @(
    'group delete', 'resource delete', 'sql db delete', 'sql server delete', 'sql mi delete', 'storage account delete',
    'storage container delete', 'keyvault delete', 'keyvault purge', 'cosmosdb delete', 'postgres flexible-server delete',
    'mysql flexible-server delete', 'synapse workspace delete', 'aks delete', 'acr delete', 'vm delete', 'webapp delete', 'functionapp delete'
)
# Cmdlets that do the same, or erase a disk.
$script:PathGuardTeardownCmdlets = @(
    'remove-azresourcegroup', 'remove-azresource', 'remove-azsqldatabase', 'remove-azsqlserver', 'remove-azsqlinstance',
    'remove-azstorageaccount', 'remove-azstoragecontainer', 'remove-azkeyvault', 'remove-azcosmosdbaccount',
    'remove-azakscluster', 'remove-azcontainerregistry', 'remove-azvm', 'remove-azwebapp', 'remove-azfunctionapp',
    'format-volume', 'clear-disk', 'remove-partition'
)
# Which positional and named arguments of a writing command are the paths it changes.
$script:PathGuardWriters = @{
    'remove-item' = @{ Positions = @(0); Names = @('path', 'literalpath', 'pspath', 'lp'); Destroys = $true }
    'rename-item' = @{ Positions = @(0); Names = @('path', 'literalpath', 'pspath', 'lp'); Destroys = $true }
    'move-item' = @{ Positions = @(0, 1); Names = @('path', 'literalpath', 'pspath', 'lp', 'destination'); Destroys = $true }
    'copy-item' = @{ Positions = @(1); Names = @('destination') }
    'new-item' = @{ Positions = @(0); Names = @('path') }
    'set-content' = @{ Positions = @(0); Names = @('path', 'literalpath', 'pspath', 'lp') }
    'out-file' = @{ Positions = @(0); Names = @('filepath', 'path', 'literalpath', 'pspath', 'lp') }
    'set-acl' = @{ Positions = @(0); Names = @('path', 'literalpath', 'pspath', 'lp'); Destroys = $true }
    'invoke-webrequest' = @{ Positions = @(); Names = @('outfile') }
    'expand-archive' = @{ Positions = @(1); Names = @('destinationpath') }
    'native' = @{ Positions = 0..5; Names = @(); Destroys = $true }
    'robocopy' = @{ Positions = @(1); Names = @(); Destroys = $true }
}
$script:PathGuardAliases = @{
    'rm' = 'remove-item'; 'ri' = 'remove-item'; 'rd' = 'remove-item'; 'del' = 'remove-item'; 'erase' = 'remove-item'; 'rmdir' = 'remove-item'
    'ren' = 'rename-item'; 'rni' = 'rename-item'; 'mv' = 'move-item'; 'mi' = 'move-item'; 'move' = 'move-item'
    'cp' = 'copy-item'; 'cpi' = 'copy-item'; 'copy' = 'copy-item'; 'ni' = 'new-item'
    'sc' = 'set-content'; 'ac' = 'set-content'; 'add-content' = 'set-content'; 'clc' = 'set-content'; 'clear-content' = 'set-content'
    'set-item' = 'set-content'; 'si' = 'set-content'; 'clear-item' = 'set-content'; 'cli' = 'set-content'
    'set-itemproperty' = 'set-content'; 'sp' = 'set-content'
    'tee-object' = 'out-file'; 'tee' = 'out-file'; 'export-csv' = 'out-file'; 'epcsv' = 'out-file'; 'export-clixml' = 'out-file'
    'iwr' = 'invoke-webrequest'; 'invoke-restmethod' = 'invoke-webrequest'; 'irm' = 'invoke-webrequest'
    'icacls' = 'native'; 'attrib' = 'native'; 'takeown' = 'native'
}

function Join-PathGuardText {
    # Every combination of two lists of possible texts.
    param([AllowEmptyString()][string[]]$Left, [AllowEmptyString()][string[]]$Right, [string]$Separator = '')
    $joined = [System.Collections.Generic.List[string]]::new()
    foreach ($a in $Left) {
        foreach ($b in $Right) {
            if ($joined.Count -ge $script:PathGuardValueLimit) { return , @($script:PathGuardUnknown) }
            if ($Separator) { $joined.Add($a.TrimEnd('\', '/') + $Separator + $b.TrimStart('\', '/')) } else { $joined.Add($a + $b) }
        }
    }
    , $joined.ToArray()
}

function Get-PathGuardVariable {
    param([string]$Name, [hashtable]$Context, [int]$Depth)
    if ($Context.Variables.ContainsKey($Name)) {
        $source = $Context.Variables[$Name]
        if ($null -eq $source) { return , @($script:PathGuardUnknown) }
        return , (Get-PathGuardText -Ast $source -Context $Context -Depth ($Depth + 1))
    }
    if ($Name -eq 'HOME') { return , @($HOME) }
    if ($Name -eq 'PWD' -and $Context.Directory) { return , @($Context.Directory) }
    if ($Name.StartsWith('env:', [System.StringComparison]::OrdinalIgnoreCase)) {
        $value = [Environment]::GetEnvironmentVariable($Name.Substring(4))
        if ($value) { return , @($value) }
    }
    , @($script:PathGuardUnknown)
}

function Get-PathGuardText {
    # Possible texts of an expression. Parts only known at run time become the unknown marker.
    param($Ast, [hashtable]$Context, [int]$Depth = 0)
    $unknown = @($script:PathGuardUnknown)
    if ($null -eq $Ast -or $Depth -gt 8) { return , $unknown }
    $next = $Depth + 1
    switch ($Ast.GetType().Name) {
        'StringConstantExpressionAst' { return , @($Ast.Value) }
        'ConstantExpressionAst' { return , @("$($Ast.Value)") }
        'VariableExpressionAst' { return , (Get-PathGuardVariable -Name $Ast.VariablePath.UserPath -Context $Context -Depth $next) }
        'ExpandableStringExpressionAst' {
            $text = $Ast.Extent.Text
            if ($text.StartsWith('@')) { return , $unknown }
            $quoted = [int]$text.StartsWith('"')
            $position = $Ast.Extent.StartOffset + $quoted
            $end = $Ast.Extent.EndOffset - $quoted
            $values = @('')
            foreach ($nested in $Ast.NestedExpressions) {
                $literal = $text.Substring($position - $Ast.Extent.StartOffset, $nested.Extent.StartOffset - $position)
                $values = Join-PathGuardText -Left $values -Right @($literal)
                $values = Join-PathGuardText -Left $values -Right (Get-PathGuardText -Ast $nested -Context $Context -Depth $next)
                $position = $nested.Extent.EndOffset
            }
            return , (Join-PathGuardText -Left $values -Right @($text.Substring($position - $Ast.Extent.StartOffset, $end - $position)))
        }
        { $_ -in 'ParenExpressionAst', 'CommandExpressionAst' } {
            $inner = if ($Ast -is [System.Management.Automation.Language.CommandExpressionAst]) { $Ast.Expression } else { $Ast.Pipeline }
            return , (Get-PathGuardText -Ast $inner -Context $Context -Depth $next)
        }
        { $_ -in 'SubExpressionAst', 'ArrayExpressionAst' } {
            if ($Ast.SubExpression.Statements.Count -ne 1) { return , $unknown }
            return , (Get-PathGuardText -Ast $Ast.SubExpression.Statements[0] -Context $Context -Depth $next)
        }
        'PipelineAst' {
            if ($Ast.PipelineElements.Count -ne 1) { return , $unknown }
            return , (Get-PathGuardText -Ast $Ast.PipelineElements[0] -Context $Context -Depth $next)
        }
        'ArrayLiteralAst' {
            $all = [System.Collections.Generic.List[string]]::new()
            foreach ($item in $Ast.Elements) { $all.AddRange([string[]](Get-PathGuardText -Ast $item -Context $Context -Depth $next)) }
            if ($all.Count -gt $script:PathGuardValueLimit) { return , $unknown }
            return , $all.ToArray()
        }
        'BinaryExpressionAst' {
            $left = Get-PathGuardText -Ast $Ast.Left -Context $Context -Depth $next
            $right = Get-PathGuardText -Ast $Ast.Right -Context $Context -Depth $next
            if ($Ast.Operator -eq 'Plus') { return , (Join-PathGuardText -Left $left -Right $right) }
            if ($Ast.Operator -eq 'QuestionQuestion') {
                $known = @($left + $right | Where-Object { -not $_.Equals($script:PathGuardUnknown) } | Select-Object -Unique)
                if ($known.Count -gt 0) { return , $known }
            }
        }
        'InvokeMemberExpressionAst' {
            if ($Ast.Expression -is [System.Management.Automation.Language.TypeExpressionAst] -and
                $Ast.Expression.TypeName.Name -in @('System.IO.Path', 'IO.Path')) {
                if ("$($Ast.Member)" -eq 'GetTempPath') { return , @($script:PathGuardTempRoots[0]) }
                if ("$($Ast.Member)" -eq 'Combine' -and $Ast.Arguments) {
                    $values = Get-PathGuardText -Ast $Ast.Arguments[0] -Context $Context -Depth $next
                    foreach ($part in @($Ast.Arguments | Select-Object -Skip 1)) {
                        $values = Join-PathGuardText -Left $values -Right (Get-PathGuardText -Ast $part -Context $Context -Depth $next) -Separator '/'
                    }
                    return , $values
                }
            }
        }
        'CommandAst' {
            $name = "$($Ast.GetCommandName())"
            if ($name -in @('Get-Location', 'pwd', 'gl') -and $Context.Directory) { return , @($Context.Directory) }
            if ($name -in @('Join-Path', 'Resolve-Path', 'Convert-Path', 'Get-Item')) {
                $call = Read-PathGuardArgument -Command $Ast -Context $Context -Depth $next
                $parts = @(foreach ($key in 'path', 'literalpath', 'childpath', 'additionalchildpath') {
                        if ($call.Named.ContainsKey($key)) { , $call.Named[$key] }
                    }) + @($call.Positional)
                if ($parts.Count -eq 0 -or ($name -ne 'Join-Path' -and $parts.Count -ne 1)) { return , $unknown }
                $values = $parts[0]
                foreach ($part in @($parts | Select-Object -Skip 1)) { $values = Join-PathGuardText -Left $values -Right $part -Separator '/' }
                return , $values
            }
        }
    }
    , $unknown
}

function Read-PathGuardArgument {
    # Splits one command into switches, named values and positional values.
    param($Command, [hashtable]$Context, [int]$Depth = 0)
    $result = @{ Switches = [System.Collections.Generic.List[string]]::new(); Named = @{}; Positional = [System.Collections.Generic.List[object]]::new() }
    $elements = $Command.CommandElements
    for ($i = 1; $i -lt $elements.Count; $i++) {
        $element = $elements[$i]
        if ($element -isnot [System.Management.Automation.Language.CommandParameterAst]) {
            $result.Positional.Add((Get-PathGuardText -Ast $element -Context $Context -Depth $Depth))
            continue
        }
        $name = $element.ParameterName.ToLowerInvariant()
        if ($null -ne $element.Argument) {
            if ($element.Argument.Extent.Text -eq '$false') { continue }
            if ($element.Argument.Extent.Text -eq '$true') { $result.Switches.Add($name); continue }
            $result.Named[$name] = Get-PathGuardText -Ast $element.Argument -Context $Context -Depth $Depth
            continue
        }
        $isSwitch = $name -in @('rf', 'fr', 'wi', 'cf') -or @($script:PathGuardSwitches | Where-Object { $_.StartsWith($name, [System.StringComparison]::Ordinal) }).Count -gt 0
        $hasValue = $i + 1 -lt $elements.Count -and $elements[$i + 1] -isnot [System.Management.Automation.Language.CommandParameterAst]
        # -Name takes a value for New-Item, but is a switch for Get-ChildItem.
        if ($name -eq 'name' -and "$($Command.GetCommandName())" -in @('new-item', 'ni')) { $isSwitch = $false }
        if ($isSwitch -or -not $hasValue) { $result.Switches.Add($name); continue }
        $i++
        $result.Named[$name] = Get-PathGuardText -Ast $elements[$i] -Context $Context -Depth $Depth
    }
    $result
}

function Get-PathGuardNamed {
    # Values of the named parameters that $Names allows, including abbreviations of three letters or more.
    param([hashtable]$Call, [string[]]$Names)
    foreach ($key in $Call.Named.Keys) {
        $match = $key -in $Names -or ($key.Length -ge 3 -and @($Names | Where-Object { $_.StartsWith($key, [System.StringComparison]::Ordinal) }).Count -gt 0)
        if ($match) { $Call.Named[$key] }
    }
}

function Resolve-PathGuardPath {
    # Kind: path, unknown, provider. For a path, Full is the fixed part and Pattern the rest, if any.
    param([AllowEmptyString()][string]$Text, [string]$Directory)
    $separator = [System.IO.Path]::DirectorySeparatorChar
    $value = $Text.Trim()
    $marker = $value.IndexOf('::', [System.StringComparison]::Ordinal)
    if ($marker -gt 0) {
        if (-not $value.Substring(0, $marker).EndsWith('FileSystem', [System.StringComparison]::OrdinalIgnoreCase)) { return @{ Kind = 'provider'; Drive = 'other' } }
        $value = $value.Substring($marker + 2)
    }
    $value = $value.Replace('\', $separator).Replace('/', $separator)
    $colon = $value.IndexOf(':')
    if ($colon -gt 1 -and $value.IndexOf($separator) -notin 0..$colon) {
        $drive = $value.Substring(0, $colon).ToLowerInvariant()
        if ($drive -ne 'temp') { return @{ Kind = 'provider'; Drive = $drive } }
        $value = $script:PathGuardTempRoots[0].TrimEnd($separator) + $separator + $value.Substring($colon + 1).TrimStart($separator)
    }
    if ($value -eq '~' -or $value.StartsWith("~$separator")) { $value = $HOME + $value.Substring(1) }
    if ($value.StartsWith($script:PathGuardUnknown, [System.StringComparison]::Ordinal)) { return @{ Kind = 'unknown'; Text = $value } }
    if (-not [System.IO.Path]::IsPathFullyQualified($value) -and -not $Directory) {
        return @{ Kind = 'unknown'; Text = $script:PathGuardUnknown + $separator + $value }
    }
    $pattern = ''
    $cut = $value.IndexOfAny([char[]]($script:PathGuardWildcards + [char]0))
    if ($cut -ge 0) {
        $start = $value.LastIndexOf($separator, $cut) + 1
        $pattern = $value.Substring($start)
        $value = if ($start -gt 1) { $value.Substring(0, $start) } elseif ($start -eq 1) { "$separator" } else { '.' }
    }
    if (-not $value) { return @{ Kind = 'unknown'; Text = $script:PathGuardUnknown } }
    $base = if ($Directory) { $Directory } else { [string][System.IO.Path]::GetPathRoot($value) }
    $full = [System.IO.Path]::GetFullPath($value, $base)
    @{ Kind = 'path'; Full = [System.IO.Path]::TrimEndingDirectorySeparator($full); Pattern = $pattern }
}

function Test-PathGuardInside {
    # True when $Path is $Root or lies under it.
    param([string]$Path, [string]$Root)
    $separator = [System.IO.Path]::DirectorySeparatorChar
    $base = $Root.TrimEnd($separator)
    $Path.TrimEnd($separator).Equals($base, [System.StringComparison]::OrdinalIgnoreCase) -or
        $Path.StartsWith($base + $separator, [System.StringComparison]::OrdinalIgnoreCase)
}

function Test-PathGuardProtected {
    # True when changing $Path changes TAG's hooks, stop-gate settings, install record, privacy flag, or Evolve files.
    param([hashtable]$Path, [bool]$Destroys)
    $hooks = [System.IO.Path]::Combine($script:PathGuardProfileRoot, 'hooks')
    $files = @(
        [System.IO.Path]::Combine($script:PathGuardProfileRoot, 'tag', 'gates.json')
        [System.IO.Path]::Combine($script:PathGuardProfileRoot, 'tag', 'install-manifest.json')
        [System.IO.Path]::Combine($script:PathGuardProfileRoot, 'tag-data-privacy', 'block-mssql-tool')
        # A folder: the switch, the project names, the records, and the user's decisions.
        [System.IO.Path]::Combine($script:PathGuardProfileRoot, 'tag', 'evolve')
    )
    if ($Path.Kind -eq 'unknown') {
        $text = $Path.Text.Replace('\', '/').ToLowerInvariant()
        foreach ($part in '/hooks/the-agent-guild-', '/tag/gates.json', '/tag/install-manifest.json', '/tag-data-privacy/block-mssql-tool') {
            if ($text.Contains($part)) { return $true }
        }
        return "$text/".Contains('/tag/evolve/')
    }
    if ($Path.Kind -ne 'path') { return $false }
    if (Test-PathGuardInside -Path $Path.Full -Root $hooks) { return $true }
    foreach ($file in $files) {
        if (Test-PathGuardInside -Path $Path.Full -Root $file) { return $true }
        if ($Path.Pattern) {
            $first = $Path.Pattern.Split([System.IO.Path]::DirectorySeparatorChar)[0]
            if ($first.Contains($script:PathGuardUnknown)) { continue }
            if ((Test-PathGuardInside -Path $file -Root $Path.Full)) {
                $rest = $file.Substring($Path.Full.Length).TrimStart([System.IO.Path]::DirectorySeparatorChar)
                if ($rest.Split([System.IO.Path]::DirectorySeparatorChar)[0] -like $first) { return $true }
            }
        }
    }
    # Removing, moving or locking a parent folder takes the protected files with it.
    if ($Destroys -and -not $Path.Pattern) {
        foreach ($file in @($hooks) + $files) { if (Test-PathGuardInside -Path $file -Root $Path.Full) { return $true } }
    }
    $false
}

function Test-PathGuardPiece {
    param([string]$RelativePath, [string[]]$Names)
    @($RelativePath.Split([char[]]@('/', '\')) | Where-Object { $_ -in $Names }).Count -gt 0
}

function Test-PathGuardLike {
    # True when $Name matches one of the wildcard patterns, or there are none.
    param([string]$Name, [string[]]$Patterns)
    if ($Patterns.Count -eq 0) { return $true }
    foreach ($pattern in $Patterns) { if ($Name -like $pattern) { return $true } }
    $false
}

function Test-PathGuardHoldsMatch {
    # True when a folder holds a file that matches, or has too many entries to look through.
    param([string]$Folder, [string[]]$Patterns, [hashtable]$State)
    $seen = 0
    try {
        foreach ($file in [System.IO.Directory]::EnumerateFiles($Folder, '*', [System.IO.SearchOption]::AllDirectories)) {
            $seen++
            if ($seen -gt $script:PathGuardScanLimit -or $State.Clock.ElapsedMilliseconds -ge $State.Deadline) { return $true }
            $name = [System.IO.Path]::GetFileName($file)
            if ([System.IO.Path]::GetExtension($name) -notin $script:PathGuardDisposable -and (Test-PathGuardLike -Name $name -Patterns $Patterns)) { return $true }
        }
    }
    catch { return $true }
    $false
}

function Get-PathGuardRepository {
    # The folder that holds .git, at or above $Directory, or ''.
    param([string]$Directory)
    for ($folder = $Directory; $folder; $folder = [System.IO.Path]::GetDirectoryName($folder)) {
        $git = [System.IO.Path]::Combine($folder, '.git')
        if ([System.IO.Directory]::Exists($git) -or [System.IO.File]::Exists($git)) { return $folder }
    }
    ''
}

function Test-PathGuardRestorable {
    # True when Git can restore everything under $Paths, or a tool creates it again. Patterns limits that to
    # files with a matching name, and with Pieces also to everything in folders with a matching name.
    param([string[]]$Paths, [string]$Directory, [hashtable]$State, [string[]]$OnlyNames = @(), [string[]]$Patterns = @(), [bool]$Pieces)
    $budget = [int][Math]::Min($script:CmdGuardStatusTimeout, $State.Deadline - $State.Clock.ElapsedMilliseconds)
    if ($budget -le 0) { throw [System.TimeoutException]::new() }
    $status = Invoke-CommandGuardStatus -Directory $Directory -TimeoutMilliseconds $budget -Paths $Paths
    if ($null -eq $status) {
        # No repository, or a path outside it: only empty folders have nothing to lose.
        foreach ($path in $Paths) {
            if ([System.IO.File]::Exists($path)) { return $false }
            if ($Patterns.Count -gt 0 -and -not $Pieces) {
                if (Test-PathGuardHoldsMatch -Folder $path -Patterns $Patterns -State $State) { return $false }
                continue
            }
            try {
                foreach ($file in [System.IO.Directory]::EnumerateFiles($path, '*', [System.IO.SearchOption]::AllDirectories)) { return $false }
            }
            catch { return $false }
        }
        return $true
    }
    $regenerable = $script:PathGuardRegenerable + $script:PathGuardIgnoredOutput
    $skipNext = $false
    foreach ($entry in $status.Split([char]0, [System.StringSplitOptions]::RemoveEmptyEntries)) {
        if ($skipNext) { $skipNext = $false; continue }
        if ($entry.Length -lt 4) { continue }
        $code = $entry.Substring(0, 2)
        $path = $entry.Substring(3)
        if ($code[0] -in @('R', 'C')) { $skipNext = $true }
        if ($OnlyNames.Count -gt 0 -and -not (Test-PathGuardPiece -RelativePath $path -Names $OnlyNames)) { continue }
        if ($code.Trim() -eq 'D') { continue }
        if ($code -eq '!!' -and (Test-PathGuardPiece -RelativePath $path -Names $regenerable)) { continue }
        if ($code -eq '!!' -and [System.IO.Path]::GetExtension($path) -in $script:PathGuardDisposable) { continue }
        if ($Patterns.Count -gt 0) {
            $names = $path.TrimEnd('/').Split('/')
            if ($Pieces) { if (@($names | Where-Object { Test-PathGuardLike -Name $_ -Patterns $Patterns }).Count -eq 0) { continue } }
            elseif ($path.EndsWith('/')) {
                # Git reports an ignored folder or another repository as one entry.
                $repository = Get-PathGuardRepository -Directory $Directory
                $folder = [System.IO.Path]::Combine($repository, $path)
                if ($repository -and -not (Test-PathGuardHoldsMatch -Folder $folder -Patterns $Patterns -State $State)) { continue }
            }
            elseif (-not (Test-PathGuardLike -Name $names[-1] -Patterns $Patterns)) { continue }
        }
        return $false
    }
    $true
}

function Test-PathGuardDelete {
    # True when a recursive delete of $Texts could lose something for good.
    param([AllowEmptyString()][string[]]$Texts, [hashtable]$Context, [bool]$Literal, [string[]]$OnlyNames = @(), [bool]$Children)
    $directory = $Context.Directory
    $separator = [System.IO.Path]::DirectorySeparatorChar
    $check = [System.Collections.Generic.List[string]]::new()
    foreach ($text in $Texts) {
        $path = Resolve-PathGuardPath -Text $text -Directory $directory
        if ($path.Kind -eq 'provider') {
            if ($path.Drive -in @('env', 'function', 'variable', 'alias')) { continue }
            return $true
        }
        if ($path.Kind -eq 'unknown') { return $true }
        if ($Literal -and $path.Pattern -and -not $path.Pattern.Contains($script:PathGuardUnknown)) {
            $path.Full = Join-Path $path.Full $path.Pattern
            $path.Pattern = ''
        }
        $candidates = @($path.Full)
        $inside = $Children -or [bool]$path.Pattern
        if ($path.Pattern -and -not $path.Pattern.Contains($script:PathGuardUnknown) -and -not $path.Pattern.Contains($separator) -and
            [System.IO.Directory]::Exists($path.Full)) {
            $candidates = @([System.IO.Directory]::EnumerateFileSystemEntries($path.Full) |
                    Select-Object -First ($script:PathGuardEntryLimit + 1) |
                    Where-Object { [System.IO.Path]::GetFileName($_) -like $path.Pattern })
            if ($candidates.Count -gt $script:PathGuardEntryLimit) { return $true }
            $inside = $false
        }
        foreach ($candidate in $candidates) {
            if ($candidate.Equals([System.IO.Path]::GetPathRoot($candidate))) { return $true }
            $isFolder = [System.IO.Directory]::Exists($candidate)
            if (-not $isFolder -and -not [System.IO.File]::Exists($candidate)) { continue }
            $inWorkspace = $directory -and (Test-PathGuardInside -Path $candidate -Root $directory)
            if (-not $inWorkspace) {
                $temp = @($script:PathGuardTempRoots | Where-Object { Test-PathGuardInside -Path $candidate -Root $_ })
                $isTempRoot = @($temp | Where-Object { Test-PathGuardInside -Path $_ -Root $candidate }).Count -gt 0
                $holdsWorkspace = $directory -and (Test-PathGuardInside -Path $directory -Root $candidate)
                if ($temp.Count -gt 0 -and -not $holdsWorkspace -and ($inside -or -not $isTempRoot)) { continue }
            }
            # The working folder, one of its parents, or a repository's history.
            if ($directory -and $OnlyNames.Count -eq 0 -and (Test-PathGuardInside -Path $directory -Root $candidate)) { return $true }
            if ($candidate.Split($separator) -contains '.git') { return $true }
            if ($isFolder -and $OnlyNames.Count -eq 0 -and
                ([System.IO.Directory]::Exists((Join-Path $candidate '.git')) -or [System.IO.File]::Exists((Join-Path $candidate '.git')))) { return $true }
            if ($inWorkspace) {
                # A link on the way leads somewhere the check below would not look.
                for ($parent = Split-Path $candidate -Parent; $parent -and $parent.Length -gt $directory.Length; $parent = Split-Path $parent -Parent) {
                    if ([System.IO.File]::GetAttributes($parent).HasFlag([System.IO.FileAttributes]::ReparsePoint)) { return $true }
                }
                if ([System.IO.Path]::GetFileName($candidate) -in $script:PathGuardRegenerable) { continue }
            }
            $check.Add($candidate)
        }
    }
    if ($check.Count -eq 0) { return $false }
    $root = if ($directory) { $directory } else { Split-Path $check[0] -Parent }
    -not (Test-PathGuardRestorable -Paths $check.ToArray() -Directory $root -State $Context.State -OnlyNames $OnlyNames)
}

function Test-PathGuardDisposableFolder {
    # True for a folder that a tool creates again, or one in a temp folder that does not hold the workspace.
    param([string]$Path, [string]$Directory)
    if ($Directory -and (Test-PathGuardInside -Path $Path -Root $Directory)) {
        return Test-PathGuardPiece -RelativePath $Path.Substring($Directory.TrimEnd([System.IO.Path]::DirectorySeparatorChar).Length) -Names $script:PathGuardRegenerable
    }
    if ($Directory -and (Test-PathGuardInside -Path $Directory -Root $Path)) { return $false }
    @($script:PathGuardTempRoots | Where-Object { Test-PathGuardInside -Path $Path -Root $_ }).Count -gt 0
}

function Test-PathGuardBulk {
    # True when deleting a group of files could lose something for good. Listing: Texts (folders or wildcard
    # paths), Patterns (names, none means all), Recurse, and Pieces (matching folders go with their contents).
    param([hashtable]$Listing, [hashtable]$Context)
    $directory = $Context.Directory
    $separator = [System.IO.Path]::DirectorySeparatorChar
    foreach ($text in $Listing.Texts) {
        $path = Resolve-PathGuardPath -Text $text -Directory $directory
        if ($path.Kind -eq 'provider') { continue }
        # An unknown folder is only a clear risk when everything below it goes too.
        if ($path.Kind -eq 'unknown') { if ($Listing.Recurse) { return $true }; continue }
        $patterns = @($Listing.Patterns)
        $recurse = $Listing.Recurse
        if ($path.Pattern) {
            $parts = $path.Pattern.Split($separator)
            if ($parts.Count -gt 1) { $recurse = $true }
            if ($patterns.Count -eq 0 -and -not $parts[-1].Contains($script:PathGuardUnknown) -and $parts[-1] -notin @('*', '*.*')) { $patterns = @($parts[-1]) }
        }
        if ($patterns.Count -gt 0 -and @($patterns | Where-Object { $_.Contains($script:PathGuardUnknown) }).Count -gt 0) { $patterns = @() }
        if (-not [System.IO.Directory]::Exists($path.Full) -or (Test-PathGuardDisposableFolder -Path $path.Full -Directory $directory)) { continue }
        if ($path.Full.Split($separator) -contains '.git') { return $true }
        $Context.State.Recognized = $true
        $check = @($path.Full)
        if (-not $recurse) {
            $check = @([System.IO.Directory]::EnumerateFiles($path.Full) | Select-Object -First ($script:PathGuardEntryLimit + 1) |
                    Where-Object { Test-PathGuardLike -Name ([System.IO.Path]::GetFileName($_)) -Patterns $patterns })
            if ($check.Count -eq 0) { continue }
            # Too many names for one Git call: ask about the folder instead.
            if ($check.Count -gt $script:PathGuardEntryLimit) { $check = @($path.Full) } else { $patterns = @() }
        }
        $root = if ($directory) { $directory } else { $path.Full }
        if (-not (Test-PathGuardRestorable -Paths $check -Directory $root -State $Context.State -Patterns $patterns -Pieces $Listing.Pieces)) { return $true }
    }
    $false
}

function Test-PathGuardDatabaseFile {
    # True when one of these files is a database that Git cannot restore. Files in temp or test-output folders do not count.
    param([AllowEmptyString()][string[]]$Texts, [hashtable]$Context)
    foreach ($text in $Texts) {
        $path = Resolve-PathGuardPath -Text $text -Directory $Context.Directory
        if ($path.Kind -ne 'path' -or $path.Pattern -or [System.IO.Path]::GetExtension($path.Full) -notin $script:PathGuardDatabases -or
            -not [System.IO.File]::Exists($path.Full)) { continue }
        $folder = [System.IO.Path]::GetDirectoryName($path.Full)
        if (Test-PathGuardDisposableFolder -Path $folder -Directory $Context.Directory) { continue }
        if ($Context.Directory -and (Test-PathGuardInside -Path $folder -Root $Context.Directory) -and
            (Test-PathGuardPiece -RelativePath $folder.Substring($Context.Directory.TrimEnd('\', '/').Length) -Names $script:PathGuardTestOutput)) { continue }
        $Context.State.Recognized = $true
        $root = if ($Context.Directory) { $Context.Directory } else { $folder }
        if (-not (Test-PathGuardRestorable -Paths @($path.Full) -Directory $root -State $Context.State)) { return $true }
    }
    $false
}

function Get-PathGuardNameFilter {
    # Name patterns of a simple Where-Object, such as Name -like '*.bak' or { $_.Extension -eq '.bak' }, or nothing.
    param($Command, [hashtable]$Context)
    $elements = $Command.CommandElements
    $property = ''
    $operator = ''
    $value = $null
    if ($elements.Count -eq 4 -and $elements[2] -is [System.Management.Automation.Language.CommandParameterAst]) {
        $property = $elements[1].Extent.Text
        $operator = $elements[2].ParameterName
        $value = $elements[3]
    }
    elseif ($elements.Count -eq 2 -and $elements[1] -is [System.Management.Automation.Language.ScriptBlockExpressionAst] -and
        $elements[1].ScriptBlock.EndBlock.Statements.Count -eq 1) {
        $statement = $elements[1].ScriptBlock.EndBlock.Statements[0]
        $test = if ($statement -is [System.Management.Automation.Language.PipelineAst]) { $statement.GetPureExpression() } else { $null }
        if ($test -is [System.Management.Automation.Language.BinaryExpressionAst] -and
            $test.Left -is [System.Management.Automation.Language.MemberExpressionAst] -and $test.Left.Expression.Extent.Text -in @('$_', '$PSItem')) {
            $property = "$($test.Left.Member)"
            $operator = @{ Ieq = 'eq'; Ceq = 'eq'; Ilike = 'like'; Clike = 'like' }["$($test.Operator)"]
            $value = $test.Right
        }
    }
    if ($property -notin @('Name', 'Extension') -or $operator -notin @('eq', 'like')) { return }
    $prefix = if ($property -eq 'Extension') { '*' } else { '' }
    foreach ($text in Get-PathGuardText -Ast $value -Context $Context) { $prefix + $text }
}

function Get-PathGuardListing {
    # What a Get-ChildItem behind an expression lists: @{ Texts; Patterns; Recurse; Pieces }, or $null.
    # Follows variables, foreach, and $_ inside ForEach-Object. Stop is the pipeline element that uses the list.
    param($Ast, [hashtable]$Context, [int]$Stop = -1, [int]$Depth = 0)
    if ($null -eq $Ast -or $Depth -gt 8) { return $null }
    $next = $Depth + 1
    if ($Ast -is [System.Management.Automation.Language.PipelineAst]) {
        $elements = $Ast.PipelineElements
        if ($Stop -lt 0) { $Stop = $elements.Count }
        $first = $elements[0]
        $listing = $null
        if ($first -is [System.Management.Automation.Language.CommandExpressionAst]) {
            $listing = Get-PathGuardListing -Ast $first.Expression -Context $Context -Depth $next
        }
        else {
            $name = "$($first.GetCommandName())"
            if ($name -notin $script:PathGuardSources) { return $null }
            $call = Read-PathGuardArgument -Command $first -Context $Context
            $texts = @(Get-PathGuardNamed -Call $call -Names @('path', 'literalpath') | ForEach-Object { $_ })
            if ($texts.Count -eq 0 -and $call.Positional.Count -gt 0) { $texts = @($call.Positional[0]) }
            $wildcards = @($texts | Where-Object { $_.IndexOfAny($script:PathGuardWildcards) -ge 0 })
            if ($name -in @('get-item', 'gi')) { if ($wildcards.Count -eq 0) { return $null }; $texts = $wildcards }
            if ($texts.Count -eq 0) { $texts = @('.') }
            $listing = @{
                Texts    = $texts
                Patterns = @(Get-PathGuardNamed -Call $call -Names @('include', 'filter') | ForEach-Object { $_ })
                Recurse  = @($call.Switches | Where-Object { $_ -eq 's' -or 'recurse'.StartsWith($_, [System.StringComparison]::Ordinal) }).Count -gt 0 -or
                    @(Get-PathGuardNamed -Call $call -Names @('depth')).Count -gt 0
                Pieces   = $false
                Folders  = @($call.Switches | Where-Object { $_ -eq 'ad' -or ($_.Length -ge 2 -and 'directory'.StartsWith($_, [System.StringComparison]::Ordinal)) }).Count -gt 0
            }
        }
        if ($null -eq $listing) { return $null }
        for ($i = 1; $i -lt $Stop; $i++) {
            if ($elements[$i] -is [System.Management.Automation.Language.CommandAst] -and "$($elements[$i].GetCommandName())" -in @('where-object', 'where', '?')) {
                $names = @(Get-PathGuardNameFilter -Command $elements[$i] -Context $Context)
                if ($names.Count -gt 0) { $listing = $listing.Clone(); $listing.Patterns = $names }
            }
        }
        return $listing
    }
    switch ($Ast.GetType().Name) {
        'CommandExpressionAst' { return Get-PathGuardListing -Ast $Ast.Expression -Context $Context -Depth $next }
        'ParenExpressionAst' { return Get-PathGuardListing -Ast $Ast.Pipeline -Context $Context -Depth $next }
        'MemberExpressionAst' {
            if ("$($Ast.Member)" -in @('FullName', 'PSPath')) { return Get-PathGuardListing -Ast $Ast.Expression -Context $Context -Depth $next }
        }
        { $_ -in 'SubExpressionAst', 'ArrayExpressionAst' } {
            if ($Ast.SubExpression.Statements.Count -eq 1) { return Get-PathGuardListing -Ast $Ast.SubExpression.Statements[0] -Context $Context -Depth $next }
        }
        'VariableExpressionAst' {
            $name = $Ast.VariablePath.UserPath
            if ($name -notin @('_', 'PSItem')) {
                if (-not $Context.Variables.ContainsKey($name)) { return $null }
                return Get-PathGuardListing -Ast $Context.Variables[$name] -Context $Context -Depth $next
            }
            for ($node = $Ast.Parent; $null -ne $node; $node = $node.Parent) {
                if ($node -isnot [System.Management.Automation.Language.ScriptBlockExpressionAst] -or
                    $node.Parent -isnot [System.Management.Automation.Language.CommandAst] -or
                    "$($node.Parent.GetCommandName())" -notin @('foreach-object', 'foreach', '%')) { continue }
                $pipeline = $node.Parent.Parent
                if ($pipeline -isnot [System.Management.Automation.Language.PipelineAst]) { return $null }
                $index = $pipeline.PipelineElements.IndexOf($node.Parent)
                if ($index -lt 1) { return $null }
                return Get-PathGuardListing -Ast $pipeline -Context $Context -Stop $index -Depth $next
            }
        }
    }
    $null
}

function Get-PathGuardInput {
    # The listing that a pipeline sends to this command, or $null.
    param($Command, [hashtable]$Context)
    $pipeline = $Command.Parent
    if ($pipeline -isnot [System.Management.Automation.Language.PipelineAst]) { return $null }
    $index = $pipeline.PipelineElements.IndexOf($Command)
    if ($index -lt 1) { return $null }
    Get-PathGuardListing -Ast $pipeline -Context $Context -Stop $index
}

function Test-PathGuardFileDelete {
    # A delete without -Recurse. True when it takes a group of files, or a database, that Git cannot restore.
    param($Command, [AllowEmptyString()][string[]]$Texts, [bool]$Literal, [hashtable]$Context)
    if (-not $Literal) {
        foreach ($text in $Texts) {
            if ($text.IndexOfAny($script:PathGuardWildcards) -lt 0) { continue }
            if (Test-PathGuardBulk -Listing @{ Texts = @($text); Patterns = @(); Recurse = $false; Pieces = $false } -Context $Context) { return $true }
        }
    }
    if ($Texts.Count -gt 0 -and (Test-PathGuardDatabaseFile -Texts $Texts -Context $Context)) { return $true }
    $listings = @(Get-PathGuardInput -Command $Command -Context $Context) + @(
        foreach ($element in @($Command.CommandElements | Select-Object -Skip 1)) { Get-PathGuardListing -Ast $element -Context $Context })
    foreach ($listing in $listings) {
        # Without -Recurse, a folder with files in it stays.
        if ($null -ne $listing -and -not $listing.Folders -and (Test-PathGuardBulk -Listing $listing -Context $Context)) { return $true }
    }
    $false
}

function Test-PathGuardProfileSwitch {
    # True when a command makes later sessions use another profile, one without TAG. $env:COPILOT_HOME lasts for one session.
    param([string]$Name, [AllowEmptyCollection()][object[]]$Tokens = @())
    if ($Tokens -notcontains 'COPILOT_HOME') { return $false }
    if ($Name -eq 'setx') { return $true }
    $registry = @($Tokens | Where-Object { $_ -and $_.TrimEnd('\', '/') -like '*[\/]Environment' }).Count -gt 0
    if ($Name -eq 'reg') { return $registry -and $Tokens[0] -in @('add', 'delete') }
    $registry -and $Name -in @('set-itemproperty', 'sp', 'new-itemproperty', 'remove-itemproperty', 'rp', 'clear-itemproperty', 'clp', 'rename-itemproperty', 'rnp')
}

function Get-PathGuardSource {
    # Paths and name filters of 'Get-ChildItem ... |' in front of a command, or $null.
    param($Command, [hashtable]$Context)
    $pipeline = $Command.Parent
    if ($pipeline -isnot [System.Management.Automation.Language.PipelineAst]) { return $null }
    $index = $pipeline.PipelineElements.IndexOf($Command)
    if ($index -lt 1) { return $null }
    $first = $pipeline.PipelineElements[0]
    if ($first -is [System.Management.Automation.Language.CommandExpressionAst]) {
        return @{ Texts = (Get-PathGuardText -Ast $first -Context $Context); Names = @(); Children = $false; Literal = $false; Listing = $null }
    }
    if ("$($first.GetCommandName())" -notin $script:PathGuardSources) {
        return @{ Texts = @($script:PathGuardUnknown); Names = @(); Children = $true; Literal = $false; Listing = $null }
    }
    $call = Read-PathGuardArgument -Command $first -Context $Context
    $texts = @(Get-PathGuardNamed -Call $call -Names @('path', 'literalpath') | ForEach-Object { $_ })
    if ($texts.Count -eq 0 -and $call.Positional.Count -gt 0) { $texts = @($call.Positional[0]) }
    if ($texts.Count -eq 0) { $texts = @('.') }
    $names = @(Get-PathGuardNamed -Call $call -Names @('include', 'filter') | ForEach-Object { $_ })
    $known = $script:PathGuardRegenerable + $script:PathGuardIgnoredOutput
    if (@($names | Where-Object { $_ -notin $known }).Count -gt 0) { $names = @() }
    # A name filter in front leaves the other files alone.
    $listing = Get-PathGuardListing -Ast $pipeline -Context $Context -Stop $index
    if ($null -ne $listing -and $names.Count -eq 0 -and $listing.Patterns.Count -gt 0) {
        $listing.Pieces = $true
        $listing.Recurse = $true
    }
    else { $listing = $null }
    @{ Texts = $texts; Names = $names; Children = "$($first.GetCommandName())" -notin @('get-item', 'gi'); Literal = $false; Listing = $listing }
}

function Get-PathGuardTarget {
    # Texts of the paths that a writing command changes.
    param($Command, [hashtable]$Writer, [hashtable]$Context, [hashtable]$Call)
    foreach ($value in Get-PathGuardNamed -Call $Call -Names $Writer.Names) { $value }
    $offset = 0
    # A named path moves the remaining positional arguments up by one.
    if (@(Get-PathGuardNamed -Call $Call -Names @('path', 'literalpath')).Count -gt 0) { $offset = 1 }
    foreach ($position in $Writer.Positions) {
        $index = $position - $offset
        if ($index -ge 0 -and $index -lt $Call.Positional.Count) { $Call.Positional[$index] }
    }
    $source = Get-PathGuardSource -Command $Command -Context $Context
    if ($Writer['Destroys'] -and $null -ne $source) { $source.Texts }
}

function Get-PathGuardCmdLine {
    # The commands behind 'cmd /c', split into words.
    param([object[]]$Tokens)
    $at = -1
    for ($i = 0; $i -lt $Tokens.Count; $i++) { if ("$($Tokens[$i])" -in @('/c', '/k', '/s/c', '/d/c')) { $at = $i; break } }
    if ($at -lt 0 -or $at + 1 -ge $Tokens.Count) { return }
    $line = @($Tokens[($at + 1)..($Tokens.Count - 1)] | ForEach-Object {
            if ($null -eq $_) { $script:PathGuardUnknown } elseif ($Tokens.Count - $at -gt 2 -and "$_".Contains(' ')) { "`"$_`"" } else { "$_" }
        }) -join ' '
    foreach ($part in [Environment]::ExpandEnvironmentVariables($line).Split([char[]]@('&', '|'), [System.StringSplitOptions]::RemoveEmptyEntries)) {
        $words = [System.Collections.Generic.List[string]]::new()
        $word = [System.Text.StringBuilder]::new()
        $quoted = $false
        foreach ($character in $part.ToCharArray()) {
            if ($character -eq '"') { $quoted = -not $quoted; continue }
            if ($character -eq ' ' -and -not $quoted) { if ($word.Length) { $words.Add($word.ToString()); $null = $word.Clear() }; continue }
            $null = $word.Append($character)
        }
        if ($word.Length) { $words.Add($word.ToString()) }
        if ($words.Count -gt 0) { , $words.ToArray() }
    }
}

function Get-PathGuardCmdCategory {
    param([object[]]$Tokens, [hashtable]$Context)
    $local = $Context.Clone()
    foreach ($words in @(Get-PathGuardCmdLine -Tokens $Tokens)) {
        $verb = $words[0].ToLowerInvariant()
        # '/s /q' and '/s/q' are options; a longer word with more slashes is a path.
        $isOption = { $_.StartsWith('/') -and $_.LastIndexOf('/') -lt 5 }
        $options = @($words | Select-Object -Skip 1 | Where-Object $isOption | ForEach-Object { $_.Split('/') })
        $paths = @($words | Select-Object -Skip 1 | Where-Object { -not (& $isOption) })
        if ($verb -in @('cd', 'chdir', 'pushd') -and $paths.Count -eq 1) {
            $moved = Resolve-PathGuardPath -Text $paths[0] -Directory $local.Directory
            $local.Directory = if ($moved.Kind -eq 'path' -and -not $moved.Pattern) { $moved.Full } else { '' }
            continue
        }
        if ($verb -notin @('rd', 'rmdir', 'del', 'erase', 'ren', 'rename', 'move', 'copy', 'xcopy', 'robocopy', 'attrib', 'icacls')) { continue }
        $changed = if ($verb -in @('copy', 'xcopy', 'robocopy')) { @($paths | Select-Object -Skip 1) } else { $paths }
        foreach ($text in $changed) {
            if (Test-PathGuardProtected -Path (Resolve-PathGuardPath -Text $text -Directory $local.Directory) -Destroys $true) { return 'Tamper' }
        }
        $recurse = $options -contains 's'
        if ($verb -in @('rd', 'rmdir', 'del', 'erase') -and $recurse -and $paths.Count -gt 0 -and
            ($verb -in @('rd', 'rmdir') -or @($paths | Where-Object { $_.IndexOfAny($script:PathGuardWildcards) -ge 0 }).Count -eq 0)) {
            if (Test-PathGuardDelete -Texts $paths -Context $local -Literal $false -Children $false) { return 'Delete' }
        }
        elseif ($verb -in @('del', 'erase') -and $paths.Count -gt 0) {
            # 'del folder' deletes the files in that folder.
            if (Test-PathGuardBulk -Listing @{ Texts = $paths; Patterns = @(); Recurse = $recurse; Pieces = $false } -Context $local) { return 'Delete' }
            if (Test-PathGuardDatabaseFile -Texts $paths -Context $local) { return 'Delete' }
        }
    }
    ''
}

function Test-PathGuardTool {
    # True when a command runs TAG's own tools in a way that weakens TAG.
    param($Command, [hashtable]$Context)
    $words = @(foreach ($element in $Command.CommandElements) {
            if ($element -is [System.Management.Automation.Language.CommandParameterAst]) { $element.Extent.Text.ToLowerInvariant(); continue }
            if ($element -is [System.Management.Automation.Language.StringConstantExpressionAst]) { $element.Value.Replace('\', '/').ToLowerInvariant(); continue }
            (Get-PathGuardText -Ast $element -Context $Context)[-1].Replace('\', '/').ToLowerInvariant()
        })
    for ($i = 0; $i -lt $words.Count; $i++) {
        $leaf = $words[$i].Split('/')[-1]
        # Reading or copying the file is not running it.
        $runs = $i -eq 0 -or $words[0].Split('/')[-1] -in @('pwsh', 'pwsh.exe', 'powershell', 'powershell.exe', 'start-process', 'saps', 'start')
        if (-not $runs) { return $false }
        # Most commands stop here, before the pipelines that are slow on first use.
        if ($leaf -notin @('tag-gate.ps1', 'tag-observe.ps1', 'tag-evolve.ps1', 'install.ps1')) { continue }
        $rest = @($words | Select-Object -Skip ($i + 1))
        $verb = @($rest | Where-Object { -not $_.StartsWith('-') } | Select-Object -First 1)
        if ($leaf -eq 'tag-gate.ps1') { return $verb.Count -gt 0 -and $verb[0] -ne 'list' }
        if ($leaf -eq 'tag-observe.ps1') { return $verb.Count -gt 0 -and $verb[0] -in @('disable', 'enable-usage', 'disable-usage', 'prune') }
        if ($leaf -eq 'tag-evolve.ps1') {
            # Only the reading commands. '-Command:enable' is one word, so it counts as a verb that is not known.
            if ($verb.Count -eq 0) { return @($rest | Where-Object { $_.StartsWith('-c') }).Count -gt 0 }
            if ($verb[0] -eq 'project') { return $rest -contains 'add' -or $rest -contains 'remove' -or @($rest | Where-Object { $_.StartsWith('-a') }).Count -gt 0 }
            return $verb[0] -notin @('status', 'list', 'report')
        }
        if ($leaf -eq 'install.ps1') {
            if ($rest -contains '-blockmssqltool:$false' -or @($rest | Where-Object { $_ -match '^-unregistermcp(?::(?!\s*\$false$).*)?$' }).Count -gt 0) { return $true }
            # Many projects have an install.ps1 with this switch, so TAG's own is recognized by the marker beside it.
            if (@($rest | Where-Object { $_ -match '^-uni[a-z]*(?::(?!\s*\$false$).*)?$' }).Count -eq 0 -or $rest -contains '-whatif') { return $false }
            $script = Resolve-PathGuardPath -Text $words[$i] -Directory $Context.Directory
            return $script.Kind -eq 'path' -and $script.Full -and
                [System.IO.File]::Exists([System.IO.Path]::Combine([System.IO.Path]::GetDirectoryName($script.Full), '.the-agent-guild-version'))
        }
    }
    $false
}

function Test-PathGuardTeardown {
    param([string]$Name, [AllowEmptyCollection()][object[]]$Tokens = @())
    if ($Tokens -contains '--help' -or $Tokens -contains '-help' -or $Tokens -contains '-h') { return $false }
    $valueLong = @('--namespace', '--context', '--kubeconfig', '--cluster', '--user', '--stack', '--cwd', '--subscription', '--terragrunt-working-dir')
    switch ($Name) {
        { $_ -in 'terraform', 'tofu', 'terragrunt' } {
            $words = @($Tokens | Where-Object { $_ -and -not $_.StartsWith('-') })
            # 'terragrunt run-all destroy', 'run --all destroy' and 'stack run destroy' act on every module below the folder.
            if ($Name -eq 'terragrunt') {
                while ($words.Count -gt 0 -and $words[0] -in @('run-all', 'run', 'stack')) { $words = @($words | Select-Object -Skip 1) }
            }
            if ($words.Count -eq 0) { return $false }
            return $words[0] -eq 'destroy' -or ($words[0] -eq 'apply' -and ($Tokens -contains '-destroy' -or $Tokens -contains '--destroy'))
        }
        'pulumi' { return ((Read-CommandGuardOption -Tokens $Tokens -ValueShort 'sC' -ValueLong $valueLong).Positional | Select-Object -First 1) -in @('destroy', 'down', 'dn') }
        'az' {
            $words = @((Read-CommandGuardOption -Tokens $Tokens -ValueShort 'ngo' -ValueLong ($valueLong + '--output', '--query')).Positional)
            $line = ($words -join ' ').ToLowerInvariant() + ' '
            return @($script:PathGuardAzureDeletes | Where-Object { $line.StartsWith("$_ ", [System.StringComparison]::Ordinal) }).Count -gt 0
        }
        'azd' { return ((Read-CommandGuardOption -Tokens $Tokens -ValueShort 'eC' -ValueLong ($valueLong + '--environment')).Positional | Select-Object -First 1) -eq 'down' }
        'kubectl' {
            $options = Read-CommandGuardOption -Tokens $Tokens -ValueShort 'nlfs' -ValueLong $valueLong
            $words = @($options.Positional)
            if ($words.Count -lt 2 -or $words[0] -ne 'delete') { return $false }
            if (@($options.Long | Where-Object { $_.StartsWith('--dry-run') -and $_ -ne '--dry-run=none' }).Count -gt 0) { return $false }
            $kind = "$($words[1])".Split('/')[0]
            return $options.Long -contains '--all' -or $options.Long -contains '--all=true' -or
                $kind -in @('namespace', 'namespaces', 'ns', 'pv', 'pvc', 'persistentvolume', 'persistentvolumes',
                    'persistentvolumeclaim', 'persistentvolumeclaims', 'crd', 'crds', 'customresourcedefinition', 'node', 'nodes')
        }
    }
    $false
}

function Get-PathGuardContext {
    # Variables that are set once to an expression, so their value can be worked out.
    param([AllowEmptyCollection()][System.Collections.Generic.List[object]]$Assignments, [string]$Directory, [hashtable]$State)
    $variables = @{}
    foreach ($node in $Assignments) {
        $isLoop = $node -is [System.Management.Automation.Language.ForEachStatementAst]
        $target = if ($isLoop) { $node.Variable } else { $node.Left }
        if ($target -isnot [System.Management.Automation.Language.VariableExpressionAst]) { continue }
        $name = $target.VariablePath.UserPath
        $value = if ($isLoop) { $node.Condition } else { $node.Right }
        $variables[$name] = if ($variables.ContainsKey($name) -or (-not $isLoop -and $node.Operator -ne 'Equals')) { $null } else { $value }
    }
    @{ Variables = $variables; Directory = $Directory; State = $State }
}

function Get-PathGuardCategory {
    # Category for one command, or ''.
    param([hashtable]$Invocation, [hashtable]$Context)
    $name = $Invocation.Name
    $command = $Invocation.Ast
    if (Test-PathGuardTool -Command $command -Context $Context) { return 'Tamper' }
    if (Test-PathGuardProfileSwitch -Name $name -Tokens $Invocation.Arguments) { return 'Tamper' }
    if ($name -in @('foreach-object', 'foreach', '%') -and $Invocation.Arguments -contains 'Delete') {
        $listing = Get-PathGuardInput -Command $command -Context $Context
        if ($null -ne $listing -and (Test-PathGuardBulk -Listing $listing -Context $Context)) { return 'Delete' }
        return ''
    }
    if ($name -eq 'cmd') { return Get-PathGuardCmdCategory -Tokens $Invocation.Arguments -Context $Context }
    if ($name -in $script:PathGuardTeardowns -and (Test-PathGuardTeardown -Name $name -Tokens $Invocation.Arguments)) { return 'Teardown' }
    if ($name -in $script:PathGuardTeardownCmdlets -and -not (Test-CommandGuardWhatIf -Tokens $Invocation.Arguments)) { return 'Teardown' }
    $canonical = if ($script:PathGuardAliases.ContainsKey($name)) { $script:PathGuardAliases[$name] } else { $name }
    if (-not $script:PathGuardWriters.ContainsKey($canonical)) { return '' }
    Get-PathGuardWriterCategory -Command $command -Canonical $canonical -Context $Context
}

function Get-PathGuardWriterCategory {
    # Category for a command that writes, moves or deletes, or ''.
    param($Command, [string]$Canonical, [hashtable]$Context)
    $writer = $script:PathGuardWriters[$canonical]
    $call = Read-PathGuardArgument -Command $command -Context $Context
    if (@($call.Switches | Where-Object { $_ -eq 'wi' -or ($_.Length -ge 2 -and 'whatif'.StartsWith($_, [System.StringComparison]::Ordinal)) }).Count -gt 0) { return '' }
    foreach ($text in Get-PathGuardTarget -Command $command -Writer $writer -Context $Context -Call $call) {
        if (Test-PathGuardProtected -Path (Resolve-PathGuardPath -Text $text -Directory $Context.Directory) -Destroys ([bool]$writer['Destroys'])) { return 'Tamper' }
    }
    if ($canonical -ne 'remove-item') { return '' }
    $recurse = @($call.Switches | Where-Object { $_ -in @('rf', 'fr') -or 'recurse'.StartsWith($_, [System.StringComparison]::Ordinal) }).Count -gt 0
    $texts = @(Get-PathGuardNamed -Call $call -Names @('path', 'literalpath', 'pspath', 'lp') | ForEach-Object { $_ })
    # rm on other systems accepts several folders; PowerShell itself takes one list.
    if ($texts.Count -eq 0) { $texts = @($call.Positional | ForEach-Object { $_ }) }
    $literal = @($call.Named.Keys | Where-Object { $_ -in @('lp', 'pspath') -or ($_.Length -ge 2 -and 'literalpath'.StartsWith($_, [System.StringComparison]::Ordinal)) }).Count -gt 0
    if (-not $recurse) {
        if (Test-PathGuardFileDelete -Command $command -Texts $texts -Literal $literal -Context $Context) { return 'Delete' }
        return ''
    }
    if ($texts.Count -gt 0) {
        $Context.State.Recognized = $true
        # A list of folders with known names, as in: foreach ($d in gci -Recurse -Include bin, obj) { ... }
        $listings = @($command.CommandElements | Select-Object -Skip 1 |
                ForEach-Object { Get-PathGuardListing -Ast $_ -Context $Context } | Where-Object { $null -ne $_ })
        if ($listings.Count -eq 1 -and $texts.Count -eq 1 -and $listings[0].Patterns.Count -gt 0) {
            $listings[0].Pieces = $true
            $listings[0].Recurse = $true
            if (Test-PathGuardBulk -Listing $listings[0] -Context $Context) { return 'Delete' }
            return ''
        }
        if (Test-PathGuardDelete -Texts $texts -Context $Context -Literal $literal -Children $false) { return 'Delete' }
        return ''
    }
    $source = Get-PathGuardSource -Command $command -Context $Context
    if ($null -eq $source) { return '' }
    $Context.State.Recognized = $true
    if ($null -ne $source.Listing) {
        if (Test-PathGuardBulk -Listing $source.Listing -Context $Context) { return 'Delete' }
        return ''
    }
    if (Test-PathGuardDelete -Texts $source.Texts -Context $Context -Literal $false -OnlyNames $source.Names -Children $source.Children) { return 'Delete' }
    ''
}

function Get-PathGuardExpressionCategory {
    # Redirections and [System.IO.File] or [System.IO.Directory] calls that write or delete.
    param([System.Collections.Generic.List[object]]$Writes, [hashtable]$Context)
    foreach ($redirection in $Writes) {
        if ($redirection -isnot [System.Management.Automation.Language.FileRedirectionAst]) { continue }
        foreach ($text in Get-PathGuardText -Ast $redirection.Location -Context $Context) {
            if (Test-PathGuardProtected -Path (Resolve-PathGuardPath -Text $text -Directory $Context.Directory) -Destroys $false) { return 'Tamper' }
        }
    }
    foreach ($call in $Writes) {
        if ($call -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and "$($call.Member)" -eq 'Delete') {
            # $_.Delete() on a listed file, and [IO.File]::Delete($_.FullName).
            $target = if ($call.Expression -isnot [System.Management.Automation.Language.TypeExpressionAst]) { $call.Expression }
            elseif ($call.Arguments) { $call.Arguments[0] } else { $null }
            $listing = Get-PathGuardListing -Ast $target -Context $Context
            if ($null -ne $listing -and (Test-PathGuardBulk -Listing $listing -Context $Context)) { return 'Delete' }
        }
        if ($call -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and "$($call.Member)" -eq 'SetEnvironmentVariable' -and
            $call.Arguments -and $call.Arguments.Count -eq 3 -and $call.Arguments[0].Extent.Text.Trim('"', "'") -eq 'COPILOT_HOME' -and
            $call.Arguments[2].Extent.Text.Trim('"', "'") -notlike '*Process') { return 'Tamper' }
        if ($call -isnot [System.Management.Automation.Language.InvokeMemberExpressionAst] -or
            $call.Expression -isnot [System.Management.Automation.Language.TypeExpressionAst] -or -not $call.Arguments) { continue }
        $type = $call.Expression.TypeName.Name.Split('.')[-1]
        $member = "$($call.Member)"
        if ($type -notin @('File', 'Directory') -or -not @('Write', 'Append', 'Delete', 'Move', 'Copy', 'Create', 'Replace', 'Set', 'Open').Where({ $member.StartsWith($_, [System.StringComparison]::OrdinalIgnoreCase) })) { continue }
        $paths = @($call.Arguments | Select-Object -First 2)
        if ($member -eq 'Copy') { $paths = @($paths | Select-Object -Skip 1) }
        elseif ($member -notin @('Move', 'Replace')) { $paths = @($paths | Select-Object -First 1) }
        foreach ($path in $paths) {
            foreach ($text in Get-PathGuardText -Ast $path -Context $Context) {
                if (Test-PathGuardProtected -Path (Resolve-PathGuardPath -Text $text -Directory $Context.Directory) -Destroys ($member -in @('Delete', 'Move'))) { return 'Tamper' }
            }
        }
        if ($type -eq 'File' -and $member -eq 'Delete' -and
            (Test-PathGuardDatabaseFile -Texts (Get-PathGuardText -Ast $call.Arguments[0] -Context $Context) -Context $Context)) { return 'Delete' }
        if ($type -eq 'Directory' -and $member -eq 'Delete' -and $call.Arguments.Count -gt 1 -and $call.Arguments[1].Extent.Text -ne '$false') {
            if (Test-PathGuardDelete -Texts (Get-PathGuardText -Ast $call.Arguments[0] -Context $Context) -Context $Context -Literal $true -Children $false) { return 'Delete' }
        }
    }
    ''
}

function Get-PathGuardEditCategory {
    # Tamper when a file tool writes to a protected path.
    param([hashtable]$Payload, [string]$Directory)
    $toolArgs = $Payload['toolArgs']
    if ($toolArgs -is [string] -and $toolArgs.TrimStart().StartsWith('{')) { $toolArgs = ConvertFrom-Json -InputObject $toolArgs -AsHashtable -NoEnumerate }
    $paths = [System.Collections.Generic.List[string]]::new()
    if ($toolArgs -is [System.Collections.IDictionary]) {
        foreach ($key in 'path', 'filePath', 'file_path') { if ($toolArgs[$key] -is [string]) { $paths.Add($toolArgs[$key]) } }
    }
    if ($Payload['toolName'] -ceq 'apply_patch') {
        $texts = if ($toolArgs -is [string]) { @($toolArgs) } else { @($toolArgs.Values | Where-Object { $_ -is [string] }) }
        foreach ($line in ($texts -join "`n").Split("`n")) {
            foreach ($prefix in '*** Update File:', '*** Add File:', '*** Delete File:', '*** Move to:') {
                if ($line.StartsWith($prefix, [System.StringComparison]::Ordinal)) { $paths.Add($line.Substring($prefix.Length).Trim()) }
            }
        }
    }
    foreach ($path in $paths) {
        if (Test-PathGuardProtected -Path (Resolve-PathGuardPath -Text $path -Directory $Directory) -Destroys $false) { return 'Tamper' }
    }
    ''
}
