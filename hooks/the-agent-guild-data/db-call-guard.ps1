#Requires -Version 7.4
# data.db-call-guard: preToolUse guard for recognized destructive database calls.
# Described in docs/architecture.md, section 11.5. Returns deny or no decision; never allow, ask, or modified input.
[CmdletBinding()]
param([switch]$LibraryOnly)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:DbGuardInputLimit = 1048576
$script:DbGuardTextLimit = 65536
$script:DbGuardRegexTimeout = [TimeSpan]::FromMilliseconds(100)
$script:DbGuardDefaultDeadline = 1000
$script:DbGuardCategory = @{
    PrivacyMode = 'direct database access'
    Modify     = 'data-modifying SQL'
    Load       = 'data load'
    Schema     = 'schema or permission change'
    Dynamic    = 'dynamic SQL execution'
    Export     = 'data export'
    Script     = 'database script or input'
    Server     = 'server command'
    Unassessed = 'database call that could not be assessed'
}
$script:DbGuardClients = @('sqlcmd', 'osql', 'invoke-sqlcmd', 'psql', 'mysql', 'sqlite3', 'bcp', 'invoke-dbaquery', 'invoke-sqlitequery', 'sqlite-utils')
# Commands that change a database without any SQL text. Get-DbGuardWriterCategory reads their arguments.
$script:DbGuardWriters = @('write-sqltabledata', 'remove-dbadatabase', 'sqlpackage', 'dotnet', 'dotnet-ef')
$script:DbGuardWrappers = @('uv', 'poetry', 'pipenv', 'uvx')
# Single-letter options of native clients. Value: takes the rest of the argument or the next one. Attached: an
# optional value that is always joined to the letter. Other letters are switches and can be combined.
$script:DbGuardNativeOptions = @{
    sqlcmd = @{ Sql = 'Qq'; Script = 'i'; Value = 'aAcCdDhHKlmMoPsStUvVwyYz'; Attached = 'kpXLrN' }
    psql   = @{ Sql = 'c'; Script = 'f'; Value = 'dFhLopPRTUv'; Attached = '' }
    mysql  = @{ Sql = 'e'; Script = ''; Value = 'DhuPS'; Attached = 'pO#' }
}
$script:DbGuardLongOptions = @{
    sqlcmd = @{ Sql = @('--query', '--initial-query'); Script = @('--input-file') }
    psql   = @{ Sql = @('--command'); Script = @('--file') }
    mysql  = @{ Sql = @('--execute'); Script = @() }
}
# Parameters of the PowerShell clients. Position is where the SQL goes when it has no name; -1 means it needs one.
$script:DbGuardCmdletParameters = @{
    'invoke-sqlcmd'      = @{ Script = 'inputfile'; Position = 0; Switches = @('abortonerror', 'dedicatedadministratorconnection',
            'disablecommands', 'disablevariables', 'encryptconnection', 'ignoreprovidercontext', 'includesqlusererrors',
            'suppressprovidercontextwarning', 'trustservercertificate', 'verbose', 'debug') }
    'invoke-dbaquery'    = @{ Script = 'file'; Position = -1; Switches = @('singlestatement', 'messagestooutput', 'readonly', 'noexec', 'appendconnectionstring',
            'enableexception', 'verbose', 'debug') }
    'invoke-sqlitequery' = @{ Script = 'inputfile'; Position = 1; Switches = @('appenddatasource', 'verbose', 'debug') }
}
$script:DbGuardSqliteUtilsWrites = @{
    'insert' = 'Load'; 'upsert' = 'Load'; 'bulk' = 'Load'; 'insert-files' = 'Load'; 'convert' = 'Modify'
    'create-table' = 'Schema'; 'create-index' = 'Schema'; 'create-view' = 'Schema'; 'drop-table' = 'Schema'; 'drop-view' = 'Schema'
    'add-column' = 'Schema'; 'add-foreign-key' = 'Schema'; 'add-foreign-keys' = 'Schema'; 'transform' = 'Schema'
    'extract' = 'Schema'; 'duplicate' = 'Schema'; 'rename-table' = 'Schema'
}
# Names of the arguments that carry SQL in database MCP tools, and the words that say a tool changes something.
$script:DbGuardMcpSqlKeys = @('query', 'queries', 'sql', 'sql_query', 'sqlquery', 'statement', 'statements', 'command', 'script')
$script:DbGuardMcpWriteWords = @('write', 'execute', 'exec', 'insert', 'update', 'upsert', 'delete', 'drop', 'truncate', 'alter', 'merge')
$script:DbGuardDirectoryCommands = @('set-location', 'cd', 'sl', 'chdir', 'push-location', 'pushd')
$script:DbGuardReadOnlyProcedures = @(
    'sp_help', 'sp_helptext', 'sp_helpindex', 'sp_columns', 'sp_tables', 'sp_spaceused',
    'sp_databases', 'sp_who', 'sp_who2', 'sp_describe_first_result_set'
)

class DbGuardIncompleteException : System.Exception {
    DbGuardIncompleteException([string]$message) : base($message) {}
}

function ConvertTo-DbGuardRegex {
    param([Parameter(Mandatory)][string]$Pattern)
    [regex]::new($Pattern, 'IgnoreCase, Multiline, CultureInvariant', $script:DbGuardRegexTimeout)
}

