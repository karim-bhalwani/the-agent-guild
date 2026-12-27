#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }

BeforeAll {
    . (Join-Path $PSScriptRoot '..\HookTestHelpers.ps1')
    $script:Hook = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..\hooks\the-agent-guild-safety\secret-redactor.ps1')).Path
    . $script:Hook -LibraryOnly

    $script:Mark = '[REDACTED-BY-TAG]'

    # Synthetic values are assembled at run time so the repository holds no token-shaped literal.
    function New-Canary {
        param([string]$Label)
        'zz' + $Label + [guid]::NewGuid().ToString('N').Substring(0, 16)
    }

    function New-Workspace {
        param([hashtable]$Files, [switch]$Git)
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $null = [System.IO.Directory]::CreateDirectory($root)
        if ($Git) { $null = [System.IO.Directory]::CreateDirectory((Join-Path $root '.git')) }
        foreach ($relative in $Files.Keys) {
            $path = Join-Path $root $relative
            $null = [System.IO.Directory]::CreateDirectory((Split-Path $path -Parent))
            [System.IO.File]::WriteAllText($path, $Files[$relative])
        }
        $root
    }

    function New-EventText {
        param([string]$Cwd, [AllowEmptyString()][string]$Text, [string]$Tool = 'view', [string]$ResultType = 'success')
        [ordered]@{
            sessionId = 's'; timestamp = 1; cwd = $Cwd; toolName = $Tool; toolArgs = @{ path = 'x' }
            toolResult = [ordered]@{ resultType = $ResultType; textResultForLlm = $Text }
        } | ConvertTo-Json -Depth 5 -Compress
    }

    function Get-Redacted {
        param([string]$Cwd, [AllowEmptyString()][string]$Text, [string]$Tool = 'view', [string]$ResultType = 'success')
        $result = Get-TagRedactorResult -EventText (New-EventText -Cwd $Cwd -Text $Text -Tool $Tool -ResultType $ResultType)
        if ($result.Output -ceq '{}') { return $null }
        ($result.Output | ConvertFrom-Json).modifiedResult.textResultForLlm
    }

    function Invoke-Redactor {
        param([string]$Payload, [string]$WorkingDirectory, [hashtable]$Environment = @{})
        Invoke-TestHook -Mode '-File' -Target $script:Hook -Payload $Payload -WorkingDirectory $WorkingDirectory `
            -Environment $Environment -TimeoutSeconds 20
    }
}

Describe 'secret-redactor key and value rules' {
    It 'treats <Key> as sensitive' -ForEach @(
        @{ Key = 'DB_PASSWORD' }, @{ Key = 'GITHUB_TOKEN' }, @{ Key = 'AWS_ACCESS_KEY_ID' }
        @{ Key = 'AWS_SECRET_ACCESS_KEY' }, @{ Key = 'ApiKey' }, @{ Key = 'api-key' }, @{ Key = 'apikey' }
        @{ Key = 'ClientSecret' }, @{ Key = 'privateKey' }, @{ Key = 'Storage.AccountKey' }, @{ Key = 'SasToken' }
        @{ Key = 'Smtp:Pwd' }, @{ Key = 'PGPASSWORD' }, @{ Key = 'ConnectionStrings' }, @{ Key = 'APIKey2' }
        @{ Key = 'credentials' }, @{ Key = 'DB_PASS' }, @{ Key = 'smtpPass' }, @{ Key = 'DB_PW' }, @{ Key = 'PASSCODE' }
        @{ Key = 'GITHUB_PAT' }, @{ Key = 'PAT' }
    ) {
        Test-TagSensitiveKey -Key $Key | Should -BeTrue
    }

    It 'does not treat <Key> as sensitive' -ForEach @(
        @{ Key = 'Key' }, @{ Key = 'PartitionKey' }, @{ Key = 'APP_ENV' }, @{ Key = 'LOG_LEVEL' }
        @{ Key = 'Tokenizer' }, @{ Key = 'SecretName' }, @{ Key = 'TokenEndpoint' }, @{ Key = 'PasswordFile' }
        @{ Key = 'Sassy' }, @{ Key = 'AWS_REGION' }, @{ Key = 'PASS_COUNT' }, @{ Key = 'PATH' }, @{ Key = 'COMPASS' }
        @{ Key = 'FIRST_PASS' }, @{ Key = 'AUTH_TYPE' }, @{ Key = 'PATTERN' }
    ) {
        Test-TagSensitiveKey -Key $Key | Should -BeFalse
    }

    It 'ignores the non-secret value <Value>' -ForEach @(
        @{ Value = '' }, @{ Value = 'abc12' }, @{ Value = '${DB_PASSWORD}' }, @{ Value = '<your password>' }
        @{ Value = '%DB_PASSWORD%' }, @{ Value = 'changeme' }, @{ Value = 'your-api-key-here' }, @{ Value = 'true' }
        @{ Value = 'False' }, @{ Value = '123456789' }, @{ Value = '********' }, @{ Value = '[REDACTED-BY-TAG]' }
    ) {
        Test-TagPlaceholderValue -Value $Value | Should -BeTrue
    }
}

Describe 'secret-redactor secret sources' {
    BeforeAll {
        function Get-SecretSet {
            param([string]$Text, [string]$Kind = 'env')
            $set = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
            if ($Kind -eq 'xml') { Add-TagXmlSecret -Set $set -Text $Text } else { Add-TagEnvSecret -Set $set -Text $Text }
            , $set
        }
        $script:Generated = 'q7' + [guid]::NewGuid().ToString('N')
        $script:GitHub = 'gh' + 'p_' + ('aB3' * 12)
    }

    It 'learns the value of <Line>' -ForEach @(
        @{ Line = 'DB_PASS=zz-hunter-one'; Value = 'zz-hunter-one' }, @{ Line = 'DB_PW=zz-hunter-one'; Value = 'zz-hunter-one' }
        @{ Line = 'DB_PASSWORD=84729103'; Value = '84729103' }, @{ Line = 'CARD_PIN=847291'; Value = '847291' }
        @{ Line = 'DB=Server=s;Pwd=84729103;Database=d'; Value = '84729103' }
        @{ Line = 'ENCRYPTION_KEY=QwErTyUiOpAsDfGhJk'; Value = 'QwErTyUiOpAsDfGhJk' }
    ) {
        (Get-SecretSet $Line).Contains($Value) | Should -BeTrue
    }

    It 'learns a generated value of <Name>' -ForEach @(
        @{ Name = 'DB_AUTH' }, @{ Name = 'ENCRYPTION_SALT' }, @{ Name = 'JWT_SIGNING' }, @{ Name = 'SESSION_COOKIE' }
    ) {
        (Get-SecretSet "$Name=$($script:Generated)").Contains($script:Generated) | Should -BeTrue
    }

    It 'learns the generated part of a webhook address, and a known token under any name' {
        (Get-SecretSet "SLACK_WEBHOOK_URL=https://hooks.example.test/services/T1/$($script:Generated)").Contains($script:Generated) | Should -BeTrue
        (Get-SecretSet "SOMETHING=$($script:GitHub)").Contains($script:GitHub) | Should -BeTrue
    }

    It 'learns nothing from <Line>' -ForEach @(
        @{ Line = 'PORT=5432' }, @{ Line = 'TIMEOUT=30000000' }, @{ Line = 'AUTH_ENABLED=true' }, @{ Line = 'AUTH_TYPE=oauth' }
        @{ Line = 'PASS_COUNT=1234567' }, @{ Line = 'DB_PASSWORD=11111111' }, @{ Line = 'DB_PASSWORD=changeme' }, @{ Line = 'GPIO_PIN=17' }
        @{ Line = 'AUTH_DOMAIN=tenant1.eu.auth.example.test' }, @{ Line = 'SORT_KEY=CustomerIdentifierName' }
        @{ Line = 'WEBHOOK_URL=https://example.test/hooks/build' }, @{ Line = 'JWT_SIGNING=HS256' }, @{ Line = 'COOKIE_DOMAIN=example.test' }
    ) {
        (Get-SecretSet $Line).Count | Should -Be 0
    }

    It 'reads <Name> as <Kind>' -ForEach @(
        @{ Name = 'prod.env'; Kind = 'env' }, @{ Name = '.envrc'; Kind = 'env' }, @{ Name = 'web.config'; Kind = 'xml' }
        @{ Name = 'App.config'; Kind = 'xml' }, @{ Name = 'Web.Release.config'; Kind = 'xml' }, @{ Name = 'example.env'; Kind = '' }
        @{ Name = 'packages.config'; Kind = '' }, @{ Name = 'env'; Kind = '' }
    ) {
        Get-TagSecretFileKind -Name $Name | Should -BeExactly $Kind
    }

    It 'learns the secrets of a .NET configuration file and nothing else' {
        $set = Get-SecretSet -Kind 'xml' -Text @'
<?xml version="1.0"?>
<!DOCTYPE configuration [<!ENTITY x SYSTEM "file:///nope">]>
<configuration>
  <connectionStrings>
    <add name="Shop" connectionString="Server=s;Database=ShopDatabase;User Id=shop_user;Password=zz&amp;connection1" />
    <add name="Trusted" connectionString="Server=trusted-server;Integrated Security=true" />
  </connectionStrings>
  <appSettings><add key="ApiKey" value="zz-api-value-2" /><add key="PageTitle" value="Welcome everybody" /></appSettings>
  <system.net><mailSettings><smtp><network userName="mailuser" password="zz-smtp-value-3" /></smtp></mailSettings></system.net>
  <applicationSettings><setting name="ServicePassword"><value>zz-setting-value-4</value></setting></applicationSettings>
</configuration>
'@
        foreach ($value in 'zz&connection1', 'zz&amp;connection1', 'zz-api-value-2', 'zz-smtp-value-3', 'zz-setting-value-4') { $set.Contains($value) | Should -BeTrue -Because $value }
        foreach ($value in 'Welcome everybody', 'ShopDatabase', 'shop_user', 'mailuser') { $set.Contains($value) | Should -BeFalse -Because $value }
        @($set | Where-Object { $_ -like '*trusted-server*' }).Count | Should -Be 0
    }

    It 'masks a database password that the data privacy server reads from the environment' {
        $value = New-Canary 'env'
        $root = New-Workspace -Files @{ 'a.txt' = 'a' }
        $env:TAG_DP_TESTONLY_CONNECTION = "Driver={ODBC Driver 18 for SQL Server};Server=s;Database=ShopDatabase;Uid=u;Pwd=$value;Encrypt=yes"
        try {
            $text = Get-Redacted -Cwd $root -Tool 'powershell' -Text "TAG_DP_TESTONLY_CONNECTION  $($env:TAG_DP_TESTONLY_CONNECTION)"
        }
        finally { Remove-Item Env:TAG_DP_TESTONLY_CONNECTION }
        $text.Contains($value) | Should -BeFalse
        $text.Contains('Database=ShopDatabase') | Should -BeTrue
    }
}

Describe 'secret-redactor leak routes' {
    BeforeAll {
        $script:Db = New-Canary 'db'
        $script:Token = New-Canary 'tok'
        $script:Connection = "Host=localhost;Database=shop_dev;Username=shop_app;Password=$($script:Db)"
        $script:Development = "{`n  `"ConnectionStrings`": {`n    `"Default`": `"$($script:Connection)`"`n  }`n}`n"
        $script:Root = New-Workspace -Git -Files @{
            'appsettings.Development.json' = $script:Development
            '.env'                         = "APP_ENV=Development`nLOG_LEVEL=debug`nexport GITHUB_TOKEN=`"$($script:Token)`" # local`n"
        }
    }

    It 'redacts view output and keeps key names and non-secret parts' {
        $text = Get-Redacted -Cwd $script:Root -Text "1. $($script:Development)"
        $text | Should -Not -BeLike "*$($script:Db)*"
        $text | Should -BeLike "*ConnectionStrings*Host=localhost;Database=shop_dev;Username=shop_app;Password=``[REDACTED-BY-TAG``]*"
    }

    It 'redacts a wildcard grep result that never names the file in the call' {
        $text = Get-Redacted -Cwd $script:Root -Tool 'grep' -Text "./appsettings.Development.json:3: `"Default`": `"$($script:Connection)`""
        $text | Should -Not -BeLike "*$($script:Db)*"
        $text | Should -BeLike '*appsettings.Development.json:3*'
    }

    It 'redacts a failed partial mask that still contains the value' {
        $text = Get-Redacted -Cwd $script:Root -Tool 'powershell' -Text "Default: Host=localhost;Password=$($script:Db) (masked: ****)"
        $text | Should -BeExactly "Default: Host=localhost;Password=$($script:Mark) (masked: ****)"
    }

    It 'redacts rg output with several secrets and repeated occurrences' {
        Get-Redacted -Cwd $script:Root -Tool 'read_powershell' -Text $script:Token | Should -BeExactly $script:Mark
        $text = Get-Redacted -Cwd $script:Root -Tool 'rg' -Text "$($script:Token)|$($script:Db)`n$($script:Token)"
        $text | Should -BeExactly "$($script:Mark)|$($script:Mark)`n$($script:Mark)"
    }

    It 'returns a fixed message with no key, path or value' {
        $result = Get-TagRedactorResult -EventText (New-EventText -Cwd $script:Root -Text $script:Token)
        $output = $result.Output | ConvertFrom-Json
        $output.modifiedResult.resultType | Should -BeExactly 'success'
        $output.additionalContext | Should -BeLike '*TAG*'
        $output.additionalContext | Should -BeLike '*ask the user*'
        $output.additionalContext | Should -BeLike '*targeted edits*'
        $output.additionalContext | Should -Not -BeLike '*GITHUB*'
        $output.additionalContext | Should -Not -BeLike "*$($script:Token)*"
        $result.Outcome | Should -BeExactly 'FINDING'
    }

    It 'returns exactly {} for clean output' {
        $result = Get-TagRedactorResult -EventText (New-EventText -Cwd $script:Root -Text 'Development debug nothing here')
        $result.Output | Should -BeExactly '{}'
        $result.Outcome | Should -BeExactly 'CLEAN'
    }

    It 'ignores <Name>' -ForEach @(
        @{ Name = 'unrelated tools'; Tool = 'edit'; ResultType = 'success' }
        @{ Name = 'failure results'; Tool = 'view'; ResultType = 'failure' }
        @{ Name = 'denied results'; Tool = 'powershell'; ResultType = 'denied' }
    ) {
        $result = Get-TagRedactorResult -EventText (New-EventText -Cwd $script:Root -Text $script:Token -Tool $Tool -ResultType $ResultType)
        $result.Output | Should -BeExactly '{}'
        $result.Outcome | Should -BeExactly 'SKIPPED'
    }

    It 'returns {} for the malformed event <Event>' -ForEach @(
        @{ Event = '' }, @{ Event = 'not json' }, @{ Event = '[]' }, @{ Event = '{}' }, @{ Event = '{"toolName":"view"}' }
        @{ Event = '{"toolName":"view","cwd":"C:\\","toolResult":{"resultType":"success","textResultForLlm":5}}' }
        @{ Event = '{"toolName":"view","cwd":"relative","toolResult":{"resultType":"success","textResultForLlm":"x"}}' }
        @{ Event = '{"toolName":"view","cwd":"\\\\server\\share","toolResult":{"resultType":"success","textResultForLlm":"x"}}' }
    ) {
        (Get-TagRedactorResult -EventText $Event).Output | Should -BeExactly '{}'
    }

    It 'returns {} over the input cap' {
        $payload = New-EventText -Cwd $script:Root -Text ($script:Token + ('a' * (4 * 1024 * 1024)))
        (Get-TagRedactorResult -EventText $payload).Output | Should -BeExactly '{}'
    }
}

