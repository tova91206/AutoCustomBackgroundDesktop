# Runs every day and at logon (see install.ps1). Refreshes config.json and the base image
# from GitHub, draws the countdown on the image and sets it as the wallpaper. On the
# target date it uninstalls the app instead. The only pictures kept on the computer are
# today's, in %TEMP%.
#
# With wallpaper.daily in config.json (see Modules/Schedule.psm1) each date has its own
# picture, which replaces the previous one at sunset. The task then runs every few
# minutes around sunset and every hour, and a run whose picture is already shown
# does nothing.

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
foreach ($module in 'Config', 'Remote', 'Crypto', 'KeyPrompt', 'Image', 'Wallpaper', 'Schedule') {
    Import-Module "$PSScriptRoot/Modules/$module.psm1"
}

$AppDir = Split-Path $PSScriptRoot
$CacheDir = Join-Path $AppDir 'cache'
$ImagesDir = Join-Path $env:TEMP 'wallpaper_countdown_images'
$ConfigPath = Join-Path $PSScriptRoot 'config.json'
$KeyPath = Join-Path $AppDir 'key.dat'
$LogDir = Join-Path $AppDir 'logs'
$LogFile = Join-Path $LogDir ('daily_run_{0:yyyy-MM-dd_HH-mm-ss}.log' -f (Get-Date))

function Write-Log([string]$Message) {
    Add-Content -LiteralPath $LogFile -Value ('[{0:HH:mm:ss}] {1}' -f (Get-Date), $Message) -Encoding UTF8
}

function Get-Download([string]$Url, [long]$MaxBytes = 50MB) {
    # Returns the file's bytes, or $null when it cannot be downloaded.
    try { return , (Get-RemoteBytes $Url $MaxBytes) }
    catch { Write-Log "Not downloaded: $Url ($_)"; return $null }
}

function Update-Config {
    # Returns the repository's config.json, saved locally, or the local one if the
    # repository's copy is unavailable or invalid.
    $local = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $bytes = Get-Download (Get-RawUrl $local 'Src/config.json') 256KB
    if ($null -eq $bytes) { return $local }

    try {
        $remote = [Text.Encoding]::UTF8.GetString($bytes).TrimStart([char]0xFEFF) | ConvertFrom-Json
        if (-not (Test-Config $remote $local)) { throw 'it is incomplete or names another repository or task' }
    }
    catch {
        Write-Log "Keeping the local config.json, the repository's copy is invalid: $_"
        return $local
    }
    [IO.File]::WriteAllBytes($ConfigPath, $bytes)
    return $remote
}