$name = '(?:Q|#{1,2}[A-Za-z_][\w$]*|@[A-Za-z_]\w*|[A-Za-z_][\w$]*|\$\{?[\w:]+\}?|\{[^{}]{0,64}\}|%s|\?|:[A-Za-z_]\w*)'
$id = "$name(?:\s*\.\s*$name)*"
$start = '(?:\A|;|^)\s*'
$top = '(?:TOP\s*\([^)]*\)\s*)?'
$script:DbGuardShapes = @(
    @{ Category = 'Modify'; Regex = ConvertTo-DbGuardRegex "$start(?:DELETE\s+$top(?:FROM\s+$id|$id\s*(?:WHERE\b|;))|UPDATE\s+$top$id\s+SET\b|INSERT\s+(?:OR\s+\w+\s+)?INTO\s+$id|INSERT\s+$top$id\s*(?:\(|VALUES\b|SELECT\b|DEFAULT\b)|REPLACE\s+INTO\s+$id|MERGE\s+$top(?:INTO\s+)?$id[\s\S]{0,400}?\bUSING\b|TRUNCATE\s+TABLE\s+$id)" }
    @{ Category = 'Modify'; Regex = ConvertTo-DbGuardRegex ("$start" + 'WITH\b[\s\S]{0,2000}?\)\s*(?:DELETE|UPDATE|INSERT|MERGE)\b') }
    @{ Category = 'Load'; Regex = ConvertTo-DbGuardRegex "$start(?:BULK\s+INSERT\s+$id|COPY\s+$id(?:\s*\([^)]*\))?\s+FROM\b|LOAD\s+DATA\b)" }
    @{ Category = 'Schema'; Regex = ConvertTo-DbGuardRegex "$start(?:(?:DROP|ALTER|CREATE)\s+(?:OR\s+(?:ALTER|REPLACE)\s+)?(?:(?:UNIQUE|CLUSTERED|NONCLUSTERED|TEMP|TEMPORARY)\s+)*(?:TABLE|VIEW|INDEX|PROCEDURE|PROC|FUNCTION|TRIGGER|SCHEMA|DATABASE|USER|ROLE|LOGIN)\s+(?:IF\s+(?:NOT\s+)?EXISTS\s+)?$id|GRANT\s+[\w\s,()]+?\s+(?:ON|TO)\s|REVOKE\s+[\w\s,()]+?\s+(?:ON|FROM)\s|DENY\s+[\w\s,()]+?\s+(?:ON|TO)\s)" }
    @{ Category = 'Export'; Regex = ConvertTo-DbGuardRegex "$start(?:SELECT\b[^;]*?\bINTO\s+(?![#@])$id|COPY\s+(?:$id|\([^;]*?\))\s+TO\b)|\bINTO\s+(?:OUTFILE|DUMPFILE)\b" }
)
# Client and mssql SQL only: bare DELETE <table> ending a line, and DELETE <alias> FROM. Python literals skip them to avoid prose.
$script:DbGuardStrictShapes = @(
    @{ Category = 'Modify'; Regex = ConvertTo-DbGuardRegex "$start(?:DELETE\s+$top$id\s*$|DELETE\s+$top$id\s+FROM\b)" }
)
# T-SQL needs no separator between statements, so client and MCP SQL is also searched for whole statements anywhere.
# EXPLAIN and SHOW change nothing, and a temporary table or table variable (# or @) inside a batch is routine cleanup.
$any = '(?<![\w.@#$])(?<!\bEXPLAIN\s+(?:QUERY\s+PLAN\s+)?)(?<!\bSHOW\s+)'
$real = "(?![#@]|tempdb\s*\.)$id"
$anyTop = '(?>(?:TOP\s*(?:\([^)]*\)|\d+)\s*(?:PERCENT\s+)?)?)'
$hint = '(?:WITH\s*\([^)]*\)\s*)?'
$objects = '(?:TABLE|VIEW|INDEX|PROCEDURE|PROC|FUNCTION|TRIGGER|SCHEMA|DATABASE|USER|ROLE|LOGIN|SEQUENCE|TYPE|SYNONYM|SCHEME)'
$script:DbGuardStrictShapes += @(
    @{ Category = 'Modify'; Regex = ConvertTo-DbGuardRegex "${any}DELETE\s+$anyTop(?:FROM\s+$real|(?!FROM\b)$real\s*(?:WHERE\b|FROM\b|OUTPUT\b|WITH\s*\())" }
    @{ Category = 'Modify'; Regex = ConvertTo-DbGuardRegex "${any}UPDATE\s+(?:OR\s+\w+\s+)?$anyTop$real\s+${hint}SET\b" }
    @{ Category = 'Modify'; Regex = ConvertTo-DbGuardRegex "${any}(?:INSERT\s+(?:OR\s+\w+\s+)?${anyTop}INTO\s+$real|REPLACE\s+INTO\s+$real|INSERT\s+$anyTop(?!INTO\b)$real\s*(?:\(|(?:VALUES|SELECT|DEFAULT|EXEC|EXECUTE|OUTPUT)\b|WITH\s*\()|TRUNCATE\s+TABLE\s+$real)" }
    @{ Category = 'Modify'; Regex = ConvertTo-DbGuardRegex "${any}MERGE\s+$anyTop(?:INTO\s+)?(?!(?:JOIN|UNION)\b)$real[\s\S]{0,400}?\bUSING\b" }
    @{ Category = 'Load'; Regex = ConvertTo-DbGuardRegex "${any}BULK\s+INSERT\s+$real" }
    @{ Category = 'Schema'; Regex = ConvertTo-DbGuardRegex "${any}(?:DROP|ALTER|CREATE)\s+(?:OR\s+(?:ALTER|REPLACE)\s+)?(?:(?:UNIQUE|CLUSTERED|NONCLUSTERED|COLUMNSTORE|TEMP|TEMPORARY|EXTERNAL|VIRTUAL|PARTITION|SERVER)\s+)*$objects\s+(?>(?:IF\s+(?:NOT\s+)?EXISTS\s+)?)$real" }
    @{ Category = 'Schema'; Regex = ConvertTo-DbGuardRegex "${any}(?:ALTER\s+AUTHORIZATION\s+ON\s|(?:DISABLE|ENABLE)\s+TRIGGER\s+$name|PRAGMA\s+(?:$name\s*\.\s*)?writable_schema\s*[=(])" }
    @{ Category = 'Schema'; Regex = ConvertTo-DbGuardRegex "${any}(?:GRANT|REVOKE|DENY)\s+(?:ALL|ALTER|CONNECT|CONTROL|CREATE|DELETE|EXEC|EXECUTE|IMPERSONATE|INSERT|REFERENCES|SELECT|TAKE|UPDATE|VIEW)\b[\w\s,()]*?\s(?:ON|TO|FROM)\s" }
    @{ Category = 'Server'; Regex = ConvertTo-DbGuardRegex "${any}(?:RESTORE\s+(?:DATABASE|LOG)\s+$name|SHUTDOWN\s+WITH\s+NOWAIT\b|KILL\s+\d+|DBCC\s+\w+\s*\([^)]*\bREPAIR_)|${start}SHUTDOWN\s*(?:;|$)" }
    @{ Category = 'Export'; Regex = ConvertTo-DbGuardRegex "${any}SELECT\b[^;]*?\bINTO\s+$real\s+FROM\b" }
)
# A procedure can be called without EXEC when its name starts the batch. A plain word there is left alone.
$script:DbGuardBatchProcedureRegex = ConvertTo-DbGuardRegex '(?:\A|^[ \t]*GO[ \t\d]*$)\s*((?:sp_|xp_|usp_)\w+|(?:Q|[A-Za-z_][\w$]*)(?:\s*\.\s*(?:Q|[A-Za-z_][\w$]*)?)*\s*\.\s*(?:Q|[A-Za-z_][\w$]*))'
$script:DbGuardExecRegex = ConvertTo-DbGuardRegex ("$start" + 'EXEC(?:UTE)?\b\s*(?:\(|(?:@\w+\s*=\s*)?((?:Q|[A-Za-z_][\w$]*)(?:\s*\.\s*(?:Q|[A-Za-z_][\w$]*))*))')
# A statement that starts with a variable, as in "$q" or "USE a; $q", hides what it does. Not at the start of a
# line, because a list of columns can stand there.
$script:DbGuardUnreadRegex = ConvertTo-DbGuardRegex '(?:\A|;|^[ \t]*GO[ \t\d]*$)\s*\$[\w({]'
$script:DbGuardAnyExecRegex = ConvertTo-DbGuardRegex ($any + 'EXEC(?:UTE)?\b\s*(?:\(|(?:@\w+\s*=\s*)?((?:Q|[A-Za-z_][\w$]*)(?:\s*\.\s*(?:Q|[A-Za-z_][\w$]*))*))')
$script:DbGuardExecuteSqlRegex = ConvertTo-DbGuardRegex '\bsp_executesql\b'
$script:DbGuardDriverRegex = ConvertTo-DbGuardRegex '(?:^|[;\n])[ \t"'']*(?:import[ \t]+[\w., \t]*?\b(?:sqlite3|aiosqlite|pyodbc|pymssql|psycopg2?|mysql\.connector|sqlalchemy)\b|from[ \t]+(?:sqlite3|aiosqlite|pyodbc|pymssql|psycopg2?|mysql\.connector|sqlalchemy)\b[\w.]*[ \t]+import\b)'
$script:DbGuardConnectRegex = ConvertTo-DbGuardRegex '\bconnect\s*\(\s*(?:([''"])(.*?)\1)?'
$script:DbGuardModifyTypes = @('DELETE', 'UPDATE', 'INSERT', 'MERGE', 'TRUNCATE')
$script:DbGuardSchemaTypes = @('DROP', 'ALTER', 'CREATE', 'GRANT', 'REVOKE', 'DENY')
$script:DbGuardAttachRegex = ConvertTo-DbGuardRegex '\bATTACH\b|^\s*\.open\b'
# Only consulted after the parser has confirmed a Python invocation in an oversized or unparsable command.
$script:DbGuardDriverNameRegex = ConvertTo-DbGuardRegex '\b(?:sqlite3|aiosqlite|pyodbc|pymssql|psycopg2?|mysql\.connector|sqlalchemy)\b'
# Single-pass tokenizers: the first alternative that matches at each position wins; 'bad' marks an unterminated token.
$script:DbGuardSqlTokenRegex = ConvertTo-DbGuardRegex ('(?<lc>--[^\n]*)|(?<bc>/\*[\s\S]*?\*/)|(?<sq>''(?:''''|[^''])*'')|' +
    '(?<qi>"(?:""|[^"])*"|`(?:``|[^`])*`|\[[^\]]*\])|(?<bad>/\*|[''"`\[])')
$script:DbGuardPythonTokenRegex = ConvertTo-DbGuardRegex ('(?<c>\#[^\n]*)|(?<q>''''''|""")(?<t>(?:\\[\s\S]|(?!\k<q>)[^\\])*)\k<q>|(?<bad>''''''|""")|' +
    '''(?<s>(?:\\[\s\S]|[^''\\\n])*)''|"(?<s>(?:\\[\s\S]|[^"\\\n])*)"|(?<bad>[''"])')
