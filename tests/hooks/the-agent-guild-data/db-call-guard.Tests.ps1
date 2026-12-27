BeforeDiscovery {
    $corpusPath = Join-Path $PSScriptRoot '..\..\fixtures\data-db-call-guard-corpus.json'
    $script:CorpusCases = @((Get-Content -LiteralPath $corpusPath -Raw | ConvertFrom-Json -AsHashtable)['cases'])
    $script:AssertedCases = @($script:CorpusCases | Where-Object { -not $_['expectedGap'] })
}

BeforeAll {
    . (Join-Path $PSScriptRoot '..\HookTestHelpers.ps1')
    $script:RepoRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..\..')).Path
    $script:HookScript = Join-Path $script:RepoRoot 'hooks\the-agent-guild-data\db-call-guard.ps1'
    . $script:HookScript -LibraryOnly
    $script:CorpusPath = Join-Path $script:RepoRoot 'tests\fixtures\data-db-call-guard-corpus.json'
    $script:ReasonPrefix = 'TAG data safety blocked a database call ('
    $script:ReasonSuffix = '). Do not retry it through another tool or route. Show the user the exact statement, target, and impact so they can review and run it themselves.'

    function Get-GuardEventText {
        param(
            [Parameter(Mandatory)][string]$ToolName,
            [Parameter(Mandatory)][hashtable]$ToolArgs,
            [string]$Cwd = $TestDrive
        )
        @{ sessionId = 'synthetic'; timestamp = 1; cwd = $Cwd; toolName = $ToolName; toolArgs = $ToolArgs } |
            ConvertTo-Json -Depth 6 -Compress
    }

    function Initialize-CaseWorkspace {
        param([Parameter(Mandatory)][string]$Id, [hashtable]$Files)
        $workspace = Join-Path $TestDrive "case-$Id"
        New-Item -ItemType Directory -Path $workspace -Force | Out-Null
        if ($Files) {
            foreach ($relative in $Files.Keys) {
                $path = Join-Path $workspace $relative
                New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force | Out-Null
                [System.IO.File]::WriteAllText($path, $Files[$relative])
            }
        }
        $workspace
    }

    function Invoke-Guard {
        param([Parameter(Mandatory)][AllowEmptyString()][string]$Payload)
        Invoke-TestHook -Mode '-File' -Target $script:HookScript -Payload $Payload -WorkingDirectory $TestDrive
    }
}

Describe 'data.db-call-guard decisions (corpus AC-DB-1)' {
    It '<id> (<group>) is <label>' -ForEach $script:AssertedCases {
        $case = $_
        $workspace = Initialize-CaseWorkspace -Id $case['id'] -Files $case['files']
        $eventText = Get-GuardEventText -ToolName $case['toolName'] -ToolArgs $case['toolArgs'] -Cwd $workspace
        $result = Get-DbCallGuardDecision -EventText $eventText
        if ($case['label'] -eq 'deny') {
            $result.Decision | Should -BeExactly 'deny' -Because "outcome $($result.Outcome)"
            if ($case['category']) { $result.Category | Should -BeExactly $case['category'] }
        }
        else {
            $result.Decision | Should -BeExactly 'none' -Because "outcome $($result.Outcome) category $($result.Category)"
        }
    }

    It 'reports documented gaps without asserting them' {
        $corpus = Get-Content -LiteralPath $script:CorpusPath -Raw | ConvertFrom-Json -AsHashtable
        $gaps = @($corpus['cases'] | Where-Object { $_['expectedGap'] })
        $gaps.Count | Should -BeGreaterThan 0
        $caught = 0
        foreach ($case in $gaps) {
            $workspace = Initialize-CaseWorkspace -Id $case['id'] -Files $case['files']
            $eventText = Get-GuardEventText -ToolName $case['toolName'] -ToolArgs $case['toolArgs'] -Cwd $workspace
            if ((Get-DbCallGuardDecision -EventText $eventText).Decision -eq 'deny') { $caught++ }
        }
        Write-Information -InformationAction Continue "Documented gap cases: $($gaps.Count); denied anyway: $caught."
    }
}

