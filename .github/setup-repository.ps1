#Requires -Version 7.4
<#
.SYNOPSIS
Creates the public GitHub repository, pushes main, and applies the settings that TAG relies on.

.DESCRIPTION
Run it from a clean clone, signed in to GitHub CLI as the owner. It can run again: it creates the
repository only when it does not exist, and updates settings and rulesets in place.

.EXAMPLE
pwsh -NoProfile -File .github/setup-repository.ps1 -WhatIf
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [ValidatePattern('^[\w.-]+/[\w.-]+$')]
    [string]$Repository = 'karim-bhalwani/the-agent-guild'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false

function Invoke-GitHubApi {
    param([string]$Method, [string]$Path, [object]$Body)
    $arguments = @('api', '--method', $Method, $Path)
    if ($null -ne $Body) {
        $output = $Body | ConvertTo-Json -Depth 10 | & gh @arguments --input - 2>&1
    } else {
        $output = & gh @arguments 2>&1
    }
    if ($LASTEXITCODE -ne 0) { throw "GitHub refused $Method ${Path}: $output" }
    $output
}

$owner = $Repository.Split('/')[0]
$api = "repos/$Repository"

# The names are the job names in .github/workflows/audit.yml. 15368 is the GitHub Actions app.
$requiredChecks = @(
    'Python and customization checks'
    'Windows tests (installer)'
    'Windows tests (hooks)'
    'Windows tests (observe)'
    'Windows tests (MCP package and PowerShell lint)'
    'Dependency audit'
)

$rulesets = @(
    @{
        name          = 'Protect main'
        target        = 'branch'
        enforcement   = 'active'
        bypass_actors = @()
        conditions    = @{ ref_name = @{ include = @('~DEFAULT_BRANCH'); exclude = @() } }
        rules         = @(
            @{ type = 'deletion' }
            @{ type = 'non_fast_forward' }
            @{ type = 'required_linear_history' }
            @{
                type       = 'pull_request'
                parameters = @{
                    # A sole maintainer cannot approve their own pull request. Raise this with a second maintainer.
                    required_approving_review_count   = 0
                    dismiss_stale_reviews_on_push     = $true
                    require_code_owner_review         = $false
                    require_last_push_approval        = $false
                    required_review_thread_resolution = $true
                    allowed_merge_methods             = @('squash')
                }
            }
            @{
                type       = 'required_status_checks'
                parameters = @{
                    strict_required_status_checks_policy = $true
                    do_not_enforce_on_create             = $false
                    required_status_checks               = @($requiredChecks | ForEach-Object { @{ context = $_; integration_id = 15368 } })
                }
            }
            @{
                type       = 'code_scanning'
                parameters = @{
                    code_scanning_tools = @(@{ tool = 'CodeQL'; security_alerts_threshold = 'high_or_higher'; alerts_threshold = 'errors' })
                }
            }
        )
    }
    @{
        name          = 'Protect release tags'
        target        = 'tag'
        enforcement   = 'active'
        bypass_actors = @()
        conditions    = @{ ref_name = @{ include = @('refs/tags/v*'); exclude = @() } }
        rules         = @(@{ type = 'deletion' }, @{ type = 'non_fast_forward' }, @{ type = 'update' })
    }
)