$script:DbGuardEscapeRegex = ConvertTo-DbGuardRegex '\\([\s\S])'
$script:DbGuardSqlKeywordRegex = ConvertTo-DbGuardRegex '\b(?:DELETE|UPDATE|INSERT|REPLACE|MERGE|TRUNCATE|BULK|COPY|LOAD|DROP|ALTER|CREATE|GRANT|REVOKE|DENY|EXEC|EXECUTE|INTO|ATTACH)\b|sp_executesql'
$script:DbGuardPrivacyClientRegex = ConvertTo-DbGuardRegex ('\b(?:sqlcmd|osql|Invoke-Sqlcmd|bcp|psql|mysql|pyodbc|pymssql|psycopg|psycopg2|sqlalchemy|' +
    'aiosqlite|sqlite-utils|sqlpackage|Invoke-DbaQuery|Invoke-SqliteQuery|Read-SqlTableData|Read-SqlViewData|Data\.(?:SqlClient|Sqlite|Odbc|OleDb))\b')
$script:DbGuardNetTypeRegex = ConvertTo-DbGuardRegex '\bData\.(?:SqlClient|Sqlite|Odbc|OleDb)\.|^(?:Sql|Sqlite|SQLite|Odbc|OleDb)(?:Command|DataAdapter)$'
# MCP tools of database servers, by the server names people usually give them. The same list is in the hook
# registration (ci/generate_hook_registrations.py). A server with another name is not recognized.
$script:DbGuardMcpToolRegex = ConvertTo-DbGuardRegex ('^(?:mssql-.+|mcp_mssql_.+|(?:mcp_)?(?:[a-z0-9]+[-_]){0,2}' +
    '(?:azure-sql|bigquery|clickhouse|databricks|dbhub|duckdb|mariadb|mongo|mongodb|mysql|oracle|postgres|postgresql|redshift|snowflake|sqlite|sqlserver|sql-server|supabase)' +
    '(?:[-_](?:mcp|server|db))*[-_].+)$')
# The folder with cleaned extracts, which the agent should read through read_extract only.
$script:DbGuardExtractsRegex = ConvertTo-DbGuardRegex 'tag-data-privacy\b[\s\S]{0,400}?\bextracts\b'

function Assert-DbGuardTime {
    param([System.Diagnostics.Stopwatch]$Clock, [int]$Deadline)
    if ($Clock.ElapsedMilliseconds -ge $Deadline) { throw [DbGuardIncompleteException]::new('deadline') }
}

function Add-DbGuardTextBudget {
    param([hashtable]$State, [string]$Text)
    $State.TextUsed += $Text.Length
    if ($State.TextUsed -gt $script:DbGuardTextLimit) { throw [DbGuardIncompleteException]::new('text limit') }
}

function ConvertTo-DbGuardSqlSkeleton {
    # Removes comments and string literals; replaces quoted identifiers with Q. Null when unterminated.
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Sql)
    $out = [System.Text.StringBuilder]::new($Sql.Length)
    $last = 0
    foreach ($token in $script:DbGuardSqlTokenRegex.Matches($Sql)) {
        if ($token.Groups['bad'].Success) { return $null }
        $null = $out.Append($Sql, $last, $token.Index - $last)
        if ($token.Groups['bc'].Success) { $null = $out.Append(' ') }
        elseif ($token.Groups['sq'].Success) { $null = $out.Append("''") }
        elseif ($token.Groups['qi'].Success) { $null = $out.Append('Q') }
        $last = $token.Index + $token.Length
    }
    $null = $out.Append($Sql, $last, $Sql.Length - $last)
    $out.ToString()
}

function Get-DbGuardSqlCategory {
    # Returns a category key, '' for no finding, or throws when the text cannot be assessed.
    # Batch applies to SQL Server, where a procedure name can start the text.
    # Lenient applies to complete Python literals: unbalanced SQL quotes or comments there are text, not hidden SQL.
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Sql, [string[]]$QueryTypes = @(), [switch]$Lenient, [switch]$Batch)
    $skeleton = ConvertTo-DbGuardSqlSkeleton -Sql $Sql
    if ($null -eq $skeleton) {
        if (-not $Lenient) { throw [DbGuardIncompleteException]::new('unterminated SQL') }
        $skeleton = $Sql
    }
    foreach ($shape in $script:DbGuardShapes) {
        if ($shape.Regex.IsMatch($skeleton)) { return $shape.Category }
    }
    if (-not $Lenient) {
        foreach ($shape in $script:DbGuardStrictShapes) {
            if ($shape.Regex.IsMatch($skeleton)) { return $shape.Category }
        }
    }
    if (-not $Lenient -and $script:DbGuardUnreadRegex.IsMatch($skeleton)) { throw [DbGuardIncompleteException]::new('unread statement') }
    if ($script:DbGuardExecuteSqlRegex.IsMatch($skeleton)) { return 'Dynamic' }
    $execCount = 0
    $readOnlyCount = 0
    $calls = @($(if ($Lenient) { $script:DbGuardExecRegex } else { $script:DbGuardAnyExecRegex }).Matches($skeleton))
    if ($Batch) { $calls += @($script:DbGuardBatchProcedureRegex.Matches($skeleton)) }
    foreach ($match in $calls) {
        $execCount++
        if ($match.Groups[1].Length -gt 512) { return 'Dynamic' }
        $name = [string]::Concat([char[]]@($match.Groups[1].Value.ToCharArray() | Where-Object { -not [char]::IsWhiteSpace($_) }))
        $leaf = $name.ToLowerInvariant().Split('.')[-1]
        if ($match.Groups[1].Success -and $leaf -in $script:DbGuardReadOnlyProcedures) { $readOnlyCount++ }
        else { return 'Dynamic' }
    }
    foreach ($type in $QueryTypes) {
        $normalized = $type.Trim().ToUpperInvariant()
        if ($normalized -in $script:DbGuardModifyTypes) { return 'Modify' }
        if ($normalized -in $script:DbGuardSchemaTypes) { return 'Schema' }
        if ($normalized -in @('EXEC', 'EXECUTE') -and ($execCount -eq 0 -or $readOnlyCount -lt $execCount)) { return 'Dynamic' }
    }
    ''
}

function Get-DbGuardPythonLiteral {
    # Returns unescaped string literals from Python source, skipping comments. Null when unterminated.
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Code)
    $literals = [System.Collections.Generic.List[string]]::new()
    foreach ($token in $script:DbGuardPythonTokenRegex.Matches($Code)) {
        if ($token.Groups['bad'].Success) { return $null }
        if ($token.Groups['c'].Success) { continue }
        $text = if ($token.Groups['t'].Success) { $token.Groups['t'].Value } else { $token.Groups['s'].Value }
        if ($text.Contains('\')) {
            $text = $script:DbGuardEscapeRegex.Replace($text, {
                    param($m)
                    $escaped = $m.Groups[1].Value
                    if ($escaped -ceq 'n') { "`n" } elseif ($escaped -ceq 't') { "`t" } else { $escaped }
                })
        }
        $literals.Add($text)
    }
    , $literals.ToArray()
}

