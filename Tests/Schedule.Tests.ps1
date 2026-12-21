BeforeAll {
    Import-Module "$PSScriptRoot/../Src/Modules/Schedule.psm1" -Force

    function New-TestConfig([switch]$NoSunset) {
        $config = '{
            "wallpaper": {
                "daily": {
                    "imagePath": "backgrounds/{date}.jpg.enc",
                    "firstDate": "2026-12-23",
                    "lastDate": "2027-01-21",
                    "afterImagePath": "backgrounds/after.jpg.enc",
                    "removeDate": "2027-02-21",
                    "sunset": { "latitude": 31.7683, "longitude": 35.2137, "timeZone": "Israel Standard Time" }
                }
            }
        }' | ConvertFrom-Json
        if ($NoSunset) { $config.wallpaper.daily.PSObject.Properties.Remove('sunset') }
        return $config
    }

    function ConvertTo-Utc([string]$Text) {
        [datetime]::Parse($Text, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]'AdjustToUniversal, AssumeUniversal')
    }
}

Describe 'Get-SunsetUtc' {
    # Sea-level sunset in Jerusalem, from published tables, within two minutes.
    It 'finds sunset in Jerusalem on <Date> at <Expected> UTC' -TestCases @(
        @{ Date = '2026-12-22'; Expected = '14:40' }
        @{ Date = '2027-01-20'; Expected = '15:02' }
        @{ Date = '2027-02-20'; Expected = '15:29' }
        @{ Date = '2026-06-21'; Expected = '16:47' }
    ) {
        $sunset = Get-SunsetUtc ([datetime]$Date) 31.7683 35.2137
        $sunset.Kind | Should -Be 'Utc'
        $sunset.Date | Should -Be ([datetime]$Date)
        [Math]::Abs(($sunset - (ConvertTo-Utc "$Date $Expected")).TotalMinutes) | Should -BeLessOrEqual 2
    }
}

Describe 'Get-DailyPicture' {
    It 'at <Now> UTC shows <Path>' -TestCases @(
        # Sunset on 22/12 is about 14:40 UTC (16:40 in Israel).
        @{ Now = '2026-12-22 10:00'; Date = '2026-12-22'; Path = $null; Remove = $false }
        @{ Now = '2026-12-22 14:30'; Date = '2026-12-22'; Path = $null; Remove = $false }
        @{ Now = '2026-12-22 14:50'; Date = '2026-12-23'; Path = 'backgrounds/2026-12-23.jpg.enc'; Remove = $false }
        # Just after midnight in Israel, still 22/12 in UTC.
        @{ Now = '2026-12-22 22:30'; Date = '2026-12-23'; Path = 'backgrounds/2026-12-23.jpg.enc'; Remove = $false }
        @{ Now = '2026-12-23 12:00'; Date = '2026-12-23'; Path = 'backgrounds/2026-12-23.jpg.enc'; Remove = $false }
        @{ Now = '2026-12-23 15:00'; Date = '2026-12-24'; Path = 'backgrounds/2026-12-24.jpg.enc'; Remove = $false }
        @{ Now = '2027-01-20 15:10'; Date = '2027-01-21'; Path = 'backgrounds/2027-01-21.jpg.enc'; Remove = $false }
        @{ Now = '2027-01-21 12:00'; Date = '2027-01-21'; Path = 'backgrounds/2027-01-21.jpg.enc'; Remove = $false }
        @{ Now = '2027-01-21 15:10'; Date = '2027-01-22'; Path = 'backgrounds/after.jpg.enc'; Remove = $false }
        @{ Now = '2027-02-20 15:20'; Date = '2027-02-20'; Path = 'backgrounds/after.jpg.enc'; Remove = $false }
        @{ Now = '2027-02-20 15:40'; Date = '2027-02-21'; Path = 'backgrounds/after.jpg.enc'; Remove = $true }
    ) {
        $picture = Get-DailyPicture (New-TestConfig) (ConvertTo-Utc $Now)
        $picture.Date | Should -Be ([datetime]$Date)
        $picture.Path | Should -Be $Path
        $picture.Remove | Should -Be $Remove
    }

    It 'with saturdayAtMidnight at <Now> UTC shows <Date>' -TestCases @(
        # Friday 25/12 still changes at sunset (about 14:42 UTC).
        @{ Now = '2026-12-25 14:50'; Date = '2026-12-26' }
        # Saturday 26/12: the picture of Saturday stays after sunset, until midnight in Israel (22:00 UTC).
        @{ Now = '2026-12-26 15:30'; Date = '2026-12-26' }
        @{ Now = '2026-12-26 21:50'; Date = '2026-12-26' }
        @{ Now = '2026-12-26 22:10'; Date = '2026-12-27' }
        # Sunday changes at sunset again.
        @{ Now = '2026-12-27 15:00'; Date = '2026-12-28' }
    ) {
        $config = New-TestConfig
        $config.wallpaper.daily | Add-Member saturdayAtMidnight $true
        (Get-DailyPicture $config (ConvertTo-Utc $Now)).Date | Should -Be ([datetime]$Date)
    }

    It 'without saturdayAtMidnight changes on Saturday at sunset' {
        (Get-DailyPicture (New-TestConfig) (ConvertTo-Utc '2026-12-26 15:30')).Date | Should -Be ([datetime]'2026-12-27')
    }

    It 'without sunset changes the picture at midnight' {
        $config = New-TestConfig -NoSunset
        Mock Find-TimeZone { [TimeZoneInfo]::Utc } -ModuleName Schedule
        (Get-DailyPicture $config (ConvertTo-Utc '2026-12-22 23:00')).Path | Should -BeNullOrEmpty
        (Get-DailyPicture $config (ConvertTo-Utc '2026-12-23 00:10')).Path | Should -Be 'backgrounds/2026-12-23.jpg.enc'
    }

    It 'shows nothing after the last date when there is no picture for after it' {
        $config = New-TestConfig
        $config.wallpaper.daily.PSObject.Properties.Remove('afterImagePath')
        (Get-DailyPicture $config (ConvertTo-Utc '2027-01-25 10:00')).Path | Should -BeNullOrEmpty
    }
}