Describe 'secret-redactor secret sources' {
    It 'redacts JSON-escaped, URL-encoded and raw variants' {
        $value = (New-Canary 'esc') + 'a"b\c d/+&é'
        $json = [ordered]@{ ApiKey = $value } | ConvertTo-Json
        $root = New-Workspace -Files @{ 'secrets.json' = $json }
        $escaped = ($value | ConvertTo-Json).Trim('"')
        $encoded = [uri]::EscapeDataString($value)
        $text = Get-Redacted -Cwd $root -Text "$value|$escaped|$encoded"
        $text | Should -BeExactly "$($script:Mark)|$($script:Mark)|$($script:Mark)"
    }

    It 'handles Unicode paths, values and surrounding text' {
        $value = (New-Canary 'uni') + 'żółć-秘密'
        $root = New-Workspace -Files @{ 'ünï 秘\.env' = "DB_PASSWORD=$value`n" }
        $cwd = Join-Path $root 'ünï 秘'
        Get-Redacted -Cwd $cwd -Text "⚑ $value ⚑ 😀" | Should -BeExactly "⚑ $($script:Mark) ⚑ 😀"
    }

    It 'covers overlapping and nested values without leaving fragments' {
        $head = New-Canary 'head'
        $middle = New-Canary 'mid'
        $tail = New-Canary 'tail'
        $root = New-Workspace -Files @{ '.env' = "A_TOKEN=$head$middle`nB_TOKEN=$middle$tail`nC_TOKEN=$middle`n" }
        Get-Redacted -Cwd $root -Text "<$head$middle$tail> $middle" | Should -BeExactly "<$($script:Mark)> $($script:Mark)"
    }

    It 'extracts <Name> connection secrets under any key' -ForEach @(
        @{ Name = 'Pwd'; Format = 'Server=db;Uid=u;Pwd={0};' }
        @{ Name = 'AccountKey'; Format = 'DefaultEndpointsProtocol=https;AccountName=a;AccountKey={0};EndpointSuffix=x' }
        @{ Name = 'SharedAccessKey'; Format = 'Endpoint=sb://x/;SharedAccessKeyName=n;SharedAccessKey={0}' }
        @{ Name = 'SharedSecret'; Format = 'Endpoint=x;SharedSecret={0}' }
        @{ Name = 'quoted Password'; Format = 'Server=db;Password="{0}";Timeout=1' }
        @{ Name = 'URI userinfo'; Format = 'postgres://shop:{0}@localhost:5432/db' }
        @{ Name = 'App Configuration Secret'; Format = 'Endpoint=https://x.example;Id=abc;Secret={0}' }
        @{ Name = 'Communication Services accesskey'; Format = 'endpoint=https://x.example/;accesskey={0}' }
        @{ Name = 'comma separated'; Format = 'host:6380,password={0},ssl=True' }
    ) {
        $value = (New-Canary 'conn') + '='
        if ($Name -eq 'URI userinfo') { $value = $value.TrimEnd('=') }
        $root = New-Workspace -Files @{ 'local.settings.json' = (@{ Values = @{ Storage = ($Format -f $value) } } | ConvertTo-Json) }
        Get-Redacted -Cwd $root -Text "got $value end" | Should -BeExactly "got $($script:Mark) end"
    }

    It 'redacts a random-looking value under a plain key name: <Name>' -ForEach @(
        @{ Name = 'Jwt:Key'; File = 'appsettings.json'; Format = '{{"Jwt":{{"Key":"{0}"}}}}' }
        @{ Name = 'STRIPE_KEY'; File = '.env'; Format = 'STRIPE_KEY={0}' }
    ) {
        $value = (New-Canary 'key') + '0123456789'
        $root = New-Workspace -Files @{ $File = ($Format -f $value) }
        Get-Redacted -Cwd $root -Text "got $value end" | Should -BeExactly "got $($script:Mark) end"
    }

    It 'leaves ordinary words alone' {
        $root = New-Workspace -Files @{
            '.env'         = "DATABASE_URL=postgresql://postgres:postgres@localhost:5432/app`nMQ_URL=amqp://shopuser:shopuser@localhost/`nSECRET_PROVIDER=keyvault`nSORT_KEY=created_at_2024_01_01`nSTRIPE_PUBLISHABLE_KEY=pubvalue0123456789abc`n"
            'secrets.json' = '{"Tokens":{"Issuer":"https://app.example.com","Audience":"my-web-app"}}'
        }
        $text = 'image: postgres:16, postgresql driver, shopuser, az keyvault list, created_at_2024_01_01, pubvalue0123456789abc, my-web-app/package.json, https://app.example.com'
        Get-Redacted -Cwd $root -Text $text | Should -BeNullOrEmpty
    }

    It 'still masks the values it collected when a secret file is too large to finish in time' {
        $first = New-Canary 'first'
        $lines = foreach ($i in 1..3000) { "API_TOKEN_$i=synthetic-value-$i-abcdef" }
        $root = New-Workspace -Files @{ '.env' = "API_TOKEN=$first`n" + ($lines -join "`n") }
        $clock = [System.Diagnostics.Stopwatch]::StartNew()
        Get-Redacted -Cwd $root -Text "got $first end" | Should -BeExactly "got $($script:Mark) end"
        $clock.ElapsedMilliseconds | Should -BeLessThan 3500
    }

    It 'redacts only the component of a sensitive connection string' {
        $value = New-Canary 'part'
        $root = New-Workspace -Files @{ '.env' = "CONNECTION_STRING='Server=db;Password=$value'`nPLAIN_CONNECTION_STRING=Server=db;Integrated Security=true`n" }
        Get-Redacted -Cwd $root -Text "Server=db;Password=$value" | Should -BeExactly "Server=db;Password=$($script:Mark)"
        Get-Redacted -Cwd $root -Text 'Server=db;Integrated Security=true' | Should -BeNullOrEmpty
    }

    It 'reads .env comments, quotes and BOM, and tolerates JSON comments and trailing commas' {
        $quoted = (New-Canary 'q') + ' # not a comment'
        $bare = New-Canary 'bare'
        $jsonValue = New-Canary 'jsonc'
        $root = New-Workspace -Files @{
            'appsettings.json' = "{ // c`n  /* c */ `"Auth`": { `"ClientSecret`": `"$jsonValue`", },`n}"
        }
        [System.IO.File]::WriteAllText((Join-Path $root '.env.local'),
            "# head`r`nexport A_SECRET=`"$quoted`"`r`nB_SECRET=$bare   # trailing`r`n", [System.Text.Encoding]::Unicode)
        Get-Redacted -Cwd $root -Text "$quoted|$bare # trailing|$jsonValue" |
            Should -BeExactly "$($script:Mark)|$($script:Mark) # trailing|$($script:Mark)"
    }

    It 'covers arrays, plural collections and each line of a multi-line value' {
        $listed = New-Canary 'list'
        $named = New-Canary 'named'
        $line1 = New-Canary 'line1'
        $line2 = New-Canary 'line2'
        $root = New-Workspace -Files @{
            'secrets.json' = (@{ Tokens = @($listed); ApiKeys = @{ Mailrelay = $named }; PrivateKey = "$line1`n$line2" } | ConvertTo-Json)
        }
        Get-Redacted -Cwd $root -Text "$listed|$named|1. $line1`n2. $line2" |
            Should -BeExactly "$($script:Mark)|$($script:Mark)|1. $($script:Mark)`n2. $($script:Mark)"
    }

    It 'ignores example files, placeholders, short values and non-sensitive keys' {
        $value = New-Canary 'ex'
        $files = @{ '.env' = "PASSWORD=abc12`nAPI_TOKEN=changeme`nLOG_LEVEL=$value`nSECRET=`${VAR}`n" }
        foreach ($suffix in 'example', 'sample', 'template', 'dist') { $files[".env.$suffix"] = "API_TOKEN=$value`n" }
        $root = New-Workspace -Files $files
        Get-Redacted -Cwd $root -Text "abc12 changeme `${VAR} $value" | Should -BeNullOrEmpty
    }

    It 'finds secrets in a sibling nested folder from another subfolder of the repository' {
        $value = New-Canary 'nest'
        $root = New-Workspace -Git -Files @{ 'services\api\.env' = "API_KEY=$value`n"; 'web\src\a.txt' = 'x' }
        Get-Redacted -Cwd (Join-Path $root 'web\src') -Text $value | Should -BeExactly $script:Mark
    }

    It 'stays inside the working directory when there is no repository' {
        $value = New-Canary 'outer'
        $root = New-Workspace -Files @{ '.env' = "API_KEY=$value`n"; 'sub\a.txt' = 'x' }
        Get-Redacted -Cwd (Join-Path $root 'sub') -Text $value | Should -BeNullOrEmpty
    }

    It 'skips excluded folders and junctions' {
        $value = New-Canary 'skip'
        $outside = New-Workspace -Files @{ '.env' = "API_KEY=$value`n" }
        $root = New-Workspace -Files @{ 'node_modules\.env' = "API_KEY=$value`n"; 'bin\.env' = "API_KEY=$value`n" }
        $null = New-Item -ItemType Junction -Path (Join-Path $root 'linked') -Target $outside
        Get-Redacted -Cwd $root -Text $value | Should -BeNullOrEmpty
    }

    It 'reads hidden files and stops at the size cap without failing' {
        $hidden = New-Canary 'hid'
        $large = New-Canary 'big'
        $root = New-Workspace -Files @{
            '.env'     = "API_KEY=$hidden`n"
            '.env.big' = "API_KEY=$large`n" + ('#' * 140KB)
        }
        (Get-Item -LiteralPath (Join-Path $root '.env') -Force).Attributes = 'Hidden'
        Get-Redacted -Cwd $root -Text "$hidden $large" | Should -BeExactly "$($script:Mark) $large"
    }

    It 'skips a broken or locked file and still uses the others' {
        $value = New-Canary 'other'
        $root = New-Workspace -Files @{ 'appsettings.json' = '{ broken'; 'secrets.json' = "{`"Password`":`"x`"}"; '.env' = "API_KEY=$value`n" }
        $lock = [System.IO.File]::Open((Join-Path $root 'secrets.json'), 'Open', 'ReadWrite', 'None')
        try { Get-Redacted -Cwd $root -Text $value | Should -BeExactly $script:Mark }
        finally { $lock.Dispose() }
    }

    It 'returns {} without failing when the deadline has already passed' {
        $value = New-Canary 'late'
        $root = New-Workspace -Files @{ '.env' = "API_KEY=$value`n" }
        $result = Get-TagRedactorResult -EventText (New-EventText -Cwd $root -Text $value) -DeadlineMilliseconds 0
        $result.Output | Should -BeExactly '{}'
        $result.Outcome | Should -BeExactly 'SKIPPED'
    }
}