function Test-DbGuardDriverCode {
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Code)
    if (-not $script:DbGuardDriverRegex.IsMatch($Code)) { return $false }
    if ($script:DbGuardAttachRegex.IsMatch($Code)) { return $true }
    $connects = @($script:DbGuardConnectRegex.Matches($Code))
    if ($connects.Count -eq 0) { return $true }
    foreach ($connect in $connects) {
        if (-not $connect.Groups[2].Success -or $connect.Groups[2].Value -ne ':memory:') { return $true }
    }
    $false
}

function Get-DbGuardPythonCategory {
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Code, [hashtable]$State)
    if (-not (Test-DbGuardDriverCode -Code $Code)) { return $null }
    $State.Recognized = $true
    $State.Direct = $true
    Add-DbGuardTextBudget -State $State -Text $Code
    $literals = Get-DbGuardPythonLiteral -Code $Code
    if ($null -eq $literals) { throw [DbGuardIncompleteException]::new('unterminated Python literal') }
    foreach ($literal in $literals) {
        Assert-DbGuardTime -Clock $State.Clock -Deadline $State.Deadline
        if (-not $script:DbGuardSqlKeywordRegex.IsMatch($literal)) { continue }
        $category = Get-DbGuardSqlCategory -Sql $literal -Lenient
        if ($category) { return $category }
    }
    ''
}

function Get-DbGuardElementText {
    # Constant text of one element, or the raw remainder of the command when the argument is split.
    # Strict: a non-string argument (variable, subexpression) cannot be assessed.
    param($Command, [int]$Index, [string]$Source, [switch]$Strict)
    $elements = $Command.CommandElements
    $node = $elements[$Index]
    if ($node -is [System.Management.Automation.Language.CommandParameterAst] -and $null -ne $node.Argument) {
        $node = $node.Argument
        if ($node -is [System.Management.Automation.Language.StringConstantExpressionAst] -or
            $node -is [System.Management.Automation.Language.ExpandableStringExpressionAst]) { return $node.Value }
        if ($Strict) { throw [DbGuardIncompleteException]::new('non-constant argument') }
        return $node.Extent.Text
    }
    if ($Index -eq $elements.Count - 1 -and
        ($node -is [System.Management.Automation.Language.StringConstantExpressionAst] -or
        $node -is [System.Management.Automation.Language.ExpandableStringExpressionAst])) {
        return $node.Value
    }
    if ($Index -lt $elements.Count - 1 -and
        ($node -is [System.Management.Automation.Language.StringConstantExpressionAst] -or
        $node -is [System.Management.Automation.Language.ExpandableStringExpressionAst]) -and
        $elements[$Index + 1].Extent.StartOffset -gt $node.Extent.EndOffset) {
        return $node.Value
    }
    $end = $Command.Extent.EndOffset
    foreach ($redirection in $Command.Redirections) { $end = [Math]::Min($end, $redirection.Extent.StartOffset) }
    $raw = $Source.Substring($node.Extent.StartOffset, [Math]::Max(0, $end - $node.Extent.StartOffset)).TrimEnd()
    if ($Strict -and -not ($raw.Length -gt 0 -and ($raw[0] -eq '"' -or $raw[0] -eq "'"))) {
        throw [DbGuardIncompleteException]::new('non-constant argument')
    }
    if ($raw.Length -ge 2 -and ($raw[0] -eq '"' -or $raw[0] -eq "'")) {
        $quote = $raw[0]
        $close = $raw.LastIndexOf($quote)
        if ($close -gt 0) {
            $raw = $raw.Substring(1, $close - 1)
            if ($quote -eq '"') { $raw = $raw.Replace('\"', '"') }
        }
    }
    $raw
}

function Get-DbGuardElementValue {
    param($Element)
    if ($Element -is [System.Management.Automation.Language.StringConstantExpressionAst] -or
        $Element -is [System.Management.Automation.Language.ExpandableStringExpressionAst]) { return $Element.Value }
    if ($Element -is [System.Management.Automation.Language.CommandParameterAst]) { return '-' + $Element.ParameterName }
    $Element.Extent.Text
}

