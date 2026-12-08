param([switch]$Force)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
Import-Module (Join-Path $PSHOME 'Modules/Microsoft.PowerShell.Utility/Microsoft.PowerShell.Utility.psd1')
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$repository = 'ryukikiyomizu/TECHMANIA-T2-Releases'
$archiveName = 'TECHMANIA-Update.zip'
$checksumName = 'TECHMANIA-Update.zip.sha256'
$gameRoot = [IO.Path]::GetFullPath((Split-Path -Parent $MyInvocation.MyCommand.Path))
$gameRootPrefix = $gameRoot.TrimEnd('\') + '\'
$installedTagPath = Join-Path $gameRoot '.techmania-release'
$launcherPath = Join-Path $gameRoot 'MXGG-TECHMANIA-Launcher.exe'
$stagedLauncherPath = Join-Path $gameRoot 'MXGG-TECHMANIA-Launcher.update'
$legacyStagedLauncherPath = Join-Path $gameRoot 'TECHMANIA-Launcher.exe'
$launcherSwapPath = Join-Path $gameRoot 'TECHMANIA-Launcher-Swap.ps1'
$launcherLogPath = Join-Path $gameRoot 'TECHMANIA-Launcher.log'

function Write-Step([string]$message) {
    Write-Host "[TECHMANIA Updater] $message"
}

function Get-LatestReleaseTag([hashtable]$headers) {
    $page = Invoke-WebRequest -UseBasicParsing -Method Head -TimeoutSec 8 -Headers $headers -Uri "https://github.com/$repository/releases/latest"
    $uri = if ($page.BaseResponse -is [Net.HttpWebResponse]) {
        $page.BaseResponse.ResponseUri
    } else {
        $page.BaseResponse.RequestMessage.RequestUri
    }
    $prefix = "/$repository/releases/tag/"
    if ($null -eq $uri -or $uri.Scheme -ne 'https' -or $uri.Host -ne 'github.com' -or
        -not $uri.AbsolutePath.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
        throw 'GitHub did not return a cabinet release.'
    }
    $tag = [Uri]::UnescapeDataString($uri.AbsolutePath.Substring($prefix.Length))
    if ($tag -notmatch '^[a-z0-9][a-z0-9._-]{0,127}$') {
        throw 'GitHub returned an invalid cabinet release tag.'
    }
    return $tag
}

function Test-ReleaseConnectionFailure([Exception]$failure) {
    for ($cause = $failure; $null -ne $cause; $cause = $cause.InnerException) {
        if ($cause -is [Net.WebException] -and $cause.Status -in @(
            'NameResolutionFailure', 'ProxyNameResolutionFailure', 'ConnectFailure',
            'Timeout', 'ConnectionClosed', 'ReceiveFailure', 'SendFailure', 'KeepAliveFailure'
        )) { return $true }
    }
    return $false
}

function Save-UpdateArchive([string]$uri, [string]$destination, [string]$userAgent) {
    $request = [Net.WebRequest]::CreateHttp($uri)
    $request.UserAgent = $userAgent
    $request.Timeout = 120000
    $request.ReadWriteTimeout = 120000
    $response = $request.GetResponse()
    try {
        $total = $response.ContentLength
        $received = 0L
        Write-Step "Download progress $received $total"
        $lastReported = $received
        $interval = [Diagnostics.Stopwatch]::StartNew()
        $buffer = [byte[]]::new(128 * 1024)
        $source = $response.GetResponseStream()
        $file = [IO.File]::Create($destination)
        try {
            while ($true) {
                try { $count = $source.Read($buffer, 0, $buffer.Length) }
                catch [IO.IOException] {
                    throw [Net.WebException]::new('Update download was interrupted.', $_.Exception,
                        [Net.WebExceptionStatus]::ReceiveFailure, $null)
                }
                if ($count -eq 0) { break }
                $file.Write($buffer, 0, $count)
                $received += $count
                if ($lastReported -eq 0 -or $interval.ElapsedMilliseconds -ge 250) {
                    Write-Step "Download progress $received $total"
                    $lastReported = $received
                    $interval.Restart()
                }
            }
        }
        finally {
            $file.Dispose()
        }
        if ($total -ge 0 -and $received -lt $total) {
            throw [Net.WebException]::new('Update download ended early.', [Net.WebExceptionStatus]::ReceiveFailure)
        }
        if ($received -ne $lastReported) { Write-Step "Download progress $received $total" }
    }
    finally {
        $response.Dispose()
    }
}

function Get-CabinetBuildVersion([string]$tag) {
    if ($tag -match '^v([0-9]+[.][0-9]+[.][0-9]+)-t2[.]([0-9]{8})[.]([0-9]+)$') {
        $base = [version] $Matches[1]
        $build = [version] "$($Matches[2]).$($Matches[3])"
        return [pscustomobject]@{ Base = $base; Build = $build }
    }
    return $null
}

function Remove-LegacyLauncher {
    if (Test-Path -LiteralPath $legacyStagedLauncherPath -PathType Leaf) {
        Remove-Item -LiteralPath $legacyStagedLauncherPath -Force -ErrorAction SilentlyContinue
    }
}

function Assert-GameStopped {
    $gamePath = Join-Path $gameRoot 'TECHMANIA.exe'
    $instances = Get-Process -Name 'TECHMANIA' -ErrorAction SilentlyContinue
    foreach ($game in $instances) {
        if ($game.HasExited) { continue }
        $runningPath = $game.Path
        if ($game.HasExited) { continue }
        if ([string]::IsNullOrEmpty($runningPath)) {
            throw "Cannot verify TECHMANIA PID $($game.Id). Close it before installing an update."
        }
        if ($runningPath.Equals($gamePath, [StringComparison]::OrdinalIgnoreCase)) {
            throw 'Close TECHMANIA before installing an update.'
        }
    }
}

function Stop-CabinetPublisher {
    $publisherPath = Join-Path $gameRoot 'MXGG-CabinetSync.exe'
    foreach ($publisher in (Get-Process -Name 'MXGG-CabinetSync' -ErrorAction SilentlyContinue)) {
        try {
            if ($publisher.HasExited) { continue }
            $null = $publisher.Handle
            if (-not [string]::Equals($publisher.Path, $publisherPath, [StringComparison]::OrdinalIgnoreCase)) { continue }
            $publisher.Kill()
            if (-not $publisher.WaitForExit(5000)) { throw 'Could not stop cabinet sync for the update.' }
        }
        catch {
            if (-not $publisher.HasExited) { throw }
        }
        finally {
            $publisher.Dispose()
        }
    }
}

function Install-StagedLauncher {
    $pendingLauncherPath = if (Test-Path -LiteralPath $stagedLauncherPath -PathType Leaf) {
        $stagedLauncherPath
    }
    elseif (Test-Path -LiteralPath $legacyStagedLauncherPath -PathType Leaf) {
        $legacyStagedLauncherPath
    }
    else {
        return
    }

    if ((Test-Path -LiteralPath $launcherPath -PathType Leaf) -and
        (Get-FileHash -LiteralPath $launcherPath -Algorithm SHA256).Hash -eq
        (Get-FileHash -LiteralPath $pendingLauncherPath -Algorithm SHA256).Hash) {
        Remove-Item -LiteralPath $pendingLauncherPath -Force
        Remove-LegacyLauncher
        return
    }

    try {
        Copy-Item -LiteralPath $pendingLauncherPath -Destination $launcherPath -Force
        Remove-Item -LiteralPath $pendingLauncherPath -Force
        Remove-LegacyLauncher
        Write-Step 'Launcher updated.'
    }
    catch {
        if (-not (Test-Path -LiteralPath $launcherSwapPath -PathType Leaf)) {
            Write-Step 'Launcher update is staged but the swap helper is missing.'
            return
        }

        $windowsRoot = if ([string]::IsNullOrWhiteSpace($env:SystemRoot)) { 'C:\Windows' } else { $env:SystemRoot }
        $powerShell = Join-Path $windowsRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $arguments = @(
            '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass',
            '-File', ('"{0}"' -f $launcherSwapPath),
            '-StagedPath', ('"{0}"' -f $pendingLauncherPath),
            '-TargetPath', ('"{0}"' -f $launcherPath),
            '-CleanupPath', ('"{0}"' -f $legacyStagedLauncherPath),
            '-LogPath', ('"{0}"' -f $launcherLogPath)
        )
        Start-Process -FilePath $powerShell -ArgumentList $arguments -WindowStyle Hidden
        Write-Step 'Launcher update will finish after this launcher closes.'
    }
}

$contactingReleaseServer = $false
try {
    Assert-GameStopped
    Install-StagedLauncher
    Write-Step 'Checking GitHub Releases...'
    $headers = @{
        'User-Agent' = 'TECHMANIA-T2-Updater'
    }
    $contactingReleaseServer = $true
    $releaseTag = Get-LatestReleaseTag $headers
    $contactingReleaseServer = $false

    $installedTag = ''
    if (Test-Path -LiteralPath $installedTagPath) {
        $installedTag = (Get-Content -LiteralPath $installedTagPath -Raw).Trim()
    }
    if (-not $Force -and $installedTag -eq $releaseTag) {
        Write-Step "Already up to date ($releaseTag)."
        exit 0
    }
    if (-not $Force) {
        $installedBuild = Get-CabinetBuildVersion $installedTag
        $latestBuild = Get-CabinetBuildVersion $releaseTag
        if ($installedBuild -and $latestBuild -and ($installedBuild.Base -gt $latestBuild.Base -or
            ($installedBuild.Base -eq $latestBuild.Base -and $installedBuild.Build -gt $latestBuild.Build))) {
            Write-Step "Installed cabinet build is newer ($installedTag)."
            exit 0
        }
    }

    $assetBase = "https://github.com/$repository/releases/download/$releaseTag"

    $tempRoot = Join-Path ([IO.Path]::GetTempPath()) ('TECHMANIA-Updater-' + [Guid]::NewGuid().ToString('N'))
    $downloadedArchive = Join-Path $tempRoot $archiveName
    $downloadedChecksum = Join-Path $tempRoot $checksumName
    $stagingRoot = Join-Path $tempRoot 'staging'
    New-Item -ItemType Directory -Path $tempRoot, $stagingRoot -Force | Out-Null

    try {
        Write-Step "Downloading $releaseTag..."
        $contactingReleaseServer = $true
        Invoke-WebRequest -UseBasicParsing -Headers $headers -Uri "$assetBase/$checksumName" -OutFile $downloadedChecksum -TimeoutSec 8
        Save-UpdateArchive "$assetBase/$archiveName" $downloadedArchive $headers['User-Agent']
        $contactingReleaseServer = $false

        Write-Step 'Verifying the update checksum...'
        $expectedHash = ((Get-Content -LiteralPath $downloadedChecksum -Raw).Trim() -split '\s+')[0].ToUpperInvariant()
        $actualHash = (Get-FileHash -LiteralPath $downloadedArchive -Algorithm SHA256).Hash.ToUpperInvariant()
        if ($expectedHash -ne $actualHash) {
            throw 'Downloaded update failed SHA-256 verification.'
        }

        Write-Step 'Extracting verified update...'
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [IO.Compression.ZipFile]::ExtractToDirectory($downloadedArchive, $stagingRoot)

        $hasClient = Test-Path -LiteralPath (Join-Path $stagingRoot 'TECHMANIA.exe')
        $hasT2Theme = Test-Path -LiteralPath (Join-Path $stagingRoot 'Themes\Technika 2.tmtheme')
        $launcherUpdatePath = Join-Path $stagingRoot 'MXGG-TECHMANIA-Launcher.update'
        $publisherUpdatePath = Join-Path $stagingRoot 'MXGG-CabinetSync.exe'
        $hasLauncherUpdate = Test-Path -LiteralPath $launcherUpdatePath -PathType Leaf
        if (-not $hasClient -and -not $hasT2Theme -and -not $hasLauncherUpdate) {
            throw 'Update package contains neither a client, the Technika 2 theme, nor a launcher update.'
        }

        $requiredFiles = @()
        if ($hasClient) {
            $requiredFiles += @(
                'TECHMANIA.exe',
                'TECHMANIA_Data\Managed\Assembly-CSharp.dll',
                'TECHMANIA_Data\Plugins\x86_64\TechmaniaNfcHook.dll',
                'Themes\Default.tmtheme'
            )
        }
        if ($hasT2Theme) {
            $requiredFiles += 'Themes\Technika 2.tmtheme'
        }
        foreach ($relativePath in $requiredFiles) {
            if (-not (Test-Path -LiteralPath (Join-Path $stagingRoot $relativePath))) {
                throw "Update package is incomplete: $relativePath"
            }
        }
        if (-not $hasClient) {
            $unexpectedFile = Get-ChildItem -LiteralPath $stagingRoot -File -Recurse |
                Where-Object { $_.Extension -ne '.tmtheme' -and
                    -not $_.FullName.Equals($launcherUpdatePath, [StringComparison]::OrdinalIgnoreCase) -and
                    -not $_.FullName.Equals($publisherUpdatePath, [StringComparison]::OrdinalIgnoreCase) } |
                Select-Object -First 1
            if ($null -ne $unexpectedFile) {
                throw "Selective update contains an unsupported file: $($unexpectedFile.Name)"
            }
        }

        Assert-GameStopped
        if (Test-Path -LiteralPath $publisherUpdatePath -PathType Leaf) { Stop-CabinetPublisher }
        $backupRoot = Join-Path $tempRoot 'backup'
        $installedFiles = @()
        $backedUpFiles = @()
        $staleTutorial = $null
        $staleTutorialBackup = $null
        $markerBackup = Join-Path $backupRoot '.techmania-release'
        $installComplete = $false
        New-Item -ItemType Directory -Path $backupRoot -Force | Out-Null

        try {
            Write-Step 'Installing update...'
            foreach ($sourceFile in Get-ChildItem -LiteralPath $stagingRoot -File -Recurse | Sort-Object FullName) {
                $relativePath = $sourceFile.FullName.Substring($stagingRoot.Length).TrimStart([char[]]@('\', '/'))
                $destination = [IO.Path]::GetFullPath((Join-Path $gameRoot $relativePath))
                if (-not $destination.StartsWith($gameRootPrefix, [StringComparison]::OrdinalIgnoreCase)) {
                    throw "Unsafe path in update package: $relativePath"
                }

                if (Test-Path -LiteralPath $destination) {
                    if (-not (Test-Path -LiteralPath $destination -PathType Leaf)) {
                        throw "Update destination is not a file: $relativePath"
                    }
                    $backup = Join-Path $backupRoot (Join-Path 'files' $relativePath)
                    New-Item -ItemType Directory -Path (Split-Path -Parent $backup) -Force | Out-Null
                    Copy-Item -LiteralPath $destination -Destination $backup -Force
                    $backedUpFiles += [pscustomobject]@{ Source = $backup; Destination = $destination }
                }
                else {
                    $installedFiles += $destination
                }

                New-Item -ItemType Directory -Path (Split-Path -Parent $destination) -Force | Out-Null
                Copy-Item -LiteralPath $sourceFile.FullName -Destination $destination -Force
            }

            $bundledTutorial = Join-Path $stagingRoot 'TECHMANIA_Data\StreamingAssets\Tracks\T2 Arcade Tutorial\track.tech'
            if ($hasClient -and (Test-Path -LiteralPath $bundledTutorial)) {
                $staleTutorial = [IO.Path]::GetFullPath((Join-Path $gameRoot 'Tracks\T2 Arcade Tutorial'))
                $tracksRoot = [IO.Path]::GetFullPath((Join-Path $gameRoot 'Tracks'))
                if ($staleTutorial.StartsWith($tracksRoot, [StringComparison]::OrdinalIgnoreCase) -and
                    (Test-Path -LiteralPath $staleTutorial)) {
                    $staleTutorialBackup = Join-Path $backupRoot 'stale-tutorial'
                    Copy-Item -LiteralPath $staleTutorial -Destination $staleTutorialBackup -Recurse -Force
                    Remove-Item -LiteralPath $staleTutorial -Recurse -Force
                }
            }

            if (Test-Path -LiteralPath $installedTagPath -PathType Leaf) {
                Copy-Item -LiteralPath $installedTagPath -Destination $markerBackup -Force
            }
            Set-Content -LiteralPath $installedTagPath -Value $releaseTag -Encoding ASCII
            $installComplete = $true
        }
        finally {
            if (-not $installComplete) {
                Write-Step 'Rolling back incomplete update...'
                try {
                    foreach ($destination in $installedFiles) {
                        if (Test-Path -LiteralPath $destination -PathType Leaf) {
                            Remove-Item -LiteralPath $destination -Force
                        }
                    }
                    foreach ($backup in $backedUpFiles) {
                        New-Item -ItemType Directory -Path (Split-Path -Parent $backup.Destination) -Force | Out-Null
                        Copy-Item -LiteralPath $backup.Source -Destination $backup.Destination -Force
                    }
                    if ($null -ne $staleTutorialBackup -and (Test-Path -LiteralPath $staleTutorialBackup)) {
                        if (Test-Path -LiteralPath $staleTutorial) {
                            Remove-Item -LiteralPath $staleTutorial -Recurse -Force
                        }
                        Move-Item -LiteralPath $staleTutorialBackup -Destination $staleTutorial -Force
                    }
                    if (Test-Path -LiteralPath $markerBackup -PathType Leaf) {
                        Copy-Item -LiteralPath $markerBackup -Destination $installedTagPath -Force
                    }
                    elseif (Test-Path -LiteralPath $installedTagPath -PathType Leaf) {
                        Remove-Item -LiteralPath $installedTagPath -Force
                    }
                }
                catch {
                    Write-Step "Rollback warning: $($_.Exception.Message)"
                }
            }
        }

        Install-StagedLauncher
        Write-Step "Updated successfully to $releaseTag."
    }
    finally {
        if (Test-Path -LiteralPath $tempRoot) {
            Remove-Item -LiteralPath $tempRoot -Recurse -Force
        }
    }
}
catch {
    if ($contactingReleaseServer -and (Test-ReleaseConnectionFailure $_.Exception)) {
        Write-Step 'Could not reach the release channel. The installed build is ready to launch offline.'
        exit 2
    }
    Write-Host "[TECHMANIA Updater] ERROR: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