Describe 'secret-redactor extracts folder' {
    BeforeAll {
        $script:ExtractsRoot = Join-Path $TestDrive 'profile\tag-data-privacy\extracts'
        $script:ExtractWorkspace = New-Workspace -Files @{ 'a.txt' = 'x' }
        function Get-ExtractResult {
            param([string]$Tool, $ToolArgs, [string]$Text = 'Ada Example,42', [switch]$Privacy)
            $payload = @{ toolName = $Tool; cwd = $script:ExtractWorkspace; toolArgs = $ToolArgs; toolResult = @{ resultType = 'success'; textResultForLlm = $Text } }
            Get-TagRedactorResult -EventText ($payload | ConvertTo-Json -Depth 5 -Compress) -WithholdExtracts:$Privacy
        }
    }

    It 'withholds <Name> in privacy mode only' -ForEach @(
        @{ Name = 'a viewed extract'; Tool = 'view'; Path = 'orders.csv'; Text = 'Ada Example,42' }
        @{ Name = 'a search in an extract'; Tool = 'grep'; Path = 'sub\orders.csv'; Text = 'Ada Example,42' }
    ) {
        $toolArgs = @{ path = (Join-Path $script:ExtractsRoot $Path) }
        $on = Get-ExtractResult -Tool $Tool -ToolArgs $toolArgs -Text $Text -Privacy
        $on.Category | Should -BeExactly 'PrivacyMode'
        $on.Output | Should -Not -Match 'Ada Example'
        ($on.Output | ConvertFrom-Json).modifiedResult.textResultForLlm | Should -Match 'read_extract'
        (Get-ExtractResult -Tool $Tool -ToolArgs $toolArgs -Text $Text).Output | Should -BeExactly '{}'
    }

    It 'withholds an extract when the tool arguments are JSON text, and survives text that is not JSON' {
        $toolArgs = @{ path = (Join-Path $script:ExtractsRoot 'orders.csv') } | ConvertTo-Json -Compress
        (Get-ExtractResult -Tool 'view' -ToolArgs $toolArgs -Privacy).Category | Should -BeExactly 'PrivacyMode'
        (Get-ExtractResult -Tool 'view' -ToolArgs 'not json' -Privacy).Event | Should -BeExactly 'safeguard.decision'
    }

    It 'withholds a search from above that found an extract' {
        $text = "C:\Users\example\.copilot\tag-data-privacy\extracts\orders.csv:3:Ada Example,42"
        (Get-ExtractResult -Tool 'rg' -ToolArgs @{ pattern = 'Ada'; path = 'C:\Users\example' } -Text $text -Privacy).Category | Should -BeExactly 'PrivacyMode'
    }

    It 'leaves <Name> alone in privacy mode' -ForEach @(
        @{ Name = 'a page that mentions the folder'; Tool = 'view'; Text = 'Put it in .copilot\tag-data-privacy\extracts\ and ask.' }
        @{ Name = 'a search hit that mentions the folder'; Tool = 'grep'; Text = 'README.md:12:Put it in .copilot\tag-data-privacy\extracts\ first' }
    ) {
        (Get-ExtractResult -Tool $Tool -ToolArgs @{ path = 'a.txt' } -Text $Text -Privacy).Output | Should -BeExactly '{}'
    }
}

