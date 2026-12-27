#Requires -Version 7.4
# postToolUse: replaces secret values found in workspace secret files and TAG_DP_ variables with a placeholder in tool
# output, before the model sees it. Matches on output content, never on the command, and fails open.
param([switch]$LibraryOnly)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:Placeholder = '[REDACTED-BY-TAG]'
$script:Notice = 'TAG hid secret values in this tool output and shows [REDACTED-BY-TAG] in their place. ' +
    'Do not try another tool, command or encoding to read them. Do not write the placeholder into any file. ' +
    'To change other lines in such a file, make targeted edits instead of rewriting the whole file. ' +
    'If a hidden value is truly needed, ask the user.'
$script:ExtractNotice = 'TAG data privacy mode withheld this result because it comes from the extracts folder. ' +
    'Use the list_extracts and read_extract tools, which check a file for personal data first. Do not read the folder another way.'
$script:ExtractsRoot = Join-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) 'tag-data-privacy' 'extracts'
$script:InputLimit = 4 * 1024 * 1024
$script:FileByteLimit = 128 * 1024
$script:MaxDepth = 6
$script:MaxDirectories = 2000
$script:MaxFiles = 32
$script:DefaultDeadline = 2000
$script:ScanState = $null
$script:ExcludedDirectories = [System.Collections.Generic.HashSet[string]]::new(
    [string[]]@('.git', 'node_modules', '.venv', 'venv', 'bin', 'obj', 'dist', 'build', '__pycache__'),
    [System.StringComparer]::OrdinalIgnoreCase)