function Start-Uninstall {
    # uninstall.ps1 deletes this folder, so run a copy of it once this process has exited.
    $copy = Join-Path $env:TEMP 'wallpaper_countdown_uninstall'
    New-Item -ItemType Directory -Force -Path $copy | Out-Null
    Copy-Item -LiteralPath "$PSScriptRoot\uninstall.ps1", "$PSScriptRoot\SetupWindow.ps1" -Destination $copy -Force
    Start-Process powershell.exe -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$copy\uninstall.ps1`" -WaitForProcess $PID"
}

function Get-Targets($Config) {
    # Where to show the countdown: as chosen in the installer, else as in config.json.
    $settings = Join-Path $AppDir 'settings.json'
    if (Test-Path $settings) { return (Get-Content -LiteralPath $settings -Raw -Encoding UTF8 | ConvertFrom-Json).targets }
    return $Config.wallpaper.targets
}

function Request-Key([byte[]]$Encrypted) {
    # Asks the user for the key at most once every 20 hours, and keeps it only if it
    # decrypts the image. Returns the decrypted image, or $null.
    $askedFile = Join-Path $CacheDir 'key-asked.txt'
    if ((Test-Path $askedFile) -and (Get-Item $askedFile).LastWriteTime -gt (Get-Date).AddHours(-20)) { return $null }
    Set-Content -LiteralPath $askedFile -Value (Get-Date -Format s)

    for ($attempt = 0; $attempt -lt 3; $attempt++) {
        $key = Read-KeyFromUser -WrongKey:($attempt -gt 0)
        if (-not $key) { return $null }
        try { $image = Unprotect-WpeBytes $Encrypted $key }
        catch { Write-Log "The typed key was rejected: $_"; continue }
        Save-WpeKey $KeyPath $key
        Write-Log 'Saved the new image key.'
        return , $image
    }
    return $null
}

function Open-ImageBytes([byte[]]$Data, [string]$Name) {
    # Returns the image's bytes, or $null. A name ending in ".enc" is an encrypted image,
    # made with docs/index.html: the stored key opens it, and if it does not, the user is
    # asked for the key. Any other name is a plain image.
    $image = $Data
    if ($null -ne $image -and $Name.EndsWith('.enc', [StringComparison]::OrdinalIgnoreCase)) {
        $encrypted = $image
        $image = $null
        if (Test-Path $KeyPath) {
            try { $image = Unprotect-WpeBytes $encrypted (Read-WpeKey $KeyPath) }
            catch { Write-Log "The stored key did not open the image: $_" }
        }
        if ($null -eq $image) { $image = Request-Key $encrypted }
    }

    if ($null -eq $image -or -not (Test-ImageBytes $image)) { return $null }
    return , $image
}

function Get-RemoteImage([string]$Url) {
    # Returns the downloaded image's bytes, or $null.
    $image = Open-ImageBytes (Get-Download $Url) $Url
    if ($null -eq $image) { return $null }
    return , $image
}

function Get-PictureImage($Config, [string]$Path) {
    # Returns a dated picture's bytes, or $null. A picture installed with the app (from a
    # local package, in the app folder under the same path as in the repository) is used
    # as it is, with nothing downloaded: for networks that block downloads of images.
    # Otherwise it is downloaded from the repository.
    $safe = Get-SafeImagePath $Path
    if ($safe) {
        $local = Join-Path $AppDir ($safe -replace '/', [IO.Path]::DirectorySeparatorChar)
        if (Test-Path -LiteralPath $local -PathType Leaf) {
            Write-Log "Using the installed picture $safe."
            $image = Open-ImageBytes ([IO.File]::ReadAllBytes($local)) $safe
            if ($null -eq $image) { return $null }
            return , $image
        }
    }
    $image = Get-RemoteImage (Get-RawUrl $Config $Path)
    if ($null -eq $image) { return $null }
    return , $image
}

function Get-BaseImage($Config, [string]$ImagePath = $Config.github.imagePath) {
    # Returns the path of the image to draw on: a fresh download, else the last one. It is
    # downloaded each time, and the only picture kept on the computer, in %TEMP%.
    $imagePath = Get-SafeImagePath $ImagePath
    if (-not $imagePath) { throw "Unsupported image path: $ImagePath" }

    $lastDownload = Join-Path $ImagesDir 'base-image'
    $image = Get-RemoteImage (Get-RawUrl $Config $imagePath)
    if ($null -ne $image) {
        [IO.File]::WriteAllBytes($lastDownload, $image)
        return $lastDownload
    }
    if (Test-Path $lastDownload) { return $lastDownload }
    throw "The image $imagePath could not be downloaded or opened, and there is no earlier one."
}

New-Item -ItemType Directory -Force -Path $LogDir, $CacheDir, $ImagesDir | Out-Null
Get-ChildItem $LogDir -Filter 'daily_run_*.log' | Sort-Object Name -Descending | Select-Object -Skip 30 | Remove-Item

function Show-Wallpaper($Config, [string]$BasePath, [string]$Text) {
    $wallpaper = Join-Path $ImagesDir 'wallpaper.png'
    Export-CountdownImage $BasePath $wallpaper $Text

    $targets = Get-Targets $Config
    if ($targets.desktop -ne $false) {
        # A copy with a new name each time: for a path it already shows, Windows can keep
        # the old picture on the desktop although the file changed.
        $desktopFile = Join-Path $ImagesDir ('desktop-{0:yyyyMMddHHmmss}.png' -f (Get-Date))
        Copy-Item -LiteralPath $wallpaper -Destination $desktopFile
        Set-DesktopWallpaper $desktopFile
        Get-ChildItem -LiteralPath $ImagesDir -Filter 'desktop-*.png' | Where-Object FullName -NE $desktopFile |
            Remove-Item -Force -ErrorAction SilentlyContinue
        Write-Log 'Desktop wallpaper set.'
    }
    if ($targets.lockScreen -eq $true) {
        Set-LockScreenImage $wallpaper
        # Tells uninstall.ps1 to restore the lock screen.
        Set-Content -LiteralPath (Join-Path $CacheDir 'lockscreen-applied.flag') -Value ''
        Write-Log 'Lock screen set.'
    }
}

function Test-Shown($Config, [string]$Stamp) {
    # True when the picture named by $Stamp was set by an earlier run and is still the
    # desktop wallpaper.
    $shownFile = Join-Path $CacheDir 'shown.txt'
    if (-not (Test-Path $shownFile) -or (Get-Content -LiteralPath $shownFile -Raw).Trim() -ne $Stamp) { return $false }
    if (-not (Test-Path (Join-Path $ImagesDir 'wallpaper.png'))) { return $false }
    if ((Get-Targets $Config).desktop -eq $false) { return $true }
    $desktop = Get-DesktopWallpaper
    return [bool]($desktop -and $desktop.StartsWith($ImagesDir, [StringComparison]::OrdinalIgnoreCase) -and (Test-Path -LiteralPath $desktop))
}

function Invoke-Countdown {
    $config = Update-Config
    $days = Get-DaysRemaining $config
    if ($days -le 0) {
        Write-Log 'The countdown is over; uninstalling.'
        Start-Uninstall
        return
    }
    Show-Wallpaper $config (Get-BaseImage $config) $config.wallpaper.text.Replace('{days}', $days)
}

function Invoke-DailyPicture($Config) {
    # $Config is the local config.json: when its picture is already shown, the repository
    # is not asked at all.
    $picture = Get-DailyPicture $Config ([datetime]::UtcNow)
    if (-not $picture.Remove -and $picture.Path -and (Test-Shown $Config "$($picture.Date.ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)) $($picture.Path)")) { return }

    $Config = Update-Config
    if (-not $Config.wallpaper.daily) { Invoke-Countdown; return }
    $picture = Get-DailyPicture $Config ([datetime]::UtcNow)
    $date = $picture.Date.ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
    if ($picture.Remove) {
        Write-Log "The pictures ended on $($Config.wallpaper.daily.removeDate); uninstalling."
        Start-Uninstall
        return
    }
    if (-not $picture.Path) {
        Write-Log "No picture for $date; the first is for $($Config.wallpaper.daily.firstDate)."
        return
    }

    $image = Get-PictureImage $Config $picture.Path
    if ($null -eq $image) {
        # The picture shown stays; a later run tries again.
        Write-Log "The picture for $date, $($picture.Path), could not be downloaded or opened."
        return
    }
    $basePath = Join-Path $ImagesDir 'base-image'
    [IO.File]::WriteAllBytes($basePath, $image)

    $text = $Config.wallpaper.text
    if ($text) { $text = $text.Replace('{days}', ([datetime]$Config.wallpaper.targetDate - $picture.Date).Days) }
    Show-Wallpaper $Config $basePath $text
    Set-Content -LiteralPath (Join-Path $CacheDir 'shown.txt') -Value "$date $($picture.Path)"
    Write-Log "Showing the picture for $date."
}

try {
    $local = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($local.wallpaper.daily) { Invoke-DailyPicture $local } else { Invoke-Countdown }
}
catch {
    Write-Log "Failed: $_"
    exit 1
}
