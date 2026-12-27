#Requires -Version 7.2
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true

function Invoke-TestHook {
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)][ValidateSet('-File', '-Command')][string]$Mode,
        [Parameter(Mandatory)][string]$Target,
        [AllowEmptyString()][string]$Payload = '',
        [Parameter(Mandatory)][string]$WorkingDirectory,
        [hashtable]$Environment = @{},
        [ValidateRange(1, 120)][int]$TimeoutSeconds = 10
    )

    $start = [System.Diagnostics.ProcessStartInfo]::new()
    $start.FileName = (Get-Command pwsh -CommandType Application).Source
    $start.ArgumentList.Add('-NoProfile')
    $start.ArgumentList.Add($Mode)
    $start.ArgumentList.Add($Target)
    $start.WorkingDirectory = $WorkingDirectory
    $start.UseShellExecute = $false
    $start.RedirectStandardInput = $true
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    $start.StandardInputEncoding = [System.Text.UTF8Encoding]::new($false)
    $start.StandardOutputEncoding = [System.Text.UTF8Encoding]::new($false)
    $start.StandardErrorEncoding = [System.Text.UTF8Encoding]::new($false)
    foreach ($key in $Environment.Keys) {
        if ($null -eq $Environment[$key]) {
            $null = $start.Environment.Remove($key)
        }
        else {
            $start.Environment[$key] = $Environment[$key]
        }
    }
    if (-not $Environment.ContainsKey('TAG_OBSERVE')) {
        $start.Environment['TAG_OBSERVE'] = 'off'
    }
    $process = [System.Diagnostics.Process]::Start($start)
    $cancellation = [System.Threading.CancellationTokenSource]::new(
        [TimeSpan]::FromSeconds($TimeoutSeconds)
    )
    try {
        $stdoutTask = $process.StandardOutput.ReadToEndAsync()
        $stderrTask = $process.StandardError.ReadToEndAsync()
        try {
            $null = $process.StandardInput.WriteAsync($Payload).WaitAsync($cancellation.Token).GetAwaiter().GetResult()
            $process.StandardInput.Close()
        }
        catch [System.IO.IOException] {
            # A hook may exit without reading its input. Its exit code and output still decide the test.
            Write-Verbose "The hook closed its input early: $($_.Exception.Message)"
        }
        $null = $process.WaitForExitAsync($cancellation.Token).GetAwaiter().GetResult()
        $stdout = $stdoutTask.WaitAsync($cancellation.Token).GetAwaiter().GetResult()
        $stderr = $stderrTask.WaitAsync($cancellation.Token).GetAwaiter().GetResult()
        return @{ ExitCode = $process.ExitCode; Stdout = $stdout; Stderr = $stderr }
    }
    catch [System.OperationCanceledException] {
        throw [System.TimeoutException]::new("Hook test process exceeded timeout of $TimeoutSeconds seconds.")
    }
    finally {
        try {
            if (-not $process.HasExited) {
                $process.Kill($true)
                if (-not $process.WaitForExit(5000)) {
                    throw 'Hook test process did not exit after termination.'
                }
            }
        }
        finally {
            $process.Dispose()
            $cancellation.Dispose()
        }
    }
}
