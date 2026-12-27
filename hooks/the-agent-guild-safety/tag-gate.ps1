#Requires -Version 7.4
# Registers the check command that the stop gate may run for one folder. Only the user should run this.
# enable also runs the check once and warns when it does not pass.
# Usage: tag-gate.ps1 enable -Command '<cmd>' [-Root <folder>] [-TimeoutSec 10..540]
#        tag-gate.ps1 disable [-Root <folder>]
#        tag-gate.ps1 list
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Position = 0)][string]$Action,
    [string]$Command,
    [string]$Root,
    [int]$TimeoutSec = 300
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

try {
    . (Join-Path $PSScriptRoot 'stop-gate.ps1') -LibraryOnly

    if ($Action -notin 'enable', 'disable', 'list') {
        throw "Choose an action: enable, disable or list."
    }
    $paths = Get-StopGateProfilePath
    if ($null -eq $paths) { throw 'COPILOT_HOME must be an absolute path.' }

    if ($Action -eq 'list') {
        $gates = @(Read-StopGateConfig)
        if ($gates.Count -eq 0) { Write-Output 'No gates are registered.' }
        foreach ($gate in $gates) {
            Write-Output "Folder:  $($gate.root)"
            Write-Output "Command: $($gate.command)"
            Write-Output "Timeout: $($gate.timeoutSec) s"
        }
        exit 0
    }

    if (-not $Root) {
        $location = Get-Location
        if ($location.Provider.Name -ne 'FileSystem') { throw 'The current location is not a folder. Pass -Root.' }
        $Root = $location.ProviderPath
    }
    $folder = ConvertTo-StopGatePath -Path $Root
    if ($null -eq $folder) {
        throw "The folder must be an absolute path on a local fixed drive, and not a drive root: $Root"
    }
    if ($Action -eq 'enable') {
        if ([string]::IsNullOrWhiteSpace($Command)) { throw "enable needs -Command '<check command>'." }
        if ($TimeoutSec -lt 10 -or $TimeoutSec -gt 540) { throw '-TimeoutSec must be between 10 and 540.' }
        if (-not (Test-Path -LiteralPath $folder -PathType Container)) { throw "The folder does not exist: $folder" }
    }

    # Refuses to rewrite a config that cannot be read, so existing gates are not silently lost.
    $gates = @(Read-StopGateConfig)
    $others = @($gates | Where-Object { $_.root -ne $folder })

    if ($Action -eq 'enable') {
        Write-Output 'The stop gate will run this command without asking, each time the agent stops in this folder:'
        Write-Output "Command: $Command"
        Write-Output "Folder:  $folder"
        Write-Output "Timeout: $TimeoutSec s"
        $others += [pscustomobject]@{ root = $folder; command = $Command; timeoutSec = $TimeoutSec }
    }
    elseif ($others.Count -eq $gates.Count) {
        throw "No gate is registered for this folder: $folder"
    }

    if ($PSCmdlet.ShouldProcess($folder, "$Action stop gate")) {
        Invoke-StopGateLocked {
            # Re-read under the lock so a concurrent change to another folder is kept.
            $current = @(Read-StopGateConfig | Where-Object { $_.root -ne $folder })
            if ($Action -eq 'enable') { $current += $others[-1] }
            Write-StopGateFile -Path $paths.Config -Value ([ordered]@{ version = 1; gates = @($current) })
            $statePath = Get-StopGateStatePath -Root $folder
            if ([System.IO.File]::Exists($statePath)) { [System.IO.File]::Delete($statePath) }
        }
        Write-Output "Gate $($Action)d for $folder"
        if ($Action -eq 'enable') {
            # The gate is already saved. A check that fails from the start sends the agent after old failures.
            Write-Output "Running the check once, for up to $TimeoutSec s."
            try {
                $run = Invoke-StopGateCheck -Gate $others[-1]
                if ($run.TimedOut) {
                    Write-Output "WARNING: The check did not finish within $TimeoutSec s. The gate cannot verify anything until it does. Use a faster check or a higher -TimeoutSec."
                }
                elseif ($run.ExitCode -ne 0) {
                    Write-Output "WARNING: The check already fails (exit code $($run.ExitCode)). Until it passes, the agent is sent back for failures it did not cause. Fix them first, or disable the gate. End of the check output:"
                    Write-Output (Get-StopGateOutputTail -Stdout $run.Stdout -Stderr $run.Stderr -Root $folder)
                }
                else { Write-Output 'The check passes now.' }
            }
            catch { Write-Output 'WARNING: The check could not be run. The gate is saved.' }
        }
    }
    exit 0
}
catch {
    [Console]::Error.WriteLine("tag-gate: $($_.Exception.Message)")
    exit 1
}