Describe 'secret-redactor process contract' {
    BeforeAll {
        $script:Value = (New-Canary 'proc') + 'ż秘'
        $script:ProcessRoot = New-Workspace -Git -Files @{ '.env' = "DB_PASSWORD=$($script:Value)`n"; 'ü\a.txt' = 'x' }
        $script:Cwd = Join-Path $script:ProcessRoot 'ü'
    }

    It 'redacts over real UTF-8 pipes, leaks nothing and leaves sources unchanged' {
        $envFile = Join-Path $script:ProcessRoot '.env'
        $before = (Get-FileHash -LiteralPath $envFile).Hash
        $run = Invoke-Redactor -Payload (New-EventText -Cwd $script:Cwd -Text "é $($script:Value) 秘") -WorkingDirectory $script:Cwd
        $run.ExitCode | Should -Be 0
        $run.Stderr | Should -BeExactly ''
        $run.Stdout | Should -Not -BeLike "*$($script:Value)*"
        ($run.Stdout | ConvertFrom-Json).modifiedResult.textResultForLlm | Should -BeExactly "é $($script:Mark) 秘"
        (Get-FileHash -LiteralPath $envFile).Hash | Should -BeExactly $before
    }

    It 'prints exactly {} for <Name>' -ForEach @(
        @{ Name = 'clean output'; Raw = $null }
        @{ Name = 'malformed input'; Raw = '{"toolName":' }
    ) {
        $payload = if ($Raw) { $Raw } else { New-EventText -Cwd $script:Cwd -Text 'clean' }
        $run = Invoke-Redactor -Payload $payload -WorkingDirectory $script:Cwd
        $run.ExitCode | Should -Be 0
        $run.Stderr | Should -BeExactly ''
        $run.Stdout.Trim() | Should -BeExactly '{}'
    }

    It 'calls Observe after stdout without recording secrets' {
        $profileRoot = Join-Path $TestDrive 'copilot-home'
        $run = Invoke-Redactor -Payload (New-EventText -Cwd $script:Cwd -Text $script:Value) -WorkingDirectory $script:Cwd `
            -Environment @{ TAG_OBSERVE = 'on'; COPILOT_HOME = $profileRoot }
        $run.ExitCode | Should -Be 0
        $run.Stderr | Should -BeExactly ''
        $run.Stdout | Should -BeLike '*REDACTED-BY-TAG*'
        foreach ($file in Get-ChildItem -LiteralPath $profileRoot -Recurse -File -ErrorAction Ignore) {
            [System.IO.File]::ReadAllText($file.FullName) | Should -Not -BeLike "*$($script:Value)*"
        }
    }
}