$regexTimeout = [TimeSpan]::FromMilliseconds(250)
function ConvertTo-TagRegex {
    param([string]$Pattern)
    [regex]::new($Pattern, [System.Text.RegularExpressions.RegexOptions]'IgnoreCase, CultureInvariant', $regexTimeout)
}
# Case-sensitive on purpose: these split camelCase and ACRONYMWord boundaries.
$script:CamelRegex = [regex]::new('(?<=[a-z0-9])(?=[A-Z])|(?<=[A-Z])(?=[A-Z][a-z])', 'None', $regexTimeout)
$script:EnvRegex = ConvertTo-TagRegex '^\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_.\-]{0,127})\s*=[ \t]*(.*)$'
$script:CommentRegex = ConvertTo-TagRegex '(^|\s)#.*$'
$script:ComponentRegex = ConvertTo-TagRegex ('(?:^|;)\s*(?:password|pwd|secret|client ?secret|access ?key|account ?key|api ?key|access ?token|sharedaccesskey|sharedsecret|sharedaccesssignature)\s*=\s*' +
    '(?<v>"(?:[^"]|"")*"|''(?:[^'']|'''')*''|\{[^}]*\}|[^;]*)')
$script:LooseComponentRegex = ConvertTo-TagRegex '(?:^|[,\s])password\s*=\s*(?<v>[^,\s]+)'
$script:UserInfoRegex = ConvertTo-TagRegex '[a-z][a-z0-9+.\-]{0,31}://(?<u>[^/?#\s:]*):(?<v>[^/?#\s]+)@'
$script:SignatureRegex = ConvertTo-TagRegex '[?&]sig=(?<v>[^&\s;"'']+)'
$script:StructuredRegex = ConvertTo-TagRegex '^\s*[A-Za-z][A-Za-z ]{0,63}=[^;]*;|^[a-z][a-z0-9+.\-]{0,31}://'
# A search result line: the path, a colon, and the line number.
$script:ExtractMatchRegex = [regex]::new('^[ \t]*(?:[A-Za-z]:)?[^:\r\n]*tag-data-privacy[\\/]extracts[\\/][^:\r\n]+(?::\d|\r?$)',
    'IgnoreCase, CultureInvariant, Multiline', $regexTimeout)
$script:PlaceholderRegex = ConvertTo-TagRegex ('^(?:\$\{.*\}|\$\(.*\)|\{\{.*\}\}|<.*>|%.*%|change[-_ ]?me.*|your[-_ ].*|true|false|\d+|(.)\1*|' +
    'password|secret|placeholder|postgres|default|localhost|example|@Microsoft\.KeyVault\(.*|\[REDACTED-BY-TAG\])$')

$script:TokenRegex = ConvertTo-TagRegex '^(?:gh[pousr]_[a-z0-9]{36,255}|github_pat_[a-z0-9_]{20,}|(?:AKIA|ASIA)[A-Z0-9]{16}|xox[abprs]-[a-z0-9-]{10,}|glpat-[a-z0-9_-]{20,}|npm_[a-z0-9]{36})$'
$script:GeneratedRegex = ConvertTo-TagRegex '^(?=.*[0-9])(?=.*[a-z])[a-z0-9+/=_-]{16,}$'

function Get-TagKeyWordList {
    param([AllowEmptyString()][string]$Key)
    $spaced = $script:CamelRegex.Replace($Key, ' ')
    foreach ($word in ($spaced -split '[^A-Za-z0-9]+')) {
        $trimmed = $word.TrimEnd([char[]]'0123456789').ToLowerInvariant()
        if ($trimmed) { $trimmed }
    }
}

function Test-TagDescriptiveKey {
    # These name a setting about a secret, not the secret itself.
    [OutputType([bool])]
    param([AllowEmptyString()][string]$Key)
    $words = @(Get-TagKeyWordList -Key $Key)
    $words.Count -gt 0 -and $words[-1] -in @('name', 'file', 'path', 'endpoint', 'url', 'uri', 'header', 'type',
        'lifetime', 'expiry', 'expiration', 'expires', 'issuer', 'audience', 'provider')
}

function Test-TagRandomKeyValue {
    # A plain "key" is often a table or sort key, so it counts only when the value looks generated.
    [OutputType([bool])]
    param([AllowEmptyString()][string]$Key, [AllowEmptyString()][string]$Value)
    $words = @(Get-TagKeyWordList -Key $Key)
    if ($words.Count -eq 0 -or $words[-1] -ne 'key') { return $false }
    if ($words.Count -gt 1 -and $words[-2] -in @('public', 'publishable', 'primary', 'foreign', 'partition', 'sort',
            'row', 'cache', 'routing', 'object')) { return $false }
    # The name of a cryptographic key makes letters alone enough.
    if ($words.Count -gt 1 -and $words[-2] -in @('encryption', 'signing', 'master', 'jwt', 'hmac', 'aes') -and
        $Value.Length -ge 16 -and $Value -cmatch '[a-z]' -and $Value -cmatch '[A-Z]' -and $Value -notmatch '[\s.]') { return $true }
    $Value.Length -ge 16 -and $Value -match '[0-9]' -and $Value -match '[a-z]' -and $Value -notmatch '\s'
}

function Test-TagPasswordKey {
    # Names for which a value of digits only is still a secret.
    [OutputType([bool])]
    param([AllowEmptyString()][string]$Key)
    if (Test-TagDescriptiveKey -Key $Key) { return $false }
    $words = @(Get-TagKeyWordList -Key $Key)
    if ($words.Count -eq 0) { return $false }
    if (@($words | Where-Object { $_ -in @('password', 'passwd', 'pwd', 'pgpassword', 'passphrase') }).Count -gt 0) { return $true }
    $words[-1] -in @('pass', 'pw', 'passcode', 'pin') -and (Test-TagShortSecretKey -Words $words)
}

function Test-TagShortSecretKey {
    # Short words count only at the end of a name: DB_PASS is a password, PASS_COUNT and FIRST_PASS are not.
    [OutputType([bool])]
    param([string[]]$Words)
    if ($Words[-1] -notin @('pass', 'pw', 'passcode', 'pat', 'pin')) { return $false }
    $Words.Count -lt 2 -or $Words[-2] -notin @('first', 'second', 'last', 'final', 'single', 'multi', 'two', 'by', 'must', 'gpio', 'pwm')
}

function Get-TagGeneratedValue {
    # The generated part of a value whose name only hints at a secret, or nothing.
    param([AllowEmptyString()][string]$Key, [AllowEmptyString()][string]$Value)
    if ($script:TokenRegex.IsMatch($Value)) { return $Value }
    $words = @(Get-TagKeyWordList -Key $Key)
    if ($words -contains 'webhook') {
        if (-not $Value.Contains('://')) { return }
        foreach ($part in $Value.Split([char[]]'/?&=')) { if ($script:GeneratedRegex.IsMatch($part)) { $part } }
        return
    }
    if ($words.Count -eq 0 -or $words[-1] -notin @('auth', 'salt', 'signing', 'cookie')) { return }
    if ($script:GeneratedRegex.IsMatch($Value)) { $Value }
}

function Test-TagSensitiveKey {
    [OutputType([bool])]
    param([AllowEmptyString()][string]$Key)
    $words = @(Get-TagKeyWordList -Key $Key)
    if ($words.Count -eq 0) { return $false }
    if (Test-TagDescriptiveKey -Key $Key) { return $false }
    if ($words[-1] -ne 'pin' -and (Test-TagShortSecretKey -Words $words)) { return $true }
    for ($index = 0; $index -lt $words.Count; $index++) {
        if ($words[$index] -in @('password', 'passwords', 'passwd', 'pwd', 'pgpassword', 'passphrase', 'secret', 'secrets',
                'token', 'tokens', 'apikey', 'apikeys', 'accesskey', 'secretkey', 'privatekey', 'clientsecret',
                'accountkey', 'sharedaccesskey', 'sharedsecret', 'credential', 'credentials', 'sas',
                'connectionstring', 'connectionstrings')) { return $true }
        if ($index -eq 0) { continue }
        if (('{0} {1}' -f $words[$index - 1], $words[$index]) -in @('api key', 'api keys', 'access key', 'access keys',
                'private key', 'account key', 'connection string', 'connection strings')) { return $true }
    }
    $false
}

function Test-TagPlaceholderValue {
    [OutputType([bool])]
    param([AllowEmptyString()][string]$Value, [bool]$IsPassword)
    if ($Value.Length -lt 6) { return $true }
    # 84729103 is a real password. 11111111 is not.
    if ($IsPassword -and $Value -match '^\d+$' -and $Value -notmatch '^(\d)\1*$') { return $false }
    $script:PlaceholderRegex.IsMatch($Value)
}

function Add-TagSecretVariant {
    param([Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.Generic.HashSet[string]]$Set, [AllowEmptyString()][string]$Value, [bool]$IsPassword)
    if (Test-TagPlaceholderValue -Value $Value -IsPassword $IsPassword) { return }
    $null = $Set.Add($Value)
    $relaxed = [System.Text.Encodings.Web.JavaScriptEncoder]::UnsafeRelaxedJsonEscaping
    $strict = [System.Text.Json.JsonEncodedText]::Encode($Value).ToString()
    $escaped = [System.Text.Json.JsonEncodedText]::Encode($Value, $relaxed).ToString()
    $url = [uri]::EscapeDataString($Value)
    foreach ($variant in @(
            $strict
            [regex]::Replace($strict, '\\u[0-9A-F]{4}', { param($m) '\u' + $m.Value.Substring(2).ToLowerInvariant() })
            $escaped
            $escaped.Replace('/', '\/')
            $url
            [regex]::Replace($url, '%[0-9A-F]{2}', { param($m) $m.Value.ToLowerInvariant() })
            [System.Net.WebUtility]::UrlEncode($Value)
            [System.Security.SecurityElement]::Escape($Value)
        )) {
        $null = $Set.Add($variant)
    }
}

function Add-TagSecretValue {
    param([Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.Generic.HashSet[string]]$Set, [AllowEmptyString()][string]$Value, [bool]$IsPassword)
    Add-TagSecretVariant -Set $Set -Value $Value -IsPassword $IsPassword
    # Viewers and search tools show a multi-line value one numbered line at a time.
    if ($Value.Contains("`n")) {
        foreach ($line in $Value.Split("`n")) {
            $part = $line.Trim()
            if ($part.Length -ge 8 -and -not $part.StartsWith('-----')) { Add-TagSecretVariant -Set $Set -Value $part }
        }
    }
}

function Add-TagCandidate {
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.Generic.HashSet[string]]$Set,
        [AllowEmptyString()][string]$Value,
        [bool]$Sensitive,
        [bool]$ConnectionKey,
        [AllowEmptyString()][string]$Key = ''
    )
    $components = [System.Collections.Generic.List[string]]::new()
    foreach ($match in $script:ComponentRegex.Matches($Value)) {
        $part = $match.Groups['v'].Value.Trim()
        if ($part.Length -ge 2 -and ($part[0] -eq '"' -or $part[0] -eq "'" -or $part[0] -eq '{')) {
            $part = $part.Substring(1, $part.Length - 2)
        }
        $components.Add($part)
    }
    if (-not $Value.Contains(';')) {
        foreach ($match in $script:LooseComponentRegex.Matches($Value)) { $components.Add($match.Groups['v'].Value) }
    }
    foreach ($match in $script:UserInfoRegex.Matches($Value)) {
        # user:user is a local default, and masking it would hide an ordinary word everywhere.
        if ($match.Groups['u'].Value -ceq $match.Groups['v'].Value) { continue }
        $components.Add($match.Groups['v'].Value)
        $components.Add([uri]::UnescapeDataString($match.Groups['v'].Value))
    }
    foreach ($match in $script:SignatureRegex.Matches($Value)) { $components.Add($match.Groups['v'].Value) }

    if ($components.Count -gt 0) {
        foreach ($part in $components) { Add-TagSecretValue -Set $Set -Value $part -IsPassword $true }
    }
    elseif ($Sensitive -and -not ($ConnectionKey -and $script:StructuredRegex.IsMatch($Value))) {
        Add-TagSecretValue -Set $Set -Value $Value -IsPassword (Test-TagPasswordKey -Key $Key)
    }
    else {
        if ($Key -and $Value -match '^\d+$' -and (Test-TagPasswordKey -Key $Key)) { Add-TagSecretValue -Set $Set -Value $Value -IsPassword $true }
        foreach ($part in Get-TagGeneratedValue -Key $Key -Value $Value) { Add-TagSecretValue -Set $Set -Value $part }
    }
}

function Test-TagConnectionKey {
    [OutputType([bool])]
    param([AllowEmptyString()][string]$Key)
    (@(Get-TagKeyWordList -Key $Key) -join '') -match 'connectionstring'
}

function Test-TagScanExpired {
    # Stops reading files in time to still mask the values found so far.
    [OutputType([bool])]
    param()
    if ($null -eq $script:ScanState -or $script:ScanState.Clock.ElapsedMilliseconds -lt $script:ScanState.ScanDeadline) { return $false }
    $script:ScanState.Incomplete = $true
    $true
}

function Add-TagEnvSecret {
    param([Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.Generic.HashSet[string]]$Set, [AllowEmptyString()][string]$Text)
    $lines = $Text -split '\r?\n'
    for ($index = 0; $index -lt $lines.Count; $index++) {
        if (Test-TagScanExpired) { return }
        $match = $script:EnvRegex.Match($lines[$index])
        if (-not $match.Success) { continue }
        $key = $match.Groups[1].Value
        $raw = $match.Groups[2].Value
        $value = $null
        if ($raw.Length -gt 0 -and ($raw[0] -eq '"' -or $raw[0] -eq "'")) {
            $quote = $raw[0]
            $builder = [System.Text.StringBuilder]::new($raw.Substring(1))
            $cursor = $index
            while ($null -eq $value) {
                $current = $builder.ToString()
                for ($position = 0; $position -lt $current.Length; $position++) {
                    if ($quote -eq '"' -and $current[$position] -eq '\') { $position++; continue }
                    if ($current[$position] -eq $quote) { $value = $current.Substring(0, $position); break }
                }
                if ($null -ne $value -or ++$cursor -ge $lines.Count -or $cursor - $index -gt 100) { break }
                $null = $builder.Append("`n").Append($lines[$cursor])
            }
            if ($null -ne $value) { $index = $cursor }
        }
        $quoted = $null -ne $value
        if (-not $quoted) { $value = $script:CommentRegex.Replace($raw, '').Trim() }
        $sensitive = (Test-TagSensitiveKey -Key $key) -or (Test-TagRandomKeyValue -Key $key -Value $value)
        $connection = Test-TagConnectionKey -Key $key
        Add-TagCandidate -Set $Set -Value $value -Sensitive $sensitive -ConnectionKey $connection -Key $key
        if ($quoted -and $value.Contains('\')) {
            $unescaped = $value.Replace('\n', "`n").Replace('\"', '"').Replace('\\', '\')
            Add-TagCandidate -Set $Set -Value $unescaped -Sensitive $sensitive -ConnectionKey $connection -Key $key
        }
    }
}

function Add-TagJsonElement {
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.Generic.HashSet[string]]$Set,
        [Parameter(Mandatory)][System.Text.Json.JsonElement]$Element,
        [AllowEmptyString()][string]$Key = '',
        [bool]$Inherited,
        [bool]$ConnectionKey
    )
    switch ($Element.ValueKind) {
        'Object' {
            # Every member of a plural collection (ApiKeys, Secrets, ConnectionStrings) is a secret.
            $words = @(Get-TagKeyWordList -Key $Key)
            $collection = $words.Count -gt 0 -and
                ($words -join ' ') -match '(?:secrets|tokens|passwords|apikeys|api keys|connectionstrings|connection strings)$'
            $connection = $ConnectionKey -or (Test-TagConnectionKey -Key $Key)
            foreach ($property in $Element.EnumerateObject()) {
                if (Test-TagScanExpired) { return }
                Add-TagJsonElement -Set $Set -Element $property.Value -Key $property.Name `
                    -Inherited ($Inherited -or $collection) -ConnectionKey $connection
            }
        }
        'Array' {
            foreach ($item in $Element.EnumerateArray()) {
                Add-TagJsonElement -Set $Set -Element $item -Key $Key -Inherited $Inherited -ConnectionKey $ConnectionKey
            }
        }
        'String' {
            $value = $Element.GetString()
            $sensitive = ($Inherited -and -not (Test-TagDescriptiveKey -Key $Key)) -or
                (Test-TagSensitiveKey -Key $Key) -or (Test-TagRandomKeyValue -Key $Key -Value $value)
            $connection = $ConnectionKey -or (Test-TagConnectionKey -Key $Key)
            $before = $Set.Count
            Add-TagCandidate -Set $Set -Value $value -Sensitive $sensitive -ConnectionKey $connection -Key $key
            # The file's own escaping can differ from any encoder, so keep the raw token when the whole value is secret.
            if ($Set.Count -gt $before -and $Set.Contains($value)) {
                $token = $Element.GetRawText()
                $null = $Set.Add($token.Substring(1, $token.Length - 2))
            }
        }
    }
}

function Add-TagJsonSecret {
    param([Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.Generic.HashSet[string]]$Set, [AllowEmptyString()][string]$Text)
    $options = [System.Text.Json.JsonDocumentOptions]::new()
    $options.CommentHandling = [System.Text.Json.JsonCommentHandling]::Skip
    $options.AllowTrailingCommas = $true
    $document = [System.Text.Json.JsonDocument]::Parse($Text, $options)
    try { Add-TagJsonElement -Set $Set -Element $document.RootElement }
    finally { $document.Dispose() }
}

function Add-TagXmlSecret {
    # .NET configuration files: every attribute, and the text of a named setting. External content is never loaded.
    param([Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.Generic.HashSet[string]]$Set, [AllowEmptyString()][string]$Text)
    $settings = [System.Xml.XmlReaderSettings]::new()
    $settings.DtdProcessing = [System.Xml.DtdProcessing]::Ignore
    $settings.XmlResolver = $null
    $reader = [System.Xml.XmlReader]::Create([System.IO.StringReader]::new($Text), $settings)
    $setting = ''
    try {
        while ($reader.Read()) {
            if (Test-TagScanExpired) { return }
            $pairs = @()
            if ($reader.NodeType -eq [System.Xml.XmlNodeType]::Element) {
                $name = "$($reader.GetAttribute('key'))$($reader.GetAttribute('name'))"
                if ($reader.LocalName -eq 'setting') { $setting = $name }
                while ($reader.MoveToNextAttribute()) {
                    if ($reader.LocalName -in @('key', 'name')) { continue }
                    $pairs += @{ Key = $(if ($reader.LocalName -eq 'value') { $name } else { $reader.LocalName }); Value = $reader.Value }
                }
            }
            elseif ($reader.NodeType -eq [System.Xml.XmlNodeType]::Text -and $setting) { $pairs = @(@{ Key = $setting; Value = $reader.Value.Trim() }) }
            elseif ($reader.NodeType -eq [System.Xml.XmlNodeType]::EndElement -and $reader.LocalName -eq 'setting') { $setting = '' }
            foreach ($pair in $pairs) {
                $sensitive = (Test-TagSensitiveKey -Key $pair.Key) -or (Test-TagRandomKeyValue -Key $pair.Key -Value $pair.Value)
                Add-TagCandidate -Set $Set -Value $pair.Value -Sensitive $sensitive -ConnectionKey (Test-TagConnectionKey -Key $pair.Key) -Key $pair.Key
            }
        }
    }
    finally { $reader.Dispose() }
}

function Add-TagEnvironmentSecret {
    # The data privacy server reads its connection strings from user variables with this prefix, so a terminal can print them.
    param([Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.Generic.HashSet[string]]$Set)
    foreach ($entry in [Environment]::GetEnvironmentVariables().GetEnumerator()) {
        if (-not "$($entry.Key)".StartsWith('TAG_DP_', [System.StringComparison]::OrdinalIgnoreCase)) { continue }
        Add-TagCandidate -Set $Set -Value "$($entry.Value)" -Sensitive $false -ConnectionKey $true
    }
}

function Get-TagSecretFileKind {
    [OutputType([string])]
    param([Parameter(Mandatory)][string]$Name)
    $lower = $Name.ToLowerInvariant()
    if ($lower -in @('.env', '.envrc')) { return 'env' }
    if ($lower.EndsWith('.env')) {
        if ($lower -match '(?:^|[._-])(?:example|sample|template|dist)\.env$') { return '' }
        return 'env'
    }
    if ($lower -match '^(?:web|app)\.(?:[^.]+\.)?config$') { return 'xml' }
    if ($lower.StartsWith('.env.')) {
        if ($lower -match '\.(example|sample|template|dist)$') { return '' }
        return 'env'
    }
    if ($lower -in @('appsettings.json', 'local.settings.json', 'secrets.json') -or
        ($lower.StartsWith('appsettings.') -and $lower.EndsWith('.json'))) { return 'json' }
    ''
}

function Add-TagFileSecret {
    param([Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.Generic.HashSet[string]]$Set, [Parameter(Mandatory)][string]$Path, [string]$Kind)
    $stream = $null
    try {
        $share = [System.IO.FileShare]'ReadWrite, Delete'
        $stream = [System.IO.FileStream]::new($Path, 'Open', 'Read', $share)
        if ($stream.Length -gt $script:FileByteLimit) { return }
        $text = [System.IO.StreamReader]::new($stream, [System.Text.UTF8Encoding]::new($false), $true).ReadToEnd()
        if ($Kind -eq 'env') { Add-TagEnvSecret -Set $Set -Text $text }
        elseif ($Kind -eq 'xml') { Add-TagXmlSecret -Set $Set -Text $text }
        else { Add-TagJsonSecret -Set $Set -Text $text }
    }
    catch {
        # One unreadable or malformed file must not stop the others; nothing about it is reported.
        Write-Debug 'secret-redactor skipped one file'
    }
    finally {
        if ($null -ne $stream) { $stream.Dispose() }
    }
}

function Get-TagWorkspaceSecretSet {
    param([Parameter(Mandatory)][string]$Cwd, [Parameter(Mandatory)][hashtable]$State)
    $set = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    $script:ScanState = $State
    if (-not [System.IO.Path]::IsPathFullyQualified($Cwd)) { return , $set }
    $full = [System.IO.Path]::GetFullPath($Cwd)
    $root = [System.IO.Path]::GetPathRoot($full)
    if ($root.Length -ne 3 -or $root[1] -ne ':' -or $full.Substring(3).Contains(':') -or
        [System.IO.DriveInfo]::new($root).DriveType -ne [System.IO.DriveType]::Fixed -or
        -not [System.IO.Directory]::Exists($full)) { return , $set }

    $chain = [System.Collections.Generic.List[string]]::new()
    $repository = $null
    for ($cursor = $full; $cursor; $cursor = [System.IO.Path]::GetDirectoryName($cursor)) {
        $chain.Add($cursor)
        $marker = [System.IO.Path]::Combine($cursor, '.git')
        if ([System.IO.Directory]::Exists($marker) -or [System.IO.File]::Exists($marker)) { $repository = $cursor; break }
    }

    $options = [System.IO.EnumerationOptions]::new()
    $options.AttributesToSkip = [System.IO.FileAttributes]0
    $options.IgnoreInaccessible = $true
    $visited = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $seenFiles = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $directories = 0

    # Nearest first, so the caps and the deadline cost the least relevant files: the working directory
    # tree, then its parents' own files, then the rest of the repository.
    $passes = @(@{ Start = @($full); Recurse = $true })
    if ($repository) {
        $passes += @{ Start = @($chain | Select-Object -Skip 1); Recurse = $false }
        $passes += @{ Start = @($repository); Recurse = $true }
    }
    foreach ($pass in $passes) {
        $queue = [System.Collections.Generic.Queue[object]]::new()
        foreach ($start in $pass.Start) { $queue.Enqueue(@($start, 0)) }
        while ($queue.Count -gt 0) {
            if ($State.Clock.ElapsedMilliseconds -ge $State.ScanDeadline) { $State.Incomplete = $true; return , $set }
            if ($directories -ge $script:MaxDirectories -or $seenFiles.Count -ge $script:MaxFiles) { return , $set }
            $item = $queue.Dequeue()
            $path, $depth = $item
            if ($pass.Recurse) {
                if (-not $visited.Add($path)) { continue }
                $directories++
            }
            try {
                foreach ($entry in [System.IO.DirectoryInfo]::new($path).EnumerateFileSystemInfos('*', $options)) {
                    if ($State.Clock.ElapsedMilliseconds -ge $State.ScanDeadline) { $State.Incomplete = $true; return , $set }
                    if (($entry.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
                    if ($entry -is [System.IO.DirectoryInfo]) {
                        if ($pass.Recurse -and $depth -lt $script:MaxDepth -and
                            -not $script:ExcludedDirectories.Contains($entry.Name)) {
                            $queue.Enqueue(@($entry.FullName, ($depth + 1)))
                        }
                        continue
                    }
                    $kind = Get-TagSecretFileKind -Name $entry.Name
                    if ($kind -and $seenFiles.Count -lt $script:MaxFiles -and $seenFiles.Add($entry.FullName)) {
                        Add-TagFileSecret -Set $set -Path $entry.FullName -Kind $kind
                    }
                }
            }
            catch {
                Write-Debug 'secret-redactor skipped one directory'
            }
        }
    }
    , $set
}

function Invoke-TagRedaction {
    # Finds every occurrence in the original text, longest value first, then replaces merged spans, so
    # overlapping secrets leave no fragment behind. Returns $null when nothing matched.
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$Text,
        [Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.Generic.HashSet[string]]$Secrets,
        [Parameter(Mandatory)][hashtable]$State
    )
    $spans = [System.Collections.Generic.Dictionary[int, int]]::new()
    foreach ($secret in ($Secrets | Sort-Object -Property Length -Descending)) {
        if ($State.Clock.ElapsedMilliseconds -ge $State.Deadline) { $State.Incomplete = $true; break }
        $hits = 0
        $at = $Text.IndexOf($secret, [System.StringComparison]::Ordinal)
        while ($at -ge 0) {
            $end = $at + $secret.Length
            if (-not $spans.ContainsKey($at) -or $spans[$at] -lt $end) { $spans[$at] = $end }
            if (((++$hits) % 256) -eq 0 -and $State.Clock.ElapsedMilliseconds -ge $State.Deadline) {
                $State.Incomplete = $true
                break
            }
            $at = $Text.IndexOf($secret, $at + 1, [System.StringComparison]::Ordinal)
        }
    }
    if ($spans.Count -eq 0) { return $null }

    $starts = [int[]]@($spans.Keys)
    [array]::Sort($starts)
    $builder = [System.Text.StringBuilder]::new()
    $copied = 0
    $spanStart = $starts[0]
    $spanEnd = $spans[$spanStart]
    foreach ($start in $starts) {
        if ($start -lt $spanEnd) {
            $spanEnd = [Math]::Max($spanEnd, $spans[$start])
            continue
        }
        $null = $builder.Append($Text, $copied, $spanStart - $copied).Append($script:Placeholder)
        $copied = $spanEnd
        $spanStart = $start
        $spanEnd = $spans[$start]
    }
    $null = $builder.Append($Text, $copied, $spanStart - $copied).Append($script:Placeholder)
    $null = $builder.Append($Text, $spanEnd, $Text.Length - $spanEnd)
    $builder.ToString()
}

function Test-TagExtractAccess {
    # True when a file tool read, or found text in, the extracts folder of the data privacy server.
    [OutputType([bool])]
    param([Parameter(Mandatory)]$Payload, [string]$Text, [string]$Cwd)
    $root = [System.IO.Path]::GetFullPath($script:ExtractsRoot)
    $toolArgs = [System.Text.Json.JsonElement]::new()
    $hasArgs = $Payload.TryGetProperty('toolArgs', [ref]$toolArgs)
    if ($hasArgs -and $toolArgs.ValueKind -eq [System.Text.Json.JsonValueKind]::String) {
        # Copilot's hook format also allows the arguments as JSON text. Other text holds no path to check.
        try { $toolArgs = [System.Text.Json.JsonDocument]::Parse($toolArgs.GetString()).RootElement }
        catch { $hasArgs = $false }
    }
    if ($hasArgs -and $toolArgs.ValueKind -eq [System.Text.Json.JsonValueKind]::Object) {
        foreach ($name in 'path', 'paths') {
            $value = [System.Text.Json.JsonElement]::new()
            if (-not $toolArgs.TryGetProperty($name, [ref]$value)) { continue }
            $paths = if ($value.ValueKind -eq [System.Text.Json.JsonValueKind]::Array) { @($value.EnumerateArray()) } else { @($value) }
            foreach ($path in $paths) {
                if ($path.ValueKind -ne [System.Text.Json.JsonValueKind]::String) { continue }
                $full = [System.IO.Path]::GetFullPath($path.GetString(), $Cwd)
                # Listing the folder itself shows file names only, which list_extracts shows too.
                if ($full.StartsWith($root + [System.IO.Path]::DirectorySeparatorChar, [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
            }
        }
    }
    # A search from a folder above prints the path in front of each match.
    $Payload.GetProperty('toolName').GetString() -cne 'view' -and $script:ExtractMatchRegex.IsMatch($Text)
}

function Get-TagRedactorResult {
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$EventText,
        [int]$DeadlineMilliseconds = $script:DefaultDeadline,
        [switch]$WithholdExtracts
    )
    $result = [pscustomobject]@{ Output = '{}'; Event = 'safeguard.decision'; Outcome = 'SKIPPED'; Decision = 'none'; Category = '' }
    $state = @{
        Clock = [System.Diagnostics.Stopwatch]::StartNew(); Deadline = $DeadlineMilliseconds
        ScanDeadline = [int]($DeadlineMilliseconds * 0.6); Incomplete = $false
    }
    $document = $null
    try {
        if ($EventText.Length -gt $script:InputLimit) { return $result }
        $document = [System.Text.Json.JsonDocument]::Parse($EventText)
        $payload = $document.RootElement
        $toolName = $payload.GetProperty('toolName').GetString()
        if ($toolName -cnotin @('view', 'grep', 'rg', 'powershell', 'read_powershell')) { return $result }
        $toolResult = $payload.GetProperty('toolResult')
        if ($toolResult.GetProperty('resultType').GetString() -cne 'success') { return $result }
        $textElement = $toolResult.GetProperty('textResultForLlm')
        if ($textElement.ValueKind -ne [System.Text.Json.JsonValueKind]::String) { return $result }
        $text = $textElement.GetString()
        if ($WithholdExtracts -and $toolName -cin @('view', 'grep', 'rg') -and
            (Test-TagExtractAccess -Payload $payload -Text $text -Cwd $payload.GetProperty('cwd').GetString())) {
            $result.Output = [ordered]@{
                modifiedResult = [ordered]@{ resultType = 'success'; textResultForLlm = $script:ExtractNotice }
            } | ConvertTo-Json -Depth 3 -Compress
            $result.Outcome = 'FINDING'
            $result.Decision = 'redact'
            $result.Category = 'PrivacyMode'
            return $result
        }
        $secrets = Get-TagWorkspaceSecretSet -Cwd $payload.GetProperty('cwd').GetString() -State $state
        Add-TagEnvironmentSecret -Set $secrets
        $redacted = Invoke-TagRedaction -Text $text -Secrets $secrets -State $state
        if ($null -eq $redacted -or $redacted -ceq '') {
            if (-not $state.Incomplete) { $result.Outcome = 'CLEAN' }
            return $result
        }
        $result.Output = [ordered]@{
            modifiedResult    = [ordered]@{ resultType = 'success'; textResultForLlm = $redacted }
            additionalContext = $script:Notice
        } | ConvertTo-Json -Depth 3 -Compress
        $result.Outcome = 'FINDING'
        $result.Decision = 'redact'
        $result.Category = 'Secret'
        $result
    }
    catch {
        $result.Event = 'hook.error'
        $result.Outcome = 'failed'
        $result
    }
    finally {
        if ($null -ne $document) { $document.Dispose() }
    }
}

if ($LibraryOnly) { return }

$observeClock = [System.Diagnostics.Stopwatch]::StartNew()
try { . (Join-Path $PSScriptRoot '..\the-agent-guild-observe\observe.ps1') } catch { $null = $_ }
function Send-TagObserve {
    param([string]$EventName, [string]$Outcome, [string]$Decision, [string]$Category)
    try {
        if (Get-Command Write-TagObserveEvent -ErrorAction Ignore) {
            Write-TagObserveEvent -Hook 'secret-redactor' -Event $EventName -Outcome $Outcome `
                -Decision $Decision -Category $Category -ElapsedMilliseconds $observeClock.ElapsedMilliseconds
        }
    } catch { $null = $_ }
}

$result = $null
try {
    [Console]::InputEncoding = [System.Text.UTF8Encoding]::new($false)
    [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
    $buffer = [char[]]::new(65536)
    $builder = [System.Text.StringBuilder]::new()
    while ($builder.Length -le $script:InputLimit) {
        $read = [Console]::In.Read($buffer, 0, [Math]::Min($buffer.Length, $script:InputLimit + 1 - $builder.Length))
        if ($read -eq 0) { break }
        $null = $builder.Append($buffer, 0, $read)
    }
    $privacyFlag = Join-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) 'tag-data-privacy' 'block-mssql-tool'
    $result = Get-TagRedactorResult -EventText $builder.ToString() -WithholdExtracts:([System.IO.File]::Exists($privacyFlag))
    [Console]::Out.WriteLine($result.Output)
}
catch {
    $result = $null
    [Console]::Out.WriteLine('{}')
}
if ($null -ne $result) {
    Send-TagObserve -EventName $result.Event -Outcome $result.Outcome -Decision $result.Decision -Category $result.Category
}
else {
    Send-TagObserve -EventName 'hook.error' -Outcome 'failed' -Decision 'none'
}
exit 0