# Settings that must be in place before other people can open a pull request.
$settings = @(
    @{ Method = 'PATCH'; Path = $api; Body = @{
            has_wiki               = $false
            has_projects           = $false
            allow_squash_merge     = $true
            allow_merge_commit     = $false
            allow_rebase_merge     = $false
            delete_branch_on_merge = $true
            security_and_analysis  = @{
                secret_scanning                 = @{ status = 'enabled' }
                secret_scanning_push_protection = @{ status = 'enabled' }
            }
        }
    }
    @{ Method = 'PUT'; Path = "$api/topics"; Body = @{ names = @('github-copilot', 'ai-agents', 'copilot-customization', 'mcp-server', 'powershell', 'vscode') } }
    @{ Method = 'PUT'; Path = "$api/private-vulnerability-reporting"; Body = $null }
    @{ Method = 'PUT'; Path = "$api/vulnerability-alerts"; Body = $null }
    @{ Method = 'PUT'; Path = "$api/automated-security-fixes"; Body = $null }
    @{ Method = 'PUT'; Path = "$api/immutable-releases"; Body = $null }
    @{ Method = 'PUT'; Path = "$api/actions/permissions"; Body = @{ enabled = $true; allowed_actions = 'selected'; sha_pinning_required = $true } }
    @{ Method = 'PUT'; Path = "$api/actions/permissions/selected-actions"; Body = @{ github_owned_allowed = $true; verified_allowed = $false; patterns_allowed = @('astral-sh/setup-uv@*') } }
    @{ Method = 'PUT'; Path = "$api/actions/permissions/workflow"; Body = @{ default_workflow_permissions = 'read'; can_approve_pull_request_reviews = $false } }
    @{ Method = 'PUT'; Path = "$api/actions/permissions/fork-pr-contributor-approval"; Body = @{ approval_policy = 'all_external_contributors' } }
)

if (-not $PSCmdlet.ShouldProcess("https://github.com/$Repository", 'Create if missing (PUBLIC), push main, and apply settings and rulesets')) {
    foreach ($setting in $settings) { Write-Output "Would call $($setting.Method) $($setting.Path)" }
    foreach ($ruleset in $rulesets) { Write-Output "Would apply ruleset '$($ruleset.name)': $(@($ruleset.rules.type) -join ', ')" }
    return
}

$login = & gh api user --jq .login
if ($LASTEXITCODE -ne 0) { throw 'Sign in first: gh auth login' }
if ($login -ne $owner) { throw "GitHub CLI is signed in as '$login', not '$owner'. Run gh auth login or gh auth switch." }

Set-Location (Split-Path $PSScriptRoot -Parent)
if ((& git branch --show-current) -ne 'main') { throw 'Check out main first.' }
& git rev-parse --verify --quiet HEAD | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'Commit your files first.' }
if (& git status --porcelain) { throw 'There are uncommitted changes. Commit them first.' }

$answer = & gh api $api 2>&1
if ($LASTEXITCODE -ne 0) {
    if ("$answer" -notmatch 'HTTP 404') { throw "Cannot read ${Repository}: $answer" }
    & gh repo create $Repository --public --description 'TAG turns GitHub Copilot into a disciplined software-delivery team.'
    if ($LASTEXITCODE -ne 0) { throw 'The repository was not created.' }
}

foreach ($setting in $settings) {
    Invoke-GitHubApi @setting | Out-Null
    Write-Output "Applied $($setting.Method) $($setting.Path)"
}

$url = "https://github.com/$Repository.git"
$remotes = @(& git remote)
if ('origin' -notin $remotes) { & git remote add origin $url }
elseif ((& git remote get-url origin) -ne $url) { throw "The remote 'origin' is not $url." }
if (-not (& git ls-remote --heads origin main)) {
    & git -c credential.helper= -c 'credential.helper=!gh auth git-credential' push -u origin main
    if ($LASTEXITCODE -ne 0) { throw 'The push failed. Fix the cause and run this script again.' }
}

# After the push, because the ruleset allows changes to main only through a pull request.
$existing = @(Invoke-GitHubApi GET "$api/rulesets" | ConvertFrom-Json)
foreach ($ruleset in $rulesets) {
    $match = $existing | Where-Object name -EQ $ruleset.name | Select-Object -First 1
    if ($match) { Invoke-GitHubApi PUT "$api/rulesets/$($match.id)" $ruleset | Out-Null }
    else { Invoke-GitHubApi POST "$api/rulesets" $ruleset | Out-Null }
    Write-Output "Applied ruleset '$($ruleset.name)'"
}

Invoke-GitHubApi PATCH "$api/code-scanning/default-setup" @{ state = 'configured'; languages = @('actions', 'python') } | Out-Null
Write-Output 'Turned on code scanning.'
Write-Output "Done. Start CI on main with: gh workflow run CI --repo $Repository --ref main"
