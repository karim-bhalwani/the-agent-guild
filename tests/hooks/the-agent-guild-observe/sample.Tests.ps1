BeforeAll {
    $script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
    $script:Generator = Join-Path $script:RepoRoot 'observe\New-ObserveSample.ps1'
    $script:Committed = Join-Path $script:RepoRoot 'observe\sample-dashboard.html'

    # Day boundaries move with the clock, so compare only the sections whose
    # content is independent of the generation time.
    function Get-StableSection {
        param([string]$Html)
        $cards = $Html.Substring(0, $Html.IndexOf('<h2 id="trend-heading"'))
        $cards = $cards.Substring($cards.IndexOf('<h2 id="hooks-heading"'))
        $events = $Html.Substring($Html.IndexOf('<h2 id="events-heading"'))
        $evolve = $Html.Substring($Html.IndexOf('<section id="evolve"'))
        $evolve = $evolve.Substring(0, $evolve.IndexOf('</section>'))
        $text = $evolve + $cards + $events
        $text = [regex]::Replace($text, '\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?Z', 'TS')
        # The accepted card is always 12 days old. The test checks that date on its own.
        $text = [regex]::Replace($text, '(?<=, accepted )\d{4}-\d{2}-\d{2}(?=\.</li>)', 'DATE')
        [regex]::Replace($text, '\r\n', "`n")
    }
}

Describe 'Observe sample dashboard' {
    It 'regenerates the committed sample with unchanged Evolve cards, hook cards, decisions, and events' {
        $output = Join-Path $TestDrive 'sample.html'
        $before = [datetime]::UtcNow
        & pwsh -NoProfile -File $script:Generator -OutputPath $output | Out-Null
        $LASTEXITCODE | Should -Be 0
        $after = [datetime]::UtcNow
        $fresh = [System.IO.File]::ReadAllText($output)
        $fresh | Should -Not -Match '(?i)<script|https?://'
        $accepted = [regex]::Matches($fresh, ', accepted (\d{4}-\d{2}-\d{2})\.</li>')
        $accepted.Count | Should -Be 1
        $accepted[0].Groups[1].Value | Should -BeIn @($before, $after | ForEach-Object { $_.AddDays(-12).ToString('yyyy-MM-dd', [cultureinfo]::InvariantCulture) })
        (Get-StableSection $fresh) | Should -BeExactly (Get-StableSection ([System.IO.File]::ReadAllText($script:Committed))) `
            -Because 'run observe\New-ObserveSample.ps1 and commit the result after dashboard changes'
    }
}
