# The daily-image mode: config.json's wallpaper.daily names a picture for each date, and
# the picture of a date is shown from the sunset of the evening before, like a Hebrew
# day. Without "sunset" the picture changes at midnight. With "saturdayAtMidnight" the
# picture of Saturday stays until midnight, and Sunday's picture comes then instead of at
# sunset on Saturday.
#
#   "daily": {
#     "imagePath": "backgrounds/{date}.jpg.enc",   {date} is yyyy-MM-dd
#     "firstDate": "2026-12-23",                   nothing is shown before this date's picture
#     "lastDate": "2027-01-21",                    the last dated picture
#     "afterImagePath": "backgrounds/after.jpg.enc", shown after lastDate (optional)
#     "removeDate": "2027-02-21",                  the app uninstalls itself when this date begins
#     "sunset": { "latitude": 31.7683, "longitude": 35.2137, "timeZone": "Israel Standard Time" },
#     "saturdayAtMidnight": true                    optional
#   }

function Get-SunsetUtc([datetime]$Date, [double]$Latitude, [double]$Longitude) {
    # The time of sunset (the sun's upper edge on a sea-level horizon) on $Date at the
    # given place, in UTC, accurate to a minute or two. The algorithm of the Almanac for
    # Computers (US Naval Observatory, 1990).
    $rad = [Math]::PI / 180
    $lngHour = $Longitude / 15
    $t = $Date.DayOfYear + (18 - $lngHour) / 24
    $meanAnomaly = 0.9856 * $t - 3.289
    $trueLongitude = $meanAnomaly + 1.916 * [Math]::Sin($meanAnomaly * $rad) + 0.020 * [Math]::Sin(2 * $meanAnomaly * $rad) + 282.634
    $trueLongitude = (($trueLongitude % 360) + 360) % 360

    $rightAscension = [Math]::Atan(0.91764 * [Math]::Tan($trueLongitude * $rad)) / $rad
    $rightAscension = (($rightAscension % 360) + 360) % 360
    # In the same quadrant as the true longitude, in hours.
    $rightAscension += [Math]::Floor($trueLongitude / 90) * 90 - [Math]::Floor($rightAscension / 90) * 90
    $rightAscension /= 15

    $sinDeclination = 0.39782 * [Math]::Sin($trueLongitude * $rad)
    $cosDeclination = [Math]::Cos([Math]::Asin($sinDeclination))
    $cosHourAngle = ([Math]::Cos(90.833 * $rad) - $sinDeclination * [Math]::Sin($Latitude * $rad)) / ($cosDeclination * [Math]::Cos($Latitude * $rad))
    if ([Math]::Abs($cosHourAngle) -gt 1) { throw "The sun does not set on $($Date.ToString('yyyy-MM-dd')) at latitude $Latitude." }

    $hourAngle = [Math]::Acos($cosHourAngle) / $rad / 15
    $localMeanTime = $hourAngle + $rightAscension - 0.06571 * $t - 6.622
    $utcHours = ((($localMeanTime - $lngHour) % 24) + 24) % 24
    return [datetime]::SpecifyKind($Date.Date, 'Utc').AddHours($utcHours)
}

function Find-TimeZone([string]$Id) {
    # The named time zone, also by its other name (Windows "Israel Standard Time" or IANA
    # "Asia/Jerusalem"), or the computer's own when there is no name or it is unknown.
    $ids = @($Id)
    if ($Id -eq 'Israel Standard Time') { $ids += 'Asia/Jerusalem' }
    if ($Id -eq 'Asia/Jerusalem') { $ids += 'Israel Standard Time' }
    foreach ($name in $ids) {
        if (-not $name) { continue }
        try { return [TimeZoneInfo]::FindSystemTimeZoneById($name) } catch { }
    }
    return [TimeZoneInfo]::Local
}

function Get-PictureDate($Config, [datetime]$NowUtc) {
    # The date whose picture is shown at $NowUtc: the local date, or the next one from
    # sunset on (but not on Saturday with saturdayAtMidnight).
    $sunset = $Config.wallpaper.daily.sunset
    $zone = Find-TimeZone $(if ($sunset) { $sunset.timeZone })
    $today = [TimeZoneInfo]::ConvertTimeFromUtc($NowUtc, $zone).Date
    if ($Config.wallpaper.daily.saturdayAtMidnight -eq $true -and $today.DayOfWeek -eq 'Saturday') {
        return $today
    }
    if ($sunset -and $NowUtc -ge (Get-SunsetUtc $today ([double]$sunset.latitude) ([double]$sunset.longitude))) {
        return $today.AddDays(1)
    }
    return $today
}

function Get-DailyPicture($Config, [datetime]$NowUtc) {
    # What to show now: Date, the picture's date; Path, the picture in the repository, or
    # $null before the first date; Remove, true once removeDate has begun.
    $daily = $Config.wallpaper.daily
    $date = Get-PictureDate $Config $NowUtc
    $path = $null
    if ($date -ge [datetime]$daily.firstDate) {
        if (-not $daily.lastDate -or $date -le [datetime]$daily.lastDate) {
            $path = $daily.imagePath.Replace('{date}', $date.ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture))
        }
        elseif ($daily.afterImagePath) { $path = $daily.afterImagePath }
    }
    return [pscustomobject]@{
        Date   = $date
        Path   = $path
        Remove = [bool]($daily.removeDate -and $date -ge [datetime]$daily.removeDate)
    }
}

Export-ModuleMember -Function Get-SunsetUtc, Get-PictureDate, Get-DailyPicture
