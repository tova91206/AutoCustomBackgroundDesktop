# Reading and checking config.json.

function Get-SafeImagePath([string]$ImagePath) {
    # Returns github.imagePath as a clean relative path ("backgrounds/1.jpg"), or $null
    # when it could point outside the app folder or change the download URL. It names the
    # file as it is in the repository: an encrypted image ends in ".enc" ("backgrounds/1.jpg.enc").
    $path = ($ImagePath -replace '\\', '/').TrimStart('/')
    if ($path -notmatch '\.(jpg|jpeg|png|bmp)(\.enc)?$') { return $null }

    foreach ($segment in $path -split '/') {
        # Windows drops trailing dots and spaces, so they are not allowed either.
        if ($segment -notmatch '^[\w\-. ]+$' -or $segment -ne $segment.Trim() -or $segment.EndsWith('.')) {
            return $null
        }
    }
    return $path
}

function Test-Config($Config, $Installed) {
    # True when a downloaded config is complete and names the same repository, branch and
    # task as the installed config, so a remote change cannot redirect the app: each event
    # has its own branch, and an installation keeps following the one it came from.
    return [bool](
        $Config.github.username -eq $Installed.github.username -and
        $Config.github.repository -eq $Installed.github.repository -and
        $Config.github.branch -ceq $Installed.github.branch -and
        $Config.system.taskName -eq $Installed.system.taskName -and
        $Config.github.branch -match '^[\w./-]+$' -and $Config.github.branch -notmatch '\.\.' -and
        (Get-SafeImagePath $Config.github.imagePath) -and
        $Config.wallpaper.text -is [string] -and
        ($Config.wallpaper.targetDate -as [datetime]) -and
        (-not $Config.wallpaper.daily -or (Test-DailyConfig $Config.wallpaper.daily))
    )
}

function Test-DailyConfig($Daily) {
    # True when wallpaper.daily (see Schedule.psm1) has safe picture paths and valid dates
    # and place.
    $sunset = $Daily.sunset
    return [bool](
        $Daily.imagePath -is [string] -and $Daily.imagePath.Contains('{date}') -and
        (Get-SafeImagePath $Daily.imagePath.Replace('{date}', '2000-01-01')) -and
        ($Daily.firstDate -as [datetime]) -and
        (-not $Daily.lastDate -or ($Daily.lastDate -as [datetime])) -and
        (-not $Daily.removeDate -or ($Daily.removeDate -as [datetime])) -and
        (-not $Daily.afterImagePath -or (Get-SafeImagePath $Daily.afterImagePath)) -and
        (-not $sunset -or (
            ($sunset.latitude -as [double]) -ne $null -and [Math]::Abs([double]$sunset.latitude) -lt 66 -and
            ($sunset.longitude -as [double]) -ne $null -and [Math]::Abs([double]$sunset.longitude) -le 180))
    )
}

function Get-DaysRemaining($Config) {
    return ([datetime]$Config.wallpaper.targetDate - (Get-Date).Date).Days
}

Export-ModuleMember -Function Get-SafeImagePath, Test-Config, Test-DailyConfig, Get-DaysRemaining