function Get-DbGuardCommandName {
    param([string]$Value)
    if (-not $Value) { return '' }
    $leaf = $Value.Split([char[]]@('\', '/'))[-1].ToLowerInvariant()
    if ($leaf.EndsWith('.exe')) { $leaf = $leaf.Substring(0, $leaf.Length - 4) }
    if ($leaf -in @('python', 'python3', 'py')) { return 'python' }
    if ($leaf.StartsWith('python3.') -and $leaf.Length -gt 8 -and $leaf.Substring(8).ToCharArray().Where({ -not [char]::IsDigit($_) }).Count -eq 0) {
        return 'python'
    }
    $leaf
}

function Read-DbGuardScript {
    # Bounded read of a .py file under cwd; returns @{ Text; Truncated } or $null when not inspectable.
    param([string]$PathText, [string]$BaseDirectory, [string]$Cwd)
    if (-not $Cwd -or -not $BaseDirectory) { return $null }
    try {
        $full = [System.IO.Path]::GetFullPath($PathText, $BaseDirectory)
        $root = [System.IO.Path]::GetFullPath($Cwd).TrimEnd('\') + '\'
    }
    catch [System.ArgumentException], [System.NotSupportedException], [System.IO.PathTooLongException] {
        return $null
    }
    if (-not $full.StartsWith($root, [System.StringComparison]::OrdinalIgnoreCase)) { return $null }
    $cursor = $root.TrimEnd('\')
    foreach ($part in $full.Substring($root.Length).Split('\', [System.StringSplitOptions]::RemoveEmptyEntries)) {
        $cursor = Join-Path $cursor $part
        $info = [System.IO.FileInfo]::new($cursor)
        if (-not $info.Exists -and -not [System.IO.Directory]::Exists($cursor)) { return $null }
        if (($info.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { return $null }
    }
    $file = [System.IO.FileInfo]::new($full)
    if (-not $file.Exists) { return $null }
    $stream = [System.IO.FileStream]::new($full, 'Open', 'Read', 'ReadWrite')
    try {
        $buffer = [byte[]]::new([Math]::Min($file.Length, $script:DbGuardTextLimit))
        $read = $stream.Read($buffer, 0, $buffer.Length)
        @{ Text = [System.Text.Encoding]::UTF8.GetString($buffer, 0, $read); Truncated = $file.Length -gt $script:DbGuardTextLimit }
    }
    finally {
        $stream.Dispose()
    }
}

function Resolve-DbGuardInvocation {
    # Normalized command name and argument offset for one CommandAst, unwrapping uv/poetry/pipenv run.
    # A '*.py' run target becomes python with the script as its first argument.
    param($Command)
    $elements = @($Command.CommandElements)
    $name = Get-DbGuardCommandName (Get-DbGuardElementValue $elements[0])
    $j = if ($name -eq 'uvx') { 1 } else { 2 }
    if ($name -notin $script:DbGuardWrappers -or $elements.Count -le $j -or
        ($name -ne 'uvx' -and (Get-DbGuardElementValue $elements[1]) -ne 'run')) {
        return @{ Name = $name; Offset = 0 }
    }
    $valueOptions = @('--with', '--with-requirements', '--python', '-p', '--project', '--directory',
        '--package', '--env-file', '--extra', '--group', '--index', '--from')
    while ($j -lt $elements.Count) {
        $option = "$(Get-DbGuardElementValue $elements[$j])"
        if (-not $option.StartsWith('-')) { break }
        $j += $(if ($option -in $valueOptions -and $j + 1 -lt $elements.Count) { 2 } else { 1 })
    }
    if ($j -ge $elements.Count) { return @{ Name = ''; Offset = 0 } }
    $target = "$(Get-DbGuardElementValue $elements[$j])"
    if ($target.EndsWith('.py', [System.StringComparison]::OrdinalIgnoreCase)) { return @{ Name = 'python'; Offset = $j - 1 } }
    @{ Name = (Get-DbGuardCommandName $target); Offset = $j }
}

function Test-DbGuardRecognizedCommand {
    # Fallback for oversized or unparsable commands: a database client invocation, or Python when the text imports a driver.
    param($Ast, [string]$Text)
    foreach ($command in $Ast.FindAll({ $args[0] -is [System.Management.Automation.Language.CommandAst] }, $true)) {
        $name = (Resolve-DbGuardInvocation -Command $command).Name
        if ($name -in $script:DbGuardClients) { return $true }
        if ($name -eq 'python' -and $script:DbGuardDriverNameRegex.IsMatch($Text)) { return $true }
    }
    $false
}

function Get-DbGuardShellCategory {
    param([Parameter(Mandatory)][string]$Source, [hashtable]$State, [string]$Cwd)
    $tokens = $null
    $errors = $null
    if ($Source.Length -gt $script:DbGuardTextLimit) {
        $head = $Source.Substring(0, $script:DbGuardTextLimit)
        $headAst = [System.Management.Automation.Language.Parser]::ParseInput($head, [ref]$tokens, [ref]$errors)
        if (Test-DbGuardRecognizedCommand -Ast $headAst -Text $head) {
            $State.Recognized = $true
            throw [DbGuardIncompleteException]::new('command too large')
        }
        return $null
    }
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($Source, [ref]$tokens, [ref]$errors)
    $baseDirectory = $Cwd
    $directoryKnown = $true
    $pipelines = $ast.FindAll({ $args[0] -is [System.Management.Automation.Language.PipelineAst] }, $true)
    foreach ($pipeline in $pipelines) {
        $elements = $pipeline.PipelineElements
        for ($p = 0; $p -lt $elements.Count; $p++) {
            Assert-DbGuardTime -Clock $State.Clock -Deadline $State.Deadline
            $command = $elements[$p]
            if ($command -isnot [System.Management.Automation.Language.CommandAst]) { continue }
            $args_ = @($command.CommandElements)
            $invocation = Resolve-DbGuardInvocation -Command $command
            $name = $invocation.Name
            $offset = $invocation.Offset
            if (-not $name) { continue }
            if ($name -in $script:DbGuardDirectoryCommands) {
                $targetIndex = 1
                if ($args_.Count -gt 2 -and $args_[1] -is [System.Management.Automation.Language.CommandParameterAst] -and
                    $args_[1].ParameterName -in @('Path', 'LiteralPath')) { $targetIndex = 2 }
                $target = if ($args_.Count -gt $targetIndex) { $args_[$targetIndex] } else { $null }
                if ($target -is [System.Management.Automation.Language.StringConstantExpressionAst] -and $baseDirectory) {
                    try { $baseDirectory = [System.IO.Path]::GetFullPath($target.Value, $baseDirectory) }
                    catch [System.ArgumentException] { $directoryKnown = $false }
                }
                else { $directoryKnown = $false }
                continue
            }
            $pipedFirst = if ($p -gt 0) { $elements[0] } else { $null }
            if ($name -in $script:DbGuardClients) {
                $State.Recognized = $true
                $category = Get-DbGuardClientCategory -Name $name -Command $command -Offset $offset -Source $Source -Piped $pipedFirst -State $State
                if ($category) { return $category }
                continue
            }
            if ($name -in $script:DbGuardWriters) {
                $category = Get-DbGuardWriterCategory -Name $name -Command $command -Offset $offset
                if ($category) {
                    $State.Recognized = $true
                    $State.Direct = $true
                    return $category
                }
                continue
            }
            if ($name -eq 'python') {
                $category = Get-DbGuardPythonInvocationCategory -Command $command -Offset $offset -Source $Source `
                    -Piped $pipedFirst -State $State -Cwd $Cwd -BaseDirectory $baseDirectory -DirectoryKnown $directoryKnown
                if ($category) { return $category }
            }
        }
    }
    $category = Get-DbGuardNetCategory -Ast $ast -Source $Source -State $State
    if ($category) { return $category }
    if ($errors.Count -gt 0 -and (Test-DbGuardRecognizedCommand -Ast $ast -Text $Source)) {
        $State.Recognized = $true
        if (-not $State.Assessed) { throw [DbGuardIncompleteException]::new('parse error') }
    }
    $null
}

function Test-DbGuardConstant {
    param($Element)
    $Element -is [System.Management.Automation.Language.StringConstantExpressionAst] -or
    $Element -is [System.Management.Automation.Language.ExpandableStringExpressionAst] -or
    $Element -is [System.Management.Automation.Language.ConstantExpressionAst]
}

function Get-DbGuardSqliteCommandCategory {
    # Category of the shell's own dot-commands, which can be shortened. Each one takes a whole line.
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Text)
    foreach ($line in $Text.Split("`n")) {
        $line = $line.Trim()
        if (-not $line.StartsWith('.')) { continue }
        $word = $line.Substring(1).Split([char[]]@(' ', "`t"))[0].ToLowerInvariant()
        if ($word.Length -lt 2) { continue }
        foreach ($command in @(@('read', 'Script'), @('shell', 'Script'), @('system', 'Script'), @('import', 'Load'), @('restore', 'Modify'))) {
            if ($command[0].StartsWith($word, [System.StringComparison]::Ordinal)) { return $command[1] }
        }
        # Output that starts with a pipe character goes to another program.
        if ($word -in @('once', 'output') -and $line.Substring($word.Length + 1).TrimStart(' ', "`t", '"', "'").StartsWith('|')) { return 'Script' }
    }
    ''
}

function Get-DbGuardSqliteStatement {
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Text)
    @($Text.Split("`n") | Where-Object { -not $_.TrimStart().StartsWith('.') }) -join "`n"
}

function Get-DbGuardNativeCategory {
    # Reads the options of sqlcmd, psql, and mysql as those programs do: a value can be joined to its option.
    # Adds the SQL to Texts. Returns 'Script' for a script file.
    param([string]$Name, $Command, [int]$Offset, [string]$Source, [System.Collections.Generic.List[string]]$Texts)
    $elements = $Command.CommandElements
    $short = $script:DbGuardNativeOptions[$Name]
    $long = $script:DbGuardLongOptions[$Name]
    $takesValue = $false
    $inQuery = $false
    for ($i = $Offset + 1; $i -lt $elements.Count; $i++) {
        $element = $elements[$i]
        # Only a parameter can hold a variable without being an expandable string, as in -Q$query.
        $isParameter = $element -is [System.Management.Automation.Language.CommandParameterAst]
        $value = if ($isParameter) { $element.Extent.Text } else { "$(Get-DbGuardElementValue $element)" }
        $isConstant = $isParameter -or (Test-DbGuardConstant $element)
        if (-not $isConstant -or $value.Length -lt 2 -or ($value[0] -ne '-' -and ($Name -ne 'sqlcmd' -or $value[0] -ne '/'))) {
            if ($Name -eq 'sqlcmd') {
                if (-not $isConstant -and -not $takesValue) { throw [DbGuardIncompleteException]::new('unread arguments') }
                if ($inQuery) { $Texts.Add((Get-DbGuardElementText -Command $Command -Index $i -Source $Source -Strict)) }
                elseif ($i -eq $Offset + 1 -and $value -eq 'query') { $inQuery = $true }
            }
            # An option takes one value, so the next argument stands on its own.
            $takesValue = $false
            continue
        }
        $takesValue = $false
        if ($value.StartsWith('--')) {
            $equals = $value.IndexOf('=')
            $option = if ($equals -gt 0) { $value.Substring(0, $equals) } else { $value }
            if ($option -cin $long.Script) { return 'Script' }
            if ($option -cin $long.Sql) {
                if ($equals -gt 0) { $Texts.Add($value.Substring($equals + 1)) }
                elseif ($i + 1 -lt $elements.Count) { $i++; $Texts.Add((Get-DbGuardElementText -Command $Command -Index $i -Source $Source -Strict)) }
            }
            else { $takesValue = $equals -lt 0 }
            continue
        }
        for ($k = 1; $k -lt $value.Length; $k++) {
            $letter = [string]$value[$k]
            $rest = $value.Substring($k + 1)
            if ($short.Script -and $short.Script.Contains($letter)) { return 'Script' }
            if ($short.Sql.Contains($letter)) {
                if ($isParameter -and $null -ne $element.Argument) {
                    $Texts.Add((Get-DbGuardElementText -Command $Command -Index $i -Source $Source -Strict))
                }
                elseif ($rest) {
                    if ($isParameter -and $rest.StartsWith('$')) { throw [DbGuardIncompleteException]::new('non-constant argument') }
                    $Texts.Add($rest)
                }
                elseif ($i + 1 -lt $elements.Count) { $i++; $Texts.Add((Get-DbGuardElementText -Command $Command -Index $i -Source $Source -Strict)) }
                break
            }
            if ($short.Attached.Contains($letter)) { break }
            if ($short.Value.Contains($letter)) { $takesValue = -not $rest; break }
        }
    }
    ''
}

function Get-DbGuardCmdletCategory {
    # Binds the parameters of a PowerShell client as PowerShell does: shortened names and positions.
    param([string]$Name, $Command, [int]$Offset, [string]$Source, [System.Collections.Generic.List[string]]$Texts)
    $elements = $Command.CommandElements
    $known = $script:DbGuardCmdletParameters[$Name]
    $position = 0
    $unread = $false
    for ($i = $Offset + 1; $i -lt $elements.Count; $i++) {
        $element = $elements[$i]
        if ($element -is [System.Management.Automation.Language.CommandParameterAst]) {
            $parameter = $element.ParameterName.ToLowerInvariant()
            if ($known.Script.StartsWith($parameter, [System.StringComparison]::Ordinal)) { return 'Script' }
            $isSql = 'query'.StartsWith($parameter, [System.StringComparison]::Ordinal)
            if ($null -ne $element.Argument) {
                if ($isSql) { $Texts.Add((Get-DbGuardElementText -Command $Command -Index $i -Source $Source -Strict)) }
                continue
            }
            if (@($known.Switches | Where-Object { $_.StartsWith($parameter, [System.StringComparison]::Ordinal) }).Count -gt 0) { continue }
            $i++
            if ($isSql -and $i -lt $elements.Count) { $Texts.Add((Get-DbGuardElementText -Command $Command -Index $i -Source $Source -Strict)) }
            continue
        }
        if ($element -is [System.Management.Automation.Language.VariableExpressionAst] -and $element.Splatted) { $unread = $true; continue }
        if ($position -eq $known.Position) { $Texts.Add((Get-DbGuardElementText -Command $Command -Index $i -Source $Source -Strict)) }
        elseif ($position -gt 0 -and (Test-DbGuardConstant $element)) { $Texts.Add("$(Get-DbGuardElementValue $element)") }
        $position++
    }
    # The query can be inside the splatted table. With a query of its own, the table can hold only other parameters.
    if ($unread -and $Texts.Count -eq 0) { throw [DbGuardIncompleteException]::new('unread arguments') }
    ''
}

function Get-DbGuardSqliteUtilsCategory {
    param($Command, [int]$Offset, [string]$Source, [System.Collections.Generic.List[string]]$Texts)
    $elements = $Command.CommandElements
    $first = $true
    for ($i = $Offset + 1; $i -lt $elements.Count; $i++) {
        if ($elements[$i] -is [System.Management.Automation.Language.CommandParameterAst]) { continue }
        $value = "$(Get-DbGuardElementValue $elements[$i])"
        if ($first -and $script:DbGuardSqliteUtilsWrites.ContainsKey($value)) { return $script:DbGuardSqliteUtilsWrites[$value] }
        if ($first -and $value -eq 'memory') { return '' }
        $first = $false
        if (Test-DbGuardConstant $elements[$i]) { $Texts.Add((Get-DbGuardElementText -Command $Command -Index $i -Source $Source)) }
    }
    ''
}

function Get-DbGuardWriterCategory {
    # Commands whose name and options alone say that they change a database.
    param([string]$Name, $Command, [int]$Offset)
    $elements = $Command.CommandElements
    $values = @(for ($i = $Offset + 1; $i -lt $elements.Count; $i++) {
            if ($elements[$i] -is [System.Management.Automation.Language.CommandParameterAst]) { $elements[$i].Extent.Text }
            else { "$(Get-DbGuardElementValue $elements[$i])" }
        })
    if ($Name -in @('write-sqltabledata', 'remove-dbadatabase')) {
        if ($values -contains '-WhatIf') { return '' }
        return $(if ($Name -eq 'write-sqltabledata') { 'Load' } else { 'Schema' })
    }
    if ($Name -eq 'sqlpackage') {
        foreach ($value in $values) {
            if ($value.Length -gt 1 -and $value[0] -in @([char]'/', [char]'-') -and
                $value.Substring(1).ToLowerInvariant() -in @('a:publish', 'action:publish')) { return 'Schema' }
        }
        return ''
    }
    $start = if ($Name -eq 'dotnet-ef') { 0 } elseif ($values.Count -gt 0 -and $values[0] -eq 'ef') { 1 } else { return '' }
    foreach ($value in $values) { if ($value -in @('--dry-run', '--help', '-h', '-?')) { return '' } }
    for ($i = $start; $i -lt $values.Count - 1; $i++) {
        if ($values[$i] -eq 'database' -and $values[$i + 1] -eq 'drop') { return 'Schema' }
    }
    ''
}

function Get-DbGuardNetCategory {
    # PowerShell that creates a .NET database object: its string literals are checked like those of Python code.
    param($Ast, [string]$Source, [hashtable]$State)
    if (-not $Source.Contains('Data.', [System.StringComparison]::OrdinalIgnoreCase) -and
        -not $Source.Contains('Sql', [System.StringComparison]::OrdinalIgnoreCase)) { return '' }
    $typeNames = @($Ast.FindAll({ $args[0] -is [System.Management.Automation.Language.TypeExpressionAst] }, $true) | ForEach-Object { $_.TypeName.FullName })
    foreach ($command in $Ast.FindAll({ $args[0] -is [System.Management.Automation.Language.CommandAst] }, $true)) {
        if ((Get-DbGuardElementValue $command.CommandElements[0]) -eq 'New-Object') {
            $typeNames += @($command.CommandElements | Select-Object -Skip 1 | ForEach-Object { "$(Get-DbGuardElementValue $_)" })
        }
    }
    if (@($typeNames | Where-Object { $script:DbGuardNetTypeRegex.IsMatch($_) }).Count -eq 0) { return '' }
    $State.Recognized = $true
    $State.Direct = $true
    foreach ($node in $Ast.FindAll({ Test-DbGuardConstant $args[0] }, $true)) {
        Assert-DbGuardTime -Clock $State.Clock -Deadline $State.Deadline
        $text = "$($node.Value)"
        if (-not $script:DbGuardSqlKeywordRegex.IsMatch($text)) { continue }
        Add-DbGuardTextBudget -State $State -Text $text
        $category = Get-DbGuardSqlCategory -Sql $text -Lenient
        if ($category) { return $category }
    }
    $State.Assessed = $true
    ''
}

function Get-DbGuardMcpSql {
    # Text of the arguments that carry SQL, also inside nested objects and lists.
    param($Value, [bool]$IsSql, [System.Collections.Generic.List[string]]$Texts, [int]$Depth = 0)
    if ($Depth -gt 6) { throw [DbGuardIncompleteException]::new('nested arguments') }
    if ($Value -is [string]) { if ($IsSql) { $Texts.Add($Value) } }
    elseif ($Value -is [System.Collections.IDictionary]) {
        foreach ($key in $Value.Keys) {
            Get-DbGuardMcpSql -Value $Value[$key] -IsSql ("$key".ToLowerInvariant() -in $script:DbGuardMcpSqlKeys) -Texts $Texts -Depth ($Depth + 1)
        }
    }
    elseif ($Value -is [System.Collections.IList]) {
        foreach ($item in $Value) { Get-DbGuardMcpSql -Value $item -IsSql $IsSql -Texts $Texts -Depth ($Depth + 1) }
    }
}

function Get-DbGuardMcpResult {
    # A database MCP tool outside privacy mode: reads stay allowed, SQL that changes something does not.
    param([string]$ToolName, [System.Collections.IDictionary]$ToolArgs, [hashtable]$State)
    $State.Recognized = $true
    $texts = [System.Collections.Generic.List[string]]::new()
    Get-DbGuardMcpSql -Value $ToolArgs -IsSql $false -Texts $texts
    foreach ($text in $texts) {
        Assert-DbGuardTime -Clock $State.Clock -Deadline $State.Deadline
        Add-DbGuardTextBudget -State $State -Text $text
        $category = Get-DbGuardSqlCategory -Sql $text -Batch
        if ($category) { return Get-DbGuardResult 'FINDING' $category }
    }
    if ($texts.Count -gt 0) { return Get-DbGuardResult 'CLEAN' }
    foreach ($word in $ToolName.ToLowerInvariant().Split([char[]]@('-', '_'))) {
        if ($word -in $script:DbGuardMcpWriteWords) { return Get-DbGuardResult 'INCONCLUSIVE-recognized' 'Unassessed' }
    }
    Get-DbGuardResult 'SKIPPED'
}

function Get-DbGuardClientCategory {
    param([string]$Name, $Command, [int]$Offset, [string]$Source, $Piped, [hashtable]$State)
    $previousDirect = $State.Direct
    $State.Direct = $true
    $elements = $Command.CommandElements
    $values = @(for ($i = $Offset; $i -lt $elements.Count; $i++) { Get-DbGuardElementValue $elements[$i] })
    if ($Name -eq 'bcp') {
        $direction = @($values | ForEach-Object { "$_".ToLowerInvariant() })
        if ($direction -contains 'out' -or $direction -contains 'queryout') { return 'Export' }
        if ($direction -contains 'in') { return 'Load' }
        $State.Assessed = $true
        return ''
    }
    $texts = [System.Collections.Generic.List[string]]::new()
    if ($Name -eq 'sqlite3') {
        $positional = 0
        $database = $null
        for ($i = $Offset + 1; $i -lt $elements.Count; $i++) {
            $value = "$(Get-DbGuardElementValue $elements[$i])"
            if ($value -ceq '-init') { return 'Script' }
            if ($value -cin @('-cmd', '-separator', '-newline', '-nullvalue') -and $i + 1 -lt $elements.Count) {
                $i++
                if ($value -ceq '-cmd') { $texts.Add((Get-DbGuardElementText -Command $Command -Index $i -Source $Source -Strict)) }
                continue
            }
            if ($value.StartsWith('-')) { continue }
            $positional++
            if ($positional -eq 1) { $database = $value; continue }
            $texts.Add((Get-DbGuardElementText -Command $Command -Index $i -Source $Source -Strict))
        }
        foreach ($text in $texts) {
            $category = Get-DbGuardSqliteCommandCategory -Text $text
            if ($category) { return $category }
        }
        $joined = $texts -join "`n"
        $inMemory = $null -eq $database -or $database -eq ':memory:'
        if ($inMemory -and $null -eq $Piped -and -not $script:DbGuardAttachRegex.IsMatch($joined)) {
            $State.Direct = $previousDirect
            $State.Assessed = $true
            return ''
        }
    }
    else {
        $arguments = @{ Command = $Command; Offset = $Offset; Source = $Source; Texts = $texts }
        $category = if ($Name -eq 'sqlite-utils') { Get-DbGuardSqliteUtilsCategory @arguments }
        elseif ($script:DbGuardCmdletParameters.ContainsKey($Name)) { Get-DbGuardCmdletCategory -Name $Name @arguments }
        else { Get-DbGuardNativeCategory -Name $(if ($Name -eq 'osql') { 'sqlcmd' } else { $Name }) @arguments }
        if ($category) { return $category }
    }
    if ($null -ne $Piped) {
        $expression = if ($Piped -is [System.Management.Automation.Language.CommandExpressionAst]) { $Piped.Expression } else { $null }
        if ($expression -is [System.Management.Automation.Language.StringConstantExpressionAst] -or
            $expression -is [System.Management.Automation.Language.ExpandableStringExpressionAst]) {
            $texts.Add($expression.Value)
            if ($Name -eq 'sqlite3') {
                $category = Get-DbGuardSqliteCommandCategory -Text $expression.Value
                if ($category) { return $category }
            }
        }
        else { return 'Script' }
    }
    $batch = $Name -in @('sqlcmd', 'osql', 'invoke-sqlcmd', 'invoke-dbaquery')
    foreach ($text in $texts) {
        Add-DbGuardTextBudget -State $State -Text $text
        $sql = if ($Name -eq 'sqlite3') { Get-DbGuardSqliteStatement -Text $text } else { $text }
        $category = Get-DbGuardSqlCategory -Sql $sql -Batch:$batch
        if ($category) { return $category }
    }
    $State.Assessed = $true
    ''
}

function Get-DbGuardPythonInvocationCategory {
    # Python has an SQLite shell of its own: python -m sqlite3 <db> <sql>.
    param($Command, [int]$Offset, [string]$Source, $Piped, [hashtable]$State, [string]$Cwd, [string]$BaseDirectory, [bool]$DirectoryKnown)
    $elements = $Command.CommandElements
    for ($i = $Offset + 1; $i -lt $elements.Count; $i++) {
        $value = "$(Get-DbGuardElementValue $elements[$i])"
        if ($value -in @('-X', '-W') -and $i + 1 -lt $elements.Count) { $i++; continue }
        if ($value -eq '-c' -and $i + 1 -lt $elements.Count) {
            $code = Get-DbGuardElementText -Command $Command -Index ($i + 1) -Source $Source
            $category = Get-DbGuardPythonCategory -Code $code -State $State
            if ($null -ne $category) { $State.Assessed = $true }
            return $category
        }
        if ($value -eq '-m') {
            if ($i + 1 -ge $elements.Count -or "$(Get-DbGuardElementValue $elements[$i + 1])" -cne 'sqlite3') { return $null }
            $State.Recognized = $true
            return Get-DbGuardClientCategory -Name 'sqlite3' -Command $Command -Offset ($i + 1) -Source $Source -Piped $Piped -State $State
        }
        if ($value -eq '-') {
            $expression = if ($Piped -is [System.Management.Automation.Language.CommandExpressionAst]) { $Piped.Expression } else { $null }
            if ($expression -is [System.Management.Automation.Language.StringConstantExpressionAst] -or
                $expression -is [System.Management.Automation.Language.ExpandableStringExpressionAst]) {
                $category = Get-DbGuardPythonCategory -Code $expression.Value -State $State
                if ($null -ne $category) { $State.Assessed = $true }
                return $category
            }
            return $null
        }
        if ($value.StartsWith('-')) { continue }
        if ($value.EndsWith('.py', [System.StringComparison]::OrdinalIgnoreCase)) {
            if (-not $DirectoryKnown) {
                $State.Recognized = $true
                throw [DbGuardIncompleteException]::new('directory changed')
            }
            $file = Read-DbGuardScript -PathText $value -BaseDirectory $BaseDirectory -Cwd $Cwd
            if ($null -eq $file) { return $null }
            if ($file.Truncated) {
                if ($script:DbGuardDriverRegex.IsMatch($file.Text)) {
                    $State.Recognized = $true
                    throw [DbGuardIncompleteException]::new('script too large')
                }
                return $null
            }
            $category = Get-DbGuardPythonCategory -Code $file.Text -State $State
            if ($null -ne $category) { $State.Assessed = $true }
            return $category
        }
        return $null
    }
    $null
}

function Get-DbGuardResult {
    param([string]$Outcome, [string]$CategoryKey = '')
    $category = if ($CategoryKey) { $script:DbGuardCategory[$CategoryKey] } else { '' }
    $decision = if ($Outcome -in @('FINDING', 'INCONCLUSIVE-recognized')) { 'deny' } else { 'none' }
    [pscustomobject]@{ Outcome = $Outcome; Category = $category; Decision = $decision; CategoryKey = $CategoryKey }
}

function Get-DbCallGuardDecision {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$EventText,
        [switch]$PrivacyMode,
        [int]$DeadlineMilliseconds = $script:DbGuardDefaultDeadline
    )
    $state = @{
        Clock = [System.Diagnostics.Stopwatch]::StartNew(); Deadline = $DeadlineMilliseconds
        Recognized = $false; Assessed = $false; Direct = $false; TextUsed = 0
    }
    try {
        if ($EventText.Length -gt $script:DbGuardInputLimit) { return Get-DbGuardResult 'INCONCLUSIVE-unrecognized' }
        try { $payload = ConvertFrom-Json -InputObject $EventText -AsHashtable -NoEnumerate -ErrorAction Stop }
        catch { return Get-DbGuardResult 'INCONCLUSIVE-unrecognized' }
        if ($payload -isnot [System.Collections.IDictionary] -or $payload['toolName'] -isnot [string]) {
            return Get-DbGuardResult 'INCONCLUSIVE-unrecognized'
        }
        $toolName = $payload['toolName']
        $toolArgs = $payload['toolArgs']
        # Copilot's hook format also allows the arguments as JSON text.
        if ($toolArgs -is [string]) { $toolArgs = ConvertFrom-Json -InputObject $toolArgs -AsHashtable -NoEnumerate -ErrorAction Stop }
        if ($toolArgs -isnot [System.Collections.IDictionary]) { return Get-DbGuardResult 'INCONCLUSIVE-unrecognized' }
        if ($PrivacyMode -and $script:DbGuardMcpToolRegex.IsMatch($toolName)) { return Get-DbGuardResult 'FINDING' 'PrivacyMode' }
        $cwd = if ($payload['cwd'] -is [string] -and [System.IO.Path]::IsPathFullyQualified($payload['cwd'])) { $payload['cwd'] } else { '' }
        if ($toolName -ceq 'mssql_run_query') {
            if ($PrivacyMode) { return Get-DbGuardResult 'FINDING' 'PrivacyMode' }
            if ($toolArgs['query'] -isnot [string]) { return Get-DbGuardResult 'INCONCLUSIVE-unrecognized' }
            $state.Recognized = $true
            Assert-DbGuardTime -Clock $state.Clock -Deadline $state.Deadline
            Add-DbGuardTextBudget -State $state -Text $toolArgs['query']
            $types = @($toolArgs['queryTypes'] | Where-Object { $_ -is [string] })
            $key = Get-DbGuardSqlCategory -Sql $toolArgs['query'] -QueryTypes $types -Batch
            if ($key) { return Get-DbGuardResult 'FINDING' $key }
            return Get-DbGuardResult 'CLEAN'
        }
        if ($script:DbGuardMcpToolRegex.IsMatch($toolName)) { return Get-DbGuardMcpResult -ToolName $toolName -ToolArgs $toolArgs -State $state }
        if ($toolName -ceq 'powershell') {
            if ($toolArgs['command'] -isnot [string]) { return Get-DbGuardResult 'INCONCLUSIVE-unrecognized' }
            if ($PrivacyMode -and ($script:DbGuardPrivacyClientRegex.IsMatch($toolArgs['command']) -or
                    $script:DbGuardExtractsRegex.IsMatch($toolArgs['command']))) {
                return Get-DbGuardResult 'FINDING' 'PrivacyMode'
            }
            $key = Get-DbGuardShellCategory -Source $toolArgs['command'] -State $state -Cwd $cwd
            if ($PrivacyMode -and $state.Direct) { return Get-DbGuardResult 'FINDING' 'PrivacyMode' }
            if ($key) { return Get-DbGuardResult 'FINDING' $key }
            if ($state.Recognized) { return Get-DbGuardResult 'CLEAN' }
            return Get-DbGuardResult 'SKIPPED'
        }
        Get-DbGuardResult 'SKIPPED'
    }
    catch [DbGuardIncompleteException], [System.Text.RegularExpressions.RegexMatchTimeoutException] {
        if ($state.Recognized) { return Get-DbGuardResult 'INCONCLUSIVE-recognized' 'Unassessed' }
        Get-DbGuardResult 'INCONCLUSIVE-unrecognized'
    }
    catch {
        if ($state.Recognized) { return Get-DbGuardResult 'INCONCLUSIVE-recognized' 'Unassessed' }
        Get-DbGuardResult 'INCONCLUSIVE-unrecognized'
    }
}

function ConvertTo-DbCallGuardOutput {
    param([Parameter(Mandatory)]$Result)
    if ($Result.Decision -ne 'deny') { return '{}' }
    $reason = if ($Result.CategoryKey -eq 'PrivacyMode') {
        'TAG data privacy mode blocks direct database access. Write the SQL with the tag-data-privacy tools and give it to the user to run. Do not retry through another tool or route.'
    }
    else {
        "TAG data safety blocked a database call ($($Result.Category)). Do not retry it through another tool or route. Show the user the exact statement, target, and impact so they can review and run it themselves."
    }
    [ordered]@{ permissionDecision = 'deny'; permissionDecisionReason = $reason } | ConvertTo-Json -Compress
}

if ($LibraryOnly) { return }

# From here on the script answers for database tools only; terminal commands go through pre-tool-guards.ps1.
$privacyMode = $false
try {
    $privacyFlag = Join-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) 'tag-data-privacy\block-mssql-tool'
    $privacyMode = Test-Path -LiteralPath $privacyFlag -PathType Leaf -ErrorAction Stop
}
catch {
    $privacyMode = $false
}

$observeClock = [System.Diagnostics.Stopwatch]::StartNew()
try { . (Join-Path $PSScriptRoot '..\the-agent-guild-observe\observe.ps1') } catch { }
function Send-TagObserve {
    param([string]$EventName, [string]$Outcome, [string]$Decision, [string]$Category)
    try {
        if (Get-Command Write-TagObserveEvent -ErrorAction Ignore) {
            Write-TagObserveEvent -Hook 'db-call-guard' -Event $EventName -Outcome $Outcome `
                -Decision $Decision -Category $Category -ElapsedMilliseconds $observeClock.ElapsedMilliseconds
        }
    } catch { }
}

$output = '{}'
$result = $null
try {
    [Console]::InputEncoding = [System.Text.UTF8Encoding]::new($false)
    [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
    $buffer = [char[]]::new(8192)
    $builder = [System.Text.StringBuilder]::new()
    while ($builder.Length -le $script:DbGuardInputLimit) {
        $read = [Console]::In.Read($buffer, 0, [Math]::Min($buffer.Length, $script:DbGuardInputLimit + 1 - $builder.Length))
        if ($read -eq 0) { break }
        $null = $builder.Append($buffer, 0, $read)
    }
    $result = Get-DbCallGuardDecision -EventText $builder.ToString() -PrivacyMode:$privacyMode
    $output = ConvertTo-DbCallGuardOutput -Result $result
}
catch {
    $output = '{}'
}
# With privacy mode on, a database call that the guard could not read is denied, not let through.
if ($privacyMode -and ($null -eq $result -or $result.Outcome -eq 'INCONCLUSIVE-unrecognized')) {
    $result = Get-DbGuardResult 'FINDING' 'PrivacyMode'
    $output = ConvertTo-DbCallGuardOutput -Result $result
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