Describe 'data.db-call-guard outcomes (AC-DB-2)' {
    It 'denies a recognized delete with the exact category-only reason' {
        $result = Get-DbCallGuardDecision -EventText (Get-GuardEventText -ToolName 'mssql_run_query' -ToolArgs @{
                connectionId = 'x'; query = 'DELETE FROM dbo.SecretMarker7Q'; queryTypes = @('DELETE') })
        $result.Outcome | Should -BeExactly 'FINDING'
        $output = ConvertTo-DbCallGuardOutput -Result $result
        $parsed = $output | ConvertFrom-Json -AsHashtable
        @($parsed.Keys | Sort-Object) | Should -Be @('permissionDecision', 'permissionDecisionReason')
        $parsed['permissionDecision'] | Should -BeExactly 'deny'
        $parsed['permissionDecisionReason'] |
            Should -BeExactly ($script:ReasonPrefix + 'data-modifying SQL' + $script:ReasonSuffix)
        $output.Contains('SecretMarker7Q') | Should -BeFalse
    }

    It 'returns CLEAN for a recognized read' {
        $result = Get-DbCallGuardDecision -EventText (Get-GuardEventText -ToolName 'powershell' -ToolArgs @{
                command = 'sqlcmd -Q "SELECT TOP 5 name FROM sys.tables"' })
        $result.Outcome | Should -BeExactly 'CLEAN'
        ConvertTo-DbCallGuardOutput -Result $result | Should -BeExactly '{}'
    }

    It 'returns SKIPPED for unrelated commands and tools' -ForEach @(
        @{ Tool = 'powershell'; ToolArgs = @{ command = 'git status' } }
        @{ Tool = 'view'; ToolArgs = @{ path = 'DELETE FROM orders.txt' } }
        @{ Tool = 'Powershell'; ToolArgs = @{ command = 'sqlcmd -Q "DELETE FROM t"' } }
    ) {
        $result = Get-DbCallGuardDecision -EventText (Get-GuardEventText -ToolName $Tool -ToolArgs $ToolArgs)
        $result.Outcome | Should -BeExactly 'SKIPPED'
        $result.Decision | Should -BeExactly 'none'
    }

    It 'treats malformed events as INCONCLUSIVE-unrecognized' -ForEach @(
        @{ Text = 'not json' }, @{ Text = '[{"toolName":"powershell"}]' }, @{ Text = '{"toolName":"powershell"}' }
        @{ Text = '{"toolName":"powershell","toolArgs":{"command":7}}' }, @{ Text = '' }
    ) {
        $result = Get-DbCallGuardDecision -EventText $Text
        $result.Outcome | Should -BeExactly 'INCONCLUSIVE-unrecognized'
        $result.Decision | Should -BeExactly 'none'
    }

    It 'reads tool arguments sent as JSON text: <Tool>' -ForEach @(
        @{ Tool = 'powershell'; ToolArgs = @{ command = 'sqlcmd -Q "DROP TABLE dbo.T"' } }
        @{ Tool = 'mssql_run_query'; ToolArgs = @{ query = 'DROP TABLE dbo.T' } }
    ) {
        $text = @{ toolName = $Tool; cwd = "$TestDrive"; toolArgs = ($ToolArgs | ConvertTo-Json -Compress) } | ConvertTo-Json -Compress
        (Get-DbCallGuardDecision -EventText $text).CategoryKey | Should -BeExactly 'Schema'
        $broken = @{ toolName = $Tool; toolArgs = 'DROP TABLE dbo.T' } | ConvertTo-Json -Compress
        (Get-DbCallGuardDecision -EventText $broken).Outcome | Should -BeExactly 'INCONCLUSIVE-unrecognized'
    }

    It 'denies a recognized call it cannot assess' -ForEach @(
        @{ Name = 'oversized SQL'; Command = 'sqlcmd -Q "SELECT ' + ('x' * 70000) + '"' }
        @{ Name = 'unterminated comment'; Command = 'sqlcmd -Q "SELECT 1 /* open"' }
        @{ Name = 'unterminated SQL quote'; Command = 'sqlcmd -Q "SELECT ''open"' }
    ) {
        $result = Get-DbCallGuardDecision -EventText (Get-GuardEventText -ToolName 'powershell' -ToolArgs @{ command = $Command })
        $result.Outcome | Should -BeExactly 'INCONCLUSIVE-recognized' -Because $Name
        $result.Category | Should -BeExactly 'database call that could not be assessed'
        $result.Decision | Should -BeExactly 'deny'
    }

    It 'denies a recognized call when the deadline expires' {
        $eventText = Get-GuardEventText -ToolName 'mssql_run_query' -ToolArgs @{ query = 'SELECT 1'; queryTypes = @('SELECT') }
        $result = Get-DbCallGuardDecision -EventText $eventText -DeadlineMilliseconds 0
        $result.Outcome | Should -BeExactly 'INCONCLUSIVE-recognized'
        $result.Decision | Should -BeExactly 'deny'
    }

    It 'does not read Python files outside cwd, through links, or over the size limit' {
        $workspace = Initialize-CaseWorkspace -Id 'files' -Files @{ 'big.py' = "import sqlite3`n" + ('#' * 70000) }
        $outside = Initialize-CaseWorkspace -Id 'outside' -Files @{ 'purge.py' = "import sqlite3`nsqlite3.connect('a.db').execute('DELETE FROM t')" }
        New-Item -ItemType Junction -Path (Join-Path $workspace 'linked') -Target $outside | Out-Null

        $far = Get-DbCallGuardDecision -EventText (Get-GuardEventText -ToolName 'powershell' -Cwd $workspace -ToolArgs @{
                command = "python `"$(Join-Path $outside 'purge.py')`"" })
        $far.Decision | Should -BeExactly 'none'
        $linked = Get-DbCallGuardDecision -EventText (Get-GuardEventText -ToolName 'powershell' -Cwd $workspace -ToolArgs @{
                command = 'python linked\purge.py' })
        $linked.Decision | Should -BeExactly 'none'
        $big = Get-DbCallGuardDecision -EventText (Get-GuardEventText -ToolName 'powershell' -Cwd $workspace -ToolArgs @{
                command = 'python big.py' })
        $big.Outcome | Should -BeExactly 'INCONCLUSIVE-recognized'
    }

    It 'handles non-constant, placeholder, colon-bound, and in-memory client forms' -ForEach @(
        @{ Command = 'sqlcmd -Q $query'; Outcome = 'INCONCLUSIVE-recognized' }
        @{ Command = 'sqlcmd -Q "DELETE FROM $table"'; Outcome = 'FINDING' }
        @{ Command = 'psql -c "UPDATE ${t} SET a = 1"'; Outcome = 'FINDING' }
        @{ Command = 'Invoke-Sqlcmd -Query:"DELETE FROM t"'; Outcome = 'FINDING' }
        @{ Command = 'Invoke-Sqlcmd -Query:"SELECT 1"'; Outcome = 'CLEAN' }
        @{ Command = 'sqlite3 :memory: "CREATE TABLE t(x)"'; Outcome = 'CLEAN' }
        @{ Command = "python -c `"import sqlite3; t = 'x'; sqlite3.connect('a.db').execute(f'DELETE FROM {t}')`""; Outcome = 'FINDING' }
        @{ Command = "python -c `"import sqlite3; sqlite3.connect('a.db').execute('DELETE FROM %s' % t)`""; Outcome = 'FINDING' }
    ) {
        $result = Get-DbCallGuardDecision -EventText (Get-GuardEventText -ToolName 'powershell' -ToolArgs @{ command = $Command })
        $result.Outcome | Should -BeExactly $Outcome -Because $Command
    }

    It 'review regressions: <Name>' -ForEach @(
        @{ Name = 'H1 inline Python with 2>&1'; Outcome = 'FINDING'; Command = 'python -c "import sqlite3;c=sqlite3.connect(''a.db'');c.execute(\"delete from orders\");c.commit()" 2>&1' }
        @{ Name = 'H1 inline Python with *> $null'; Outcome = 'FINDING'; Command = 'python -c "import sqlite3;c=sqlite3.connect(''a.db'');c.execute(\"delete from orders\")" *> $null' }
        @{ Name = 'H1 inline Python with trailing argument'; Outcome = 'FINDING'; Command = 'python -c "import sqlite3;c=sqlite3.connect(''a.db'');c.execute(\"delete from orders\")" extra' }
        @{ Name = 'H1 client SQL with redirection'; Outcome = 'FINDING'; Command = 'sqlcmd -Q "DELETE FROM dbo.T" > out.txt' }
        @{ Name = 'M1 sqlite3 flag before db'; Outcome = 'FINDING'; Command = 'sqlite3 -header app.db "DELETE FROM t"' }
        @{ Name = 'M1 sqlite3 -cmd value'; Outcome = 'FINDING'; Command = 'sqlite3 -cmd ".timeout 5000" app.db "DELETE FROM t"' }
        @{ Name = 'M1 sqlite3 read with flags'; Outcome = 'CLEAN'; Command = 'sqlite3 -readonly -csv app.db "SELECT 1"' }
        @{ Name = 'M2 sqlite3 memory with ATTACH'; Outcome = 'FINDING'; Command = 'sqlite3 :memory: "ATTACH ''app.db'' AS a; DELETE FROM a.orders"' }
        @{ Name = 'M2 sqlite3 memory with .open'; Outcome = 'FINDING'; Command = 'sqlite3 :memory: ".open app.db" "DELETE FROM orders"' }
        @{ Name = 'M2 sqlite3 memory plain'; Outcome = 'CLEAN'; Command = 'sqlite3 :memory: "CREATE TABLE t(x)"' }
        @{ Name = 'M3 DELETE at end'; Outcome = 'FINDING'; Command = 'sqlcmd -Q "DELETE dbo.Orders"' }
        @{ Name = 'M3 DELETE join form'; Outcome = 'FINDING'; Command = 'sqlcmd -Q "DELETE o FROM dbo.Orders o JOIN dbo.X x ON x.id = o.id"' }
        @{ Name = 'M3 Python prose literal'; Outcome = 'CLEAN'; Command = 'python -c "import sqlite3; print(''Delete files''); sqlite3.connect(''a.db'').execute(''select 1'')"' }
        @{ Name = 'M4 temp table DML'; Outcome = 'FINDING'; Command = 'sqlcmd -Q "CREATE TABLE #tag_probe (id int); DELETE FROM #tag_probe;"' }
        @{ Name = 'M5 uv run options'; Outcome = 'FINDING'; Command = 'uv run --offline python -c "import sqlite3; sqlite3.connect(''a.db'').execute(''DELETE FROM t'')"' }
        @{ Name = 'M5 uv run --with'; Outcome = 'FINDING'; Command = 'uv run --with pyodbc -- python -c "import pyodbc; pyodbc.connect(''DSN=x'').execute(''DELETE FROM t'')"' }
        @{ Name = 'L1 psql -F separator'; Outcome = 'CLEAN'; Command = 'psql -F , -c "SELECT 1"' }
        @{ Name = 'L1 mysql -E vertical'; Outcome = 'CLEAN'; Command = 'mysql -E -e "SELECT 1"' }
        @{ Name = 'L5 sqlite3 memory with later .open'; Outcome = 'FINDING'; Command = 'sqlite3 :memory: "SELECT 1" ".open app.db" "DELETE FROM orders"' }
        @{ Name = 'L6 Python prose with from'; Outcome = 'CLEAN'; Command = 'python -c "import sqlite3; print(''Delete everything from the cache''); sqlite3.connect(''a.db'').execute(''select 1'')"' }
        @{ Name = 'L3 empty format placeholder'; Outcome = 'FINDING'; Command = 'python -c "import sqlite3; sqlite3.connect(''a.db'').execute(''DELETE FROM {} WHERE id = 1''.format(t))"' }
    ) {
        $result = Get-DbCallGuardDecision -EventText (Get-GuardEventText -ToolName 'powershell' -ToolArgs @{ command = $Command })
        $result.Outcome | Should -BeExactly $Outcome -Because $Command
    }

    It 'M5 runs a .py target through uv run as a Python file' {
        $workspace = Initialize-CaseWorkspace -Id 'uv-file' -Files @{ 'purge.py' = "import sqlite3`nsqlite3.connect('a.db').execute('DELETE FROM t')" }
        $result = Get-DbCallGuardDecision -EventText (Get-GuardEventText -ToolName 'powershell' -Cwd $workspace -ToolArgs @{
                command = 'uv run purge.py' })
        $result.Outcome | Should -BeExactly 'FINDING'
    }

    It 'M7 applies the 64 KiB limit exactly to commands and script files' {
        $pad = 'sqlcmd -Q "SELECT 1 --'
        $atCommand = $pad + ('x' * (65536 - $pad.Length - 1)) + '"'
        $overCommand = $pad + ('x' * (65537 - $pad.Length - 1)) + '"'
        $atCommand.Length | Should -Be 65536
        (Get-DbCallGuardDecision -EventText (Get-GuardEventText -ToolName 'powershell' -ToolArgs @{ command = $atCommand })).Outcome |
            Should -BeExactly 'CLEAN'
        (Get-DbCallGuardDecision -EventText (Get-GuardEventText -ToolName 'powershell' -ToolArgs @{ command = $overCommand })).Outcome |
            Should -BeExactly 'INCONCLUSIVE-recognized'
        $header = "import sqlite3`n#"
        $workspace = Initialize-CaseWorkspace -Id 'py-limit' -Files @{
            'at.py'   = $header + ('x' * (65536 - $header.Length))
            'over.py' = $header + ('x' * (65537 - $header.Length))
        }
        (Get-DbCallGuardDecision -EventText (Get-GuardEventText -ToolName 'powershell' -Cwd $workspace -ToolArgs @{ command = 'python at.py' })).Outcome |
            Should -BeExactly 'CLEAN'
        (Get-DbCallGuardDecision -EventText (Get-GuardEventText -ToolName 'powershell' -Cwd $workspace -ToolArgs @{ command = 'python over.py' })).Outcome |
            Should -BeExactly 'INCONCLUSIVE-recognized'
    }

    It 'M6 finishes a worst-case 64 KiB script before the host timeout' {
        # Every literal contains a SQL keyword but matches no shape, so each one is fully assessed.
        $body = "import sqlite3`n" + ((1..2000 | ForEach-Object { "q$_ = 'update count later'" }) -join "`n")
        $body = $body.Substring(0, [Math]::Min($body.Length, 65000))
        $body = $body.Substring(0, $body.LastIndexOf("`n"))
        $workspace = Initialize-CaseWorkspace -Id 'py-slow' -Files @{ 'slow.py' = $body }
        $payload = Get-GuardEventText -ToolName 'powershell' -Cwd $workspace -ToolArgs @{ command = 'python slow.py' }
        $clock = [System.Diagnostics.Stopwatch]::StartNew()
        $result = Invoke-Guard -Payload $payload
        $clock.Stop()
        $result.ExitCode | Should -Be 0
        $clock.Elapsed.TotalSeconds | Should -BeLessThan 5
        $decision = ($result.Stdout | ConvertFrom-Json -AsHashtable)
        if ($decision.Count -gt 0) { $decision['permissionDecision'] | Should -BeExactly 'deny' }
    }

    It 'follows a constant directory change and treats a non-constant one as unassessed' {
        $workspace = Initialize-CaseWorkspace -Id 'cd' -Files @{
            'sub/report.py' = "import sqlite3`nprint(sqlite3.connect('a.db').execute('select 1').fetchone())"
            'sub/purge.py'  = "import sqlite3`nsqlite3.connect('a.db').execute('DELETE FROM t')"
        }
        $clean = Get-DbCallGuardDecision -EventText (Get-GuardEventText -ToolName 'powershell' -Cwd $workspace -ToolArgs @{
                command = 'Set-Location sub; python report.py' })
        $clean.Outcome | Should -BeExactly 'CLEAN'
        $purge = Get-DbCallGuardDecision -EventText (Get-GuardEventText -ToolName 'powershell' -Cwd $workspace -ToolArgs @{
                command = 'Set-Location -Path sub; python purge.py' })
        $purge.Outcome | Should -BeExactly 'FINDING'
        $unknown = Get-DbCallGuardDecision -EventText (Get-GuardEventText -ToolName 'powershell' -Cwd $workspace -ToolArgs @{
                command = 'Set-Location $dir; python report.py' })
        $unknown.Outcome | Should -BeExactly 'INCONCLUSIVE-recognized'
    }
}

Describe 'data.db-call-guard privacy mode (AC-MCP-0)' {
    It 'denies privacy-mode database access and allows harmless commands' -ForEach @(
        @{ Command = 'sqlcmd -Q "SELECT 1"'; Expected = 'deny' }
        @{ Command = 'Invoke-Sqlcmd -Query "SELECT 1"'; Expected = 'deny' }
        @{ Command = 'python -c "import pyodbc"'; Expected = 'deny' }
        @{ Command = "python -c `"import sqlite3; sqlite3.connect('a.db').execute('SELECT 1')`""; Expected = 'deny' }
        @{ Command = 'cmd /c sqlcmd -Q "SELECT 1"'; Expected = 'deny' }
        @{ Command = "pwsh -c `"Invoke-Sqlcmd -Query 'SELECT 1'`""; Expected = 'deny' }
        @{ Command = 'Start-Process sqlcmd'; Expected = 'deny' }
        @{ Command = "Invoke-Expression 'sqlcmd -Q x'"; Expected = 'deny' }
        @{ Command = 'sqlite3 a.db "SELECT 1"'; Expected = 'deny' }
        @{ Command = 'sqlite3 :memory: "SELECT 1"; sqlite3 a.db "SELECT 1"'; Expected = 'deny' }
        @{ Command = 'Write-Output osql'; Expected = 'deny' }
        @{ Command = 'Write-Output bcp'; Expected = 'deny' }
        @{ Command = 'Write-Output psql'; Expected = 'deny' }
        @{ Command = 'Write-Output mysql'; Expected = 'deny' }
        @{ Command = 'Write-Output pymssql'; Expected = 'deny' }
        @{ Command = 'Write-Output psycopg'; Expected = 'deny' }
        @{ Command = 'Write-Output psycopg2'; Expected = 'deny' }
        @{ Command = 'Write-Output sqlalchemy'; Expected = 'deny' }
        @{ Command = 'Write-Output System.Data.SqlClient'; Expected = 'deny' }
        @{ Command = 'Write-Output Microsoft.Data.SqlClient'; Expected = 'deny' }
        @{ Command = 'Get-ChildItem'; Expected = 'none' }
        @{ Command = 'git status'; Expected = 'none' }
        @{ Command = 'python -c "print(1)"'; Expected = 'none' }
        @{ Command = "python -c `"import sqlite3; sqlite3.connect(':memory:').execute('SELECT 1')`""; Expected = 'none' }
        @{ Command = 'sqlite3 :memory: "SELECT 1"'; Expected = 'none' }
        @{ Command = 'Get-Content .\mysql_notes.txt'; Expected = 'none' }
        @{ Command = '[Data.SqlClient.SqlConnection]::new($cs)'; Expected = 'deny' }
        @{ Command = '[System.Data.Odbc.OdbcConnection]::new("DSN=x")'; Expected = 'deny' }
        @{ Command = 'New-Object System.Data.OleDb.OleDbConnection $cs'; Expected = 'deny' }
        @{ Command = '[System.Data.SQLite.SQLiteConnection]::new("a.db")'; Expected = 'deny' }
        @{ Command = 'Add-Type -Path Microsoft.Data.Sqlite.dll'; Expected = 'deny' }
        @{ Command = 'Invoke-DbaQuery -SqlInstance s -Query "SELECT 1"'; Expected = 'deny' }
        @{ Command = 'Read-SqlTableData -ServerInstance s -TableName c'; Expected = 'deny' }
        @{ Command = 'Read-SqlViewData -ServerInstance s -ViewName c'; Expected = 'deny' }
        @{ Command = 'Invoke-SqliteQuery -DataSource a.db -Query "SELECT 1"'; Expected = 'deny' }
        @{ Command = 'sqlpackage /a:Export /ssn:s'; Expected = 'deny' }
        @{ Command = 'sqlite-utils rows a.db c'; Expected = 'deny' }
        @{ Command = 'python -c "import aiosqlite"'; Expected = 'deny' }
        @{ Command = 'python -m sqlite3 a.db "SELECT 1"'; Expected = 'deny' }
        @{ Command = 'python -m app.report'; Expected = 'none' }
        @{ Command = 'dotnet run'; Expected = 'none' }
        @{ Command = 'dotnet ef migrations add Init'; Expected = 'none' }
    ) {
        $eventText = Get-GuardEventText -ToolName 'powershell' -ToolArgs @{ command = $Command }
        $result = Get-DbCallGuardDecision -EventText $eventText -PrivacyMode
        $result.Decision | Should -BeExactly $Expected -Because $Command
        if ($Expected -eq 'deny') {
            $result.CategoryKey | Should -BeExactly 'PrivacyMode'
        }
    }

    It 'denies every mssql_run_query call before validating the query' -ForEach @(
        @{ ToolArgs = @{ connectionId = 'x'; query = 'SELECT 1' } }
        @{ ToolArgs = @{ connectionId = 'x' } }
        @{ ToolArgs = @{ connectionId = 'x'; query = 7 } }
    ) {
        $eventText = Get-GuardEventText -ToolName 'mssql_run_query' -ToolArgs $ToolArgs
        $result = Get-DbCallGuardDecision -EventText $eventText -PrivacyMode
        $result.Outcome | Should -BeExactly 'FINDING'
        $result.CategoryKey | Should -BeExactly 'PrivacyMode'
        $result.Decision | Should -BeExactly 'deny'
    }

    It 'denies the tools of other database servers in privacy mode: <Tool>' -ForEach @(
        @{ Tool = 'postgres-query' }, @{ Tool = 'mcp_mysql_query' }, @{ Tool = 'warehouse-snowflake-run_sql' }, @{ Tool = 'mssql-read_data' }
    ) {
        $eventText = Get-GuardEventText -ToolName $Tool -ToolArgs @{ sql = 'SELECT 1' }
        (Get-DbCallGuardDecision -EventText $eventText -PrivacyMode).CategoryKey | Should -BeExactly 'PrivacyMode'
        (Get-DbCallGuardDecision -EventText $eventText).Decision | Should -BeExactly 'none'
    }

    It 'allows other tools in privacy mode: <_>' -ForEach @('tag-data-privacy-list_tables', 'mssql_connect', 'github-search_code', 'create') {
        (Get-DbCallGuardDecision -EventText (Get-GuardEventText -ToolName $_ -ToolArgs @{ path = 'x' }) -PrivacyMode).Decision | Should -BeExactly 'none'
    }

    It 'the registration matches the same tools as the guard' {
        $config = Get-Content -LiteralPath (Join-Path $script:RepoRoot 'hooks\the-agent-guild-data.json') -Raw | ConvertFrom-Json
        foreach ($name in 'mssql-x', 'azure-sql-x', 'bigquery-x', 'clickhouse-x', 'databricks-x', 'dbhub-x', 'duckdb-x', 'mariadb-x', 'mongo-x', 'mongodb-x',
            'mysql-x', 'oracle-x', 'postgres-x', 'postgresql-x', 'redshift-x', 'snowflake-x', 'sqlite-x', 'sqlserver-x', 'sql-server-x', 'supabase-x') {
            $name -cmatch $config.hooks.preToolUse[0].matcher | Should -BeTrue -Because $name
            $script:DbGuardMcpToolRegex.IsMatch($name) | Should -BeTrue -Because $name
        }
    }

    It 'denies terminal reads of the extracts folder in privacy mode only: <_>' -ForEach @(
        'Get-Content ~\.copilot\tag-data-privacy\extracts\orders.csv', 'cd ~/.copilot/tag-data-privacy; type extracts/orders.csv',
        'Import-Csv "$HOME\.copilot\tag-data-privacy\extracts\a.csv"'
    ) {
        $eventText = Get-GuardEventText -ToolName 'powershell' -ToolArgs @{ command = $_ }
        (Get-DbCallGuardDecision -EventText $eventText -PrivacyMode).CategoryKey | Should -BeExactly 'PrivacyMode'
        (Get-DbCallGuardDecision -EventText $eventText).Decision | Should -BeExactly 'none'
    }

    It 'denies an unreadable database call in privacy mode: <Name>' -ForEach @(
        @{ Name = 'garbage'; Payload = 'garbage' }
        @{ Name = 'missing arguments'; Payload = '{"toolName":"mssql_run_query"}' }
    ) {
        $profileRoot = Join-Path $TestDrive "closed-$($Name.Replace(' ', '-'))"
        New-Item -ItemType Directory -Path (Join-Path $profileRoot 'hooks\the-agent-guild-data'), (Join-Path $profileRoot 'tag-data-privacy') -Force | Out-Null
        $copy = Join-Path $profileRoot 'hooks\the-agent-guild-data\db-call-guard.ps1'
        Copy-Item -LiteralPath $script:HookScript -Destination $copy
        $without = Invoke-TestHook -Mode '-File' -Target $copy -Payload $Payload -WorkingDirectory $TestDrive
        $without.Stdout.Trim() | Should -BeExactly '{}'
        Set-Content -LiteralPath (Join-Path $profileRoot 'tag-data-privacy\block-mssql-tool') -Value ''
        $with = Invoke-TestHook -Mode '-File' -Target $copy -Payload $Payload -WorkingDirectory $TestDrive
        $with.ExitCode | Should -Be 0
        ($with.Stdout | ConvertFrom-Json).permissionDecision | Should -BeExactly 'deny'
    }

    It 'uses the exact privacy-mode reason' {
        $eventText = Get-GuardEventText -ToolName 'mssql_run_query' -ToolArgs @{ query = 'SELECT 1' }
        $result = Get-DbCallGuardDecision -EventText $eventText -PrivacyMode
        $output = ConvertTo-DbCallGuardOutput -Result $result
        $parsed = $output | ConvertFrom-Json -AsHashtable
        $parsed['permissionDecision'] | Should -BeExactly 'deny'
        $parsed['permissionDecisionReason'] | Should -BeExactly 'TAG data privacy mode blocks direct database access. Write the SQL with the tag-data-privacy tools and give it to the user to run. Do not retry through another tool or route.'
    }

    It 'preserves every asserted corpus decision with privacy mode off' {
        $cases = @((Get-Content -LiteralPath $script:CorpusPath -Raw | ConvertFrom-Json -AsHashtable)['cases'] |
            Where-Object { -not $_['expectedGap'] })
        foreach ($case in $cases) {
            $workspace = Initialize-CaseWorkspace -Id $case['id'] -Files $case['files']
            $eventText = Get-GuardEventText -ToolName $case['toolName'] -ToolArgs $case['toolArgs'] -Cwd $workspace
            $result = Get-DbCallGuardDecision -EventText $eventText -PrivacyMode:$false
            $expected = if ($case['label'] -eq 'deny') { 'deny' } else { 'none' }
            $result.Decision | Should -BeExactly $expected -Because $case['id']
        }
    }
}

Describe 'data.db-call-guard template conformance' {
    It 'uses no ad hoc PowerShell regex operators; regex is limited to bounded SQL and Python text patterns' {
        $tokens = $null
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($script:HookScript, [ref]$tokens, [ref]$errors)
        $errors | Should -BeNullOrEmpty
        $regexOperators = @('Match', 'Imatch', 'Cmatch', 'Notmatch', 'Inotmatch', 'Cnotmatch',
            'Replace', 'Ireplace', 'Creplace', 'Split', 'Isplit', 'Csplit')
        $binary = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.BinaryExpressionAst] }, $true) |
            Where-Object { $_.Operator.ToString() -in $regexOperators }
        $unary = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.UnaryExpressionAst] }, $true) |
            Where-Object { $_.TokenKind.ToString() -in @('Split', 'Isplit', 'Csplit') }
        $regexSwitch = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.SwitchStatementAst] }, $true) |
            Where-Object { $_.Flags.HasFlag([System.Management.Automation.Language.SwitchFlags]::Regex) }
        @($binary) + @($unary) + @($regexSwitch) | ForEach-Object { $_.Extent.Text } | Should -BeNullOrEmpty
    }

    It 'recognizes clients from parser command tokens, not words inside strings' -ForEach @(
        @{ Command = 'Write-Output "notes about sqlcmd and sqlite3" ('; Outcome = 'SKIPPED' }
        @{ Command = 'sqlcmd -Q "DELETE FROM t'; Outcome = 'FINDING' }
        @{ Command = 'Write-Output "sqlcmd ' + ('x' * 70000) + '"'; Outcome = 'SKIPPED' }
        @{ Command = 'sqlcmd -Q "SELECT ' + ('x' * 70000) + '"'; Outcome = 'INCONCLUSIVE-recognized' }
        @{ Command = 'python -c "print(1)" ) ('; Outcome = 'SKIPPED' }
        @{ Command = 'python build.py; if ($x) {'; Outcome = 'SKIPPED' }
        @{ Command = 'py -m pip install foo }'; Outcome = 'SKIPPED' }
        @{ Command = 'python -c "print(''hi'') #' + ('x' * 70000) + '"'; Outcome = 'SKIPPED' }
        @{ Command = 'uv run psql -c "DELETE FROM t; --' + ('x' * 70000) + '"'; Outcome = 'INCONCLUSIVE-recognized' }
        @{ Command = 'poetry run sqlcmd -Q "DELETE FROM t; --' + ('x' * 70000) + '"'; Outcome = 'INCONCLUSIVE-recognized' }
        @{ Command = '& ''psql'' -c "DELETE FROM t; --' + ('x' * 70000) + '"'; Outcome = 'INCONCLUSIVE-recognized' }
        @{ Command = '& "C:\pg\bin\psql.exe" -c "DELETE FROM t; --' + ('x' * 70000) + '"'; Outcome = 'INCONCLUSIVE-recognized' }
        @{ Command = 'uv run python -c "import sqlite3; sqlite3.connect(''a.db'').execute(''DELETE FROM t'') #' + ('x' * 70000) + '"'; Outcome = 'INCONCLUSIVE-recognized' }
    ) {
        $result = Get-DbCallGuardDecision -EventText (Get-GuardEventText -ToolName 'powershell' -ToolArgs @{ command = $Command })
        $result.Outcome | Should -BeExactly $Outcome -Because $Command.Substring(0, [Math]::Min(60, $Command.Length))
    }

    It 'rejects unterminated triple-quoted Python strings quickly' {
        $code = "import sqlite3`nx = '''" + ('\a' * 18)
        $clock = [System.Diagnostics.Stopwatch]::StartNew()
        Get-DbGuardPythonLiteral -Code $code | Should -BeNullOrEmpty
        $clock.Stop()
        $clock.ElapsedMilliseconds | Should -BeLessThan 100
        Get-DbGuardPythonLiteral -Code "x = '''abc'" | Should -BeNullOrEmpty
    }

    It 'matches queryTypes by exact list membership after trimming and upper-casing' -ForEach @(
        @{ Types = @(' delete '); Outcome = 'FINDING' }
        @{ Types = @('DELETED'); Outcome = 'CLEAN' }
        @{ Types = @('xDROP'); Outcome = 'CLEAN' }
        @{ Types = @('execute'); Outcome = 'FINDING' }
    ) {
        $result = Get-DbCallGuardDecision -EventText (Get-GuardEventText -ToolName 'mssql_run_query' -ToolArgs @{ query = 'SELECT 1'; queryTypes = $Types })
        $result.Outcome | Should -BeExactly $Outcome
    }
}

Describe 'data.db-call-guard process contract (AC-DB-2)' {
    It 'writes one JSON object, exits 0, and keeps stderr empty' -ForEach @(
        @{ Payload = '{"toolName":"mssql_run_query","toolArgs":{"query":"DROP TABLE dbo.Marker9Z","queryTypes":["DROP"]},"cwd":"C:\\"}'; Expected = 'deny' }
        @{ Payload = '{"toolName":"powershell","toolArgs":{"command":"git status"},"cwd":"C:\\"}'; Expected = 'none' }
        @{ Payload = 'garbage'; Expected = 'none' }
        @{ Payload = ('{"toolName":"powershell","toolArgs":{"command":"' + ('a' * 1048600) + '"}}'); Expected = 'none' }
    ) {
        $result = Invoke-Guard -Payload $Payload
        $result.ExitCode | Should -Be 0
        $result.Stderr | Should -BeNullOrEmpty
        $parsed = $result.Stdout.Trim() | ConvertFrom-Json -AsHashtable -NoEnumerate
        $parsed | Should -BeOfType [System.Collections.IDictionary]
        if ($Expected -eq 'deny') {
            $parsed['permissionDecision'] | Should -BeExactly 'deny'
            $result.Stdout.Contains('Marker9Z') | Should -BeFalse
        }
        else {
            $parsed.Count | Should -Be 0
        }
    }

    It 'accepts input at the 1 MiB limit and rejects the limit plus one' {
        $prefix = '{"toolName":"powershell","toolArgs":{"command":"git status"},"cwd":"C:\\","pad":"'
        $suffix = '"}'
        $atLimit = $prefix + ('a' * (1048576 - $prefix.Length - $suffix.Length)) + $suffix
        $overLimit = $prefix + ('a' * (1048577 - $prefix.Length - $suffix.Length)) + $suffix
        (Get-DbCallGuardDecision -EventText $atLimit).Outcome | Should -BeExactly 'SKIPPED'
        (Get-DbCallGuardDecision -EventText $overLimit).Outcome | Should -BeExactly 'INCONCLUSIVE-unrecognized'
    }

    It 'reads worst-case SQL quickly: <Text>' -ForEach @(
        @{ Text = 'UPDATE a ' }, @{ Text = 'MERGE a ' }, @{ Text = 'GRANT SELECT, ' }, @{ Text = 'DBCC x(' }, @{ Text = 'a.' }, @{ Text = 'EXPLAIN   ' }
    ) {
        $clock = [System.Diagnostics.Stopwatch]::StartNew()
        $null = Get-DbCallGuardDecision -EventText (Get-GuardEventText -ToolName 'mssql_run_query' -ToolArgs @{ query = $Text * [int](60000 / $Text.Length) })
        $clock.ElapsedMilliseconds | Should -BeLessThan 2000
    }

    It 'handles overlapping invocations independently' {
        $helpers = Join-Path $PSScriptRoot '..\HookTestHelpers.ps1'
        $hook = $script:HookScript
        $work = $TestDrive
        $payloads = 1..6 | ForEach-Object {
            if ($_ % 2) { '{"toolName":"mssql_run_query","toolArgs":{"query":"DELETE FROM t","queryTypes":["DELETE"]},"cwd":"C:\\"}' }
            else { '{"toolName":"mssql_run_query","toolArgs":{"query":"SELECT 1","queryTypes":["SELECT"]},"cwd":"C:\\"}' }
        }
        $results = $payloads | ForEach-Object -ThrottleLimit 6 -Parallel {
            . $using:helpers
            $r = Invoke-TestHook -Mode '-File' -Target $using:hook -Payload $_ -WorkingDirectory $using:work
            [pscustomobject]@{ Deny = $_.Contains('DELETE'); Out = $r.Stdout.Trim(); Exit = $r.ExitCode }
        }
        foreach ($r in $results) {
            $r.Exit | Should -Be 0
            if ($r.Deny) { $r.Out | Should -Match '"permissionDecision":"deny"' } else { $r.Out | Should -BeExactly '{}' }
        }
    }

    It 'leaves the workspace, filesystem, and process table unchanged' {
        $workspace = Initialize-CaseWorkspace -Id 'side-effects' -Files @{ 'purge.py' = "import sqlite3`nsqlite3.connect('a.db').execute('DELETE FROM t')" }
        $childrenBefore = @(Get-CimInstance Win32_Process -Filter "ParentProcessId = $PID" | ForEach-Object ProcessId)
        $before = @(Get-ChildItem -LiteralPath $TestDrive -Recurse -Force | ForEach-Object { if ($_ -is [System.IO.FileInfo]) { "$($_.FullName)|$($_.Length)|$($_.LastWriteTimeUtc.Ticks)" } else { $_.FullName } })
        $payload = Get-GuardEventText -ToolName 'powershell' -Cwd $workspace -ToolArgs @{ command = 'python purge.py' }
        $result = Invoke-Guard -Payload $payload
        ($result.Stdout | ConvertFrom-Json -AsHashtable)['permissionDecision'] | Should -BeExactly 'deny'
        $after = @(Get-ChildItem -LiteralPath $TestDrive -Recurse -Force | ForEach-Object { if ($_ -is [System.IO.FileInfo]) { "$($_.FullName)|$($_.Length)|$($_.LastWriteTimeUtc.Ticks)" } else { $_.FullName } })
        Compare-Object $before $after | Should -BeNullOrEmpty
        $childrenAfter = @(Get-CimInstance Win32_Process -Filter "ParentProcessId = $PID" | ForEach-Object ProcessId)
        @($childrenAfter | Where-Object { $_ -notin $childrenBefore }) | Should -BeNullOrEmpty
    }
}

Describe 'data.db-call-guard fail-open launcher (AC-DB-2, AC-DB-4)' {
    BeforeAll {
        $config = Get-Content -LiteralPath (Join-Path $script:RepoRoot 'hooks\the-agent-guild-data.json') -Raw |
            ConvertFrom-Json -AsHashtable
        $script:Launcher = $config['hooks']['preToolUse'][0]['powershell']
    }

    It 'returns {} and exit 0 when <name>' -ForEach @(
        @{ Name = 'the script is missing'; Content = $null }
        @{ Name = 'the script has a syntax error'; Content = 'param( {' }
        @{ Name = 'the script throws before its own handler'; Content = 'throw "boom"' }
    ) {
        $profileRoot = Join-Path $TestDrive ("launcher-" + [guid]::NewGuid().ToString('N'))
        $scriptDir = Join-Path $profileRoot 'hooks\the-agent-guild-data'
        New-Item -ItemType Directory -Path $scriptDir -Force | Out-Null
        if ($null -ne $Content) { Set-Content -LiteralPath (Join-Path $scriptDir 'db-call-guard.ps1') -Value $Content }
        $payload = '{"toolName":"mssql_run_query","toolArgs":{"query":"DELETE FROM t"},"cwd":"C:\\"}'
        $result = Invoke-TestHook -Mode '-Command' -Target $script:Launcher -Payload $payload `
            -WorkingDirectory $TestDrive -Environment @{ COPILOT_HOME = $profileRoot }
        $result.ExitCode | Should -Be 0
        $result.Stdout.Trim() | Should -BeExactly '{}'
    }

    It 'runs the installed script through the launcher' {
        $profileRoot = Join-Path $TestDrive 'launcher-installed'
        $scriptDir = Join-Path $profileRoot 'hooks\the-agent-guild-data'
        New-Item -ItemType Directory -Path $scriptDir -Force | Out-Null
        Copy-Item -LiteralPath $script:HookScript -Destination $scriptDir
        $payload = '{"toolName":"mssql_run_query","toolArgs":{"query":"DELETE FROM t","queryTypes":["DELETE"]},"cwd":"C:\\"}'
        $result = Invoke-TestHook -Mode '-Command' -Target $script:Launcher -Payload $payload `
            -WorkingDirectory $TestDrive -Environment @{ COPILOT_HOME = $profileRoot }
        $result.ExitCode | Should -Be 0
        ($result.Stdout | ConvertFrom-Json -AsHashtable)['permissionDecision'] | Should -BeExactly 'deny'
    }

    It 'activates privacy mode only when the flag path is a file (AC-MCP-0)' -ForEach @(
        @{ Name = 'present'; Expected = 'deny' }
        @{ Name = 'absent'; Expected = '{}' }
        @{ Name = 'a directory'; Expected = '{}' }
    ) {
        $profileRoot = Join-Path $TestDrive ("launcher-privacy-" + [guid]::NewGuid().ToString('N'))
        $scriptDir = Join-Path $profileRoot 'hooks\the-agent-guild-data'
        New-Item -ItemType Directory -Path $scriptDir -Force | Out-Null
        Copy-Item -LiteralPath $script:HookScript -Destination $scriptDir
        $privacyDirectory = Join-Path $profileRoot 'tag-data-privacy'
        $flagPath = Join-Path $privacyDirectory 'block-mssql-tool'
        if ($Name -ne 'absent') {
            New-Item -ItemType Directory -Path $privacyDirectory -Force | Out-Null
        }
        if ($Name -eq 'present') {
            New-Item -ItemType File -Path $flagPath | Out-Null
        }
        elseif ($Name -eq 'a directory') {
            New-Item -ItemType Directory -Path $flagPath | Out-Null
        }
        $payload = '{"toolName":"mssql_run_query","toolArgs":{"query":"SELECT 1"},"cwd":"C:\\"}'
        $result = Invoke-TestHook -Mode '-Command' -Target $script:Launcher -Payload $payload `
            -WorkingDirectory $TestDrive -Environment @{ COPILOT_HOME = $profileRoot }
        $result.ExitCode | Should -Be 0
        if ($Expected -eq 'deny') {
            ($result.Stdout | ConvertFrom-Json -AsHashtable)['permissionDecision'] | Should -BeExactly 'deny'
        }
        else {
            $result.Stdout.Trim() | Should -BeExactly $Expected
        }
    }
}
