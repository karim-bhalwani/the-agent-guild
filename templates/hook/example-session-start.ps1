#Requires -Version 7.4
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
[Console]::InputEncoding = [System.Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)

$inputText = [Console]::In.ReadToEnd()
try {
    $payload = ConvertFrom-Json -InputObject $inputText -AsHashtable -NoEnumerate -ErrorAction Stop
}
catch [System.ArgumentException] {
    $payload = $null
}

$valid = $payload -is [System.Collections.IDictionary] -and
    $payload['sessionId'] -is [string] -and
    -not [string]::IsNullOrWhiteSpace($payload['sessionId']) -and
    $payload['cwd'] -is [string] -and
    -not [string]::IsNullOrWhiteSpace($payload['cwd']) -and
    ($payload['timestamp'] -is [long] -or $payload['timestamp'] -is [int] -or $payload['timestamp'] -is [double]) -and
    $payload['source'] -is [string] -and
    $payload['source'] -cin @('startup', 'resume', 'new')
if (-not $valid) {
    [Console]::Error.WriteLine('Example hook: invalid or unsupported sessionStart input.')
    exit 1
}

[Console]::Out.WriteLine('{"additionalContext":"Example session-start hook is active."}')
