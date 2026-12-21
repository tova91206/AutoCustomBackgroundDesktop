BeforeAll {
    Import-Module "$PSScriptRoot/../Src/Modules/Config.psm1" -Force

    function New-TestConfig {
        '{
            "system": { "taskName": "Task" },
            "github": { "username": "user", "repository": "repo", "branch": "feat/x", "imagePath": "backgrounds/1.jpg" },
            "wallpaper": { "targetDate": "2030-01-01", "text": "{days} days", "time": "00:30" }
        }' | ConvertFrom-Json
    }
}

Describe 'Get-SafeImagePath' {
    It 'normalizes <Value>' -TestCases @(
        @{ Value = 'backgrounds\1.jpg'; Expected = 'backgrounds/1.jpg' }
        @{ Value = '/images/bg.PNG'; Expected = 'images/bg.PNG' }
        @{ Value = 'רקעים/תמונה 1.jpeg'; Expected = 'רקעים/תמונה 1.jpeg' }
        @{ Value = 'backgrounds\12.jpg.enc'; Expected = 'backgrounds/12.jpg.enc' }
    ) {
        Get-SafeImagePath $Value | Should -Be $Expected
    }

    It 'rejects <Value>' -TestCases @(
        @{ Value = '../x.jpg' }
        @{ Value = 'a/../../x.jpg' }
        @{ Value = 'C:\Users\me\x.jpg' }
        @{ Value = 'a/b.jpg?x=1' }
        @{ Value = 'a/b%2e.jpg' }
        @{ Value = 'a//b.jpg' }
        @{ Value = 'a/b.ps1' }
        @{ Value = 'a/b.enc' }
        @{ Value = 'a/b.ps1.enc' }
        @{ Value = 'a/b.jpg.enc.enc' }
        @{ Value = 'a./b.jpg' }
        @{ Value = 'a /b.jpg' }
        @{ Value = '' }
    ) {
        Get-SafeImagePath $Value | Should -BeNullOrEmpty
    }
}

Describe 'Test-Config' {
    It 'accepts a complete config' {
        Test-Config (New-TestConfig) (New-TestConfig) | Should -BeTrue
    }

    It 'rejects a config where <Change>' -TestCases @(
        @{ Change = 'the user changed'; Edit = { param($c) $c.github.username = 'attacker' } }
        @{ Change = 'the repository changed'; Edit = { param($c) $c.github.repository = 'other' } }
        @{ Change = 'the branch changed'; Edit = { param($c) $c.github.branch = 'main' } }
        @{ Change = 'the task name changed'; Edit = { param($c) $c.system.taskName = 'Other' } }
        @{ Change = 'the image path leaves the folder'; Edit = { param($c) $c.github.imagePath = '..\..\x.jpg' } }
        @{ Change = 'the branch contains ..'; Edit = { param($c) $c.github.branch = 'a/../b' } }
        @{ Change = 'the date is invalid'; Edit = { param($c) $c.wallpaper.targetDate = 'soon' } }
        @{ Change = 'the text is missing'; Edit = { param($c) $c.wallpaper.text = $null } }
    ) {
        $config = New-TestConfig
        & $Edit $config
        Test-Config $config (New-TestConfig) | Should -BeFalse
    }
}

Describe 'Test-Config with a picture for each date' {
    BeforeAll {
        function New-DailyConfig {
            $config = New-TestConfig
            $daily = '{
                "imagePath": "backgrounds/{date}.jpg.enc", "firstDate": "2026-12-23", "lastDate": "2027-01-21",
                "afterImagePath": "backgrounds/after.jpg.enc", "removeDate": "2027-02-21",
                "sunset": { "latitude": 31.7683, "longitude": 35.2137, "timeZone": "Israel Standard Time" }
            }' | ConvertFrom-Json
            $config.wallpaper | Add-Member daily $daily
            return $config
        }
    }

    It 'accepts a complete config' {
        Test-Config (New-DailyConfig) (New-TestConfig) | Should -BeTrue
    }

    It 'rejects a config where <Change>' -TestCases @(
        @{ Change = 'the path has no {date}'; Edit = { param($c) $c.wallpaper.daily.imagePath = 'backgrounds/1.jpg' } }
        @{ Change = 'the path leaves the folder'; Edit = { param($c) $c.wallpaper.daily.imagePath = '../{date}.jpg' } }
        @{ Change = 'the after picture leaves the folder'; Edit = { param($c) $c.wallpaper.daily.afterImagePath = '../x.jpg' } }
        @{ Change = 'the first date is invalid'; Edit = { param($c) $c.wallpaper.daily.firstDate = 'soon' } }
        @{ Change = 'the remove date is invalid'; Edit = { param($c) $c.wallpaper.daily.removeDate = 'later' } }
        @{ Change = 'the latitude is not a number'; Edit = { param($c) $c.wallpaper.daily.sunset.latitude = 'north' } }
        @{ Change = 'the latitude is polar'; Edit = { param($c) $c.wallpaper.daily.sunset.latitude = 80 } }
    ) {
        $config = New-DailyConfig
        & $Edit $config
        Test-Config $config (New-TestConfig) | Should -BeFalse
    }
}

Describe 'Get-DaysRemaining' {
    It 'counts whole days to the target date from <Now>' -TestCases @(
        @{ Now = '2026-04-10T23:59:00'; Expected = 5 }
        @{ Now = '2026-04-15T15:00:00'; Expected = 0 }
        @{ Now = '2026-04-16T00:30:00'; Expected = -1 }
    ) {
        Mock Get-Date ([scriptblock]::Create("[datetime]'$Now'")) -ModuleName Config
        Get-DaysRemaining ('{ "wallpaper": { "targetDate": "2026-04-15" } }' | ConvertFrom-Json) | Should -Be $Expected
    }
}
