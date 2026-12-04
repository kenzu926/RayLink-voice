[CmdletBinding()]
param(
    [string]$TargetRoot = '',
    [string]$StandRoot = '',
    [string]$Profile = '',
    [switch]$DryRun,
    [switch]$NoStandOverlay
)

$ErrorActionPreference = 'Stop'
$BundleRoot = (Resolve-Path -LiteralPath $PSScriptRoot).Path
$ModuleNames = @('Anomaly Coop - Engine', 'Anomaly Coop - Core', 'Anomaly Coop - GAMMA')
$RetiredCoreScripts = @(
    'coop_core_world_news.script',
    'coop_srv_ceasefire.script',
    'coop_credit_rank.script',
    'coop_debug_drain.script',
    'coop_env.script'
)
$Stamp = Get-Date -Format 'yyyyMMdd-HHmmss'

function Get-UserConfigPath {
    if ($env:LOCALAPPDATA) { return Join-Path $env:LOCALAPPDATA 'RayLink\raylink-coop-install.json' }
    if ($env:APPDATA) { return Join-Path $env:APPDATA 'RayLink\raylink-coop-install.json' }
    if ($env:USERPROFILE) { return Join-Path $env:USERPROFILE 'AppData\Local\RayLink\raylink-coop-install.json' }
    throw 'Could not determine a writable user configuration directory.'
}

function Get-ConfiguredManagedBuild {
    $configPath = Get-UserConfigPath
    if (-not (Test-Path -LiteralPath $configPath -PathType Leaf)) { return '' }
    $config = [IO.File]::ReadAllText($configPath) | ConvertFrom-Json
    $candidate = [string]$config.installRoot
    if ($candidate -and
        (Test-Path -LiteralPath (Join-Path $candidate '.raylink-build.json') -PathType Leaf)) {
        return [IO.Path]::GetFullPath($candidate)
    }
    return ''
}

function Test-StandRoot([string]$Path) {
    return (Test-Path -LiteralPath (Join-Path $Path 'bin') -PathType Container) -and
        (Test-Path -LiteralPath (Join-Path $Path 'gamedata') -PathType Container) -and
        ((Test-Path -LiteralPath (Join-Path $Path 'fsgame_a.ltx')) -or
         (Test-Path -LiteralPath (Join-Path $Path 'fsgame.ltx')))
}

function Test-Mo2Root([string]$Path) {
    return (Test-Path -LiteralPath (Join-Path $Path 'ModOrganizer.ini') -PathType Leaf) -and
        (Test-Path -LiteralPath (Join-Path $Path 'profiles') -PathType Container)
}

function Read-IniValue([string]$IniText, [string]$Name) {
    $pattern = '(?im)^\s*' + [regex]::Escape($Name) + '=(?:@ByteArray\((.*?)\)|(.*?))\s*$'
    $match = [regex]::Match($IniText, $pattern)
    if (-not $match.Success) { return '' }
    $value = if ($match.Groups[1].Success) { $match.Groups[1].Value } else { $match.Groups[2].Value }
    return $value.Trim().Replace('\\', '\')
}

function Resolve-Mo2Directory([string]$Mo2Root, [string]$Configured, [string]$DefaultName) {
    if ([string]::IsNullOrWhiteSpace($Configured) -or $Configured -match '^@Invalid') {
        return Join-Path $Mo2Root $DefaultName
    }
    $value = $Configured.Replace('%BASE_DIR%', $Mo2Root)
    if ([IO.Path]::IsPathRooted($value)) { return [IO.Path]::GetFullPath($value) }
    return [IO.Path]::GetFullPath((Join-Path $Mo2Root $value))
}

function Get-Mo2Info([string]$Mo2Root) {
    if (-not (Test-Mo2Root $Mo2Root)) { throw "MO2 root must contain ModOrganizer.ini and profiles: $Mo2Root" }
    $iniText = [IO.File]::ReadAllText((Join-Path $Mo2Root 'ModOrganizer.ini'))
    $gamePath = Read-IniValue $iniText 'gamePath'
    $selectedProfile = Read-IniValue $iniText 'selected_profile'
    if ([string]::IsNullOrWhiteSpace($gamePath)) { throw "gamePath was not found in $Mo2Root\ModOrganizer.ini" }
    $modsPath = Resolve-Mo2Directory $Mo2Root (Read-IniValue $iniText 'mod_directory') 'mods'
    $profilesPath = Resolve-Mo2Directory $Mo2Root (Read-IniValue $iniText 'profile_directory') 'profiles'
    if (-not (Test-Path -LiteralPath $modsPath -PathType Container)) {
        throw "MO2 mod directory was not found: $modsPath"
    }
    if (-not (Test-Path -LiteralPath $profilesPath -PathType Container)) {
        throw "MO2 profile directory was not found: $profilesPath"
    }
    return [pscustomobject]@{
        Root = $Mo2Root
        GamePath = $gamePath
        SelectedProfile = $selectedProfile
        ModsPath = $modsPath
        ProfilesPath = $profilesPath
    }
}

function Get-ModuleRootFromStand([string]$Path) {
    $manifestPath = Join-Path $Path '.raylink-stand.json'
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) { return '' }
    $manifest = [IO.File]::ReadAllText($manifestPath) | ConvertFrom-Json
    foreach ($entry in $manifest.entries) {
        $source = ([string]$entry.source).Replace('/', '\')
        $match = [regex]::Match($source, '^(.*?)[\\/]Anomaly Coop - Engine[\\/]')
        if ($match.Success) {
            $candidate = $match.Groups[1].Value
            if (($ModuleNames | Where-Object {
                Test-Path -LiteralPath (Join-Path $candidate $_) -PathType Container
            }).Count -eq $ModuleNames.Count) {
                return $candidate
            }
        }
    }
    return ''
}

function Get-StandCandidates {
    $candidates = New-Object System.Collections.Generic.List[string]
    if ($env:RAYLINK_STAND_ROOT) { $candidates.Add($env:RAYLINK_STAND_ROOT) }
    $configPath = Get-UserConfigPath
    if (Test-Path -LiteralPath $configPath -PathType Leaf) {
        $config = [IO.File]::ReadAllText($configPath) | ConvertFrom-Json
        if ($config.standRoot) { $candidates.Add([string]$config.standRoot) }
    }
    foreach ($drive in [IO.DriveInfo]::GetDrives()) {
        if (-not $drive.IsReady -or $drive.DriveType -ne [IO.DriveType]::Fixed) { continue }
        foreach ($suffix in @(
            'games\RayLinkGamesGamma\GAMMA\game-dev',
            'RayLinkGamesGamma\GAMMA\game-dev',
            'Games\RayLinkGamesGamma\GAMMA\game-dev',
            'games\GAMMA\game-dev'
        )) {
            $candidates.Add((Join-Path $drive.RootDirectory.FullName $suffix))
        }
    }
    if ($TargetRoot -and (Test-Path -LiteralPath (Join-Path $TargetRoot 'game-dev'))) {
        $candidates.Add((Join-Path $TargetRoot 'game-dev'))
    }
    return @($candidates | Where-Object { Test-StandRoot $_ } |
        Group-Object { $_.ToLowerInvariant() } | ForEach-Object { $_.Group[0] })
}

function Get-Mo2Candidates {
    $candidates = New-Object System.Collections.Generic.List[string]
    if ($env:RAYLINK_MO2_ROOT) { $candidates.Add($env:RAYLINK_MO2_ROOT) }
    foreach ($drive in [IO.DriveInfo]::GetDrives()) {
        if (-not $drive.IsReady -or $drive.DriveType -ne [IO.DriveType]::Fixed) { continue }
        foreach ($suffix in @(
            'games\RayLinkGamesGamma\GAMMA\mo2',
            'RayLinkGamesGamma\GAMMA\mo2',
            'Games\RayLinkGamesGamma\GAMMA\mo2'
        )) {
            $candidates.Add((Join-Path $drive.RootDirectory.FullName $suffix))
        }
    }
    return @($candidates | Where-Object { Test-Mo2Root $_ } |
        Group-Object { $_.ToLowerInvariant() } | ForEach-Object { $_.Group[0] })
}

function Select-Path([string[]]$Paths, [string]$Prompt) {
    if ($Paths.Count -eq 1) { return $Paths[0] }
    if ($Paths.Count -gt 1) {
        for ($i = 0; $i -lt $Paths.Count; $i++) {
            Write-Host ('  {0}. {1}' -f ($i + 1), $Paths[$i])
        }
        $choice = Read-Host $Prompt
        $number = 0
        if (-not [int]::TryParse($choice, [ref]$number) -or $number -lt 1 -or $number -gt $Paths.Count) {
            throw 'The selected path number is invalid.'
        }
        return $Paths[$number - 1]
    }
    return ''
}

function Install-ModuleFolder([string]$Source, [string]$Destination, [string]$BackupRoot, [bool]$CreateMo2Metadata) {
    $sourceFull = [IO.Path]::GetFullPath($Source).TrimEnd('\')
    $destinationFull = [IO.Path]::GetFullPath($Destination).TrimEnd('\')
    if ($sourceFull.Equals($destinationFull, [StringComparison]::OrdinalIgnoreCase)) {
        Write-Host "Already in bundle location: $Destination"
        return
    }
    Write-Host "Install: $Source -> $Destination"
    if ($DryRun) { return }

    $stage = Join-Path (Split-Path -Parent $Destination) ('.raylink-stage-' + [guid]::NewGuid().ToString('N'))
    $backup = Join-Path $BackupRoot (Split-Path -Leaf $Destination)
    New-Item -ItemType Directory -Force -Path $stage | Out-Null
    $movedOld = $false
    try {
        Get-ChildItem -LiteralPath $Source -Force | ForEach-Object {
            Copy-Item -LiteralPath $_.FullName -Destination $stage -Recurse -Force
        }
        $oldMeta = Join-Path $Destination 'meta.ini'
        if ((Test-Path -LiteralPath $oldMeta -PathType Leaf) -and
            -not (Test-Path -LiteralPath (Join-Path $stage 'meta.ini'))) {
            Copy-Item -LiteralPath $oldMeta -Destination (Join-Path $stage 'meta.ini')
        }
        $stageMeta = Join-Path $stage 'meta.ini'
        if ($CreateMo2Metadata -and -not (Test-Path -LiteralPath $stageMeta)) {
            $metaText = @"
[General]
gameName=stalkeranomaly
modid=0
ignoredVersion=
version=0.1.0-dev+voice
newestVersion=
category="-1,"
nexusFileStatus=1
installationFile=RayLink-Voice-Bundle.zip
repository=
comments=RayLink Co-op development voice build

[installedFiles]
size=0
"@
            [IO.File]::WriteAllText($stageMeta, $metaText + "`r`n", (New-Object System.Text.UTF8Encoding($false)))
        }
        if (Test-Path -LiteralPath $Destination) {
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $backup) | Out-Null
            Move-Item -LiteralPath $Destination -Destination $backup
            $movedOld = $true
        }
        Move-Item -LiteralPath $stage -Destination $Destination
    } catch {
        if ($movedOld -and -not (Test-Path -LiteralPath $Destination) -and
            (Test-Path -LiteralPath $backup)) {
            Move-Item -LiteralPath $backup -Destination $Destination
        }
        throw
    } finally {
        if (Test-Path -LiteralPath $stage) {
            Remove-Item -LiteralPath $stage -Recurse -Force
        }
    }
}

function Update-Mo2Profile([string]$ProfilePath, [string]$ProfileName, [bool]$IsGamma, [string]$BackupRoot) {
    $modlist = Join-Path $ProfilePath 'modlist.txt'
    if (-not (Test-Path -LiteralPath $modlist -PathType Leaf)) {
        throw "MO2 modlist not found for profile '$ProfileName': $modlist"
    }
    $oldLines = [IO.File]::ReadAllLines($modlist)
    $kept = @($oldLines | Where-Object { $_ -notmatch '^[+-]Anomaly Coop - (Engine|Core|GAMMA)\s*$' })
    $newLines = New-Object System.Collections.Generic.List[string]
    if ($IsGamma) { $newLines.Add('+Anomaly Coop - GAMMA') }
    $newLines.Add('+Anomaly Coop - Core')
    foreach ($line in $kept) { $newLines.Add($line) }
    $newLines.Add('+Anomaly Coop - Engine')

    $oldText = [IO.File]::ReadAllText($modlist)
    $newline = if ($oldText.Contains("`r`n")) { "`r`n" } else { "`n" }
    $newText = [string]::Join($newline, $newLines) + $newline
    if ($newText -ceq $oldText) {
        Write-Host "MO2 profile already has the requested mod order: $ProfileName"
        return
    }
    Write-Host "Enable and order mods in profile: $ProfileName"
    if ($DryRun) { return }

    $backup = Join-Path $BackupRoot ("profiles\" + $ProfileName + '\modlist.txt')
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $backup) | Out-Null
    Copy-Item -LiteralPath $modlist -Destination $backup -Force
    $bytes = [IO.File]::ReadAllBytes($modlist)
    $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
    $encoding = if ($hasBom) { New-Object System.Text.UTF8Encoding($true) } else { New-Object System.Text.UTF8Encoding($false) }
    [IO.File]::WriteAllText($modlist, $newText, $encoding)
}

function Test-NoReparseInPath([string]$Root, [string]$RelativePath) {
    $current = $Root
    foreach ($part in $RelativePath.Split('\')) {
        $current = Join-Path $current $part
        if (Test-Path -LiteralPath $current) {
            $item = Get-Item -LiteralPath $current -Force
            if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
                throw "Refusing to write through a junction or symlink: $current"
            }
        }
    }
}

function Get-OverlayJobs([string]$PayloadRoot, [string]$GameStand) {
    $jobs = @{}
    $engineData = Join-Path $PayloadRoot 'Anomaly Coop - Engine\gamedata'
    $manifestPath = Join-Path $GameStand '.raylink-stand.json'
    $engineWinners = @{}
    if (Test-Path -LiteralPath $manifestPath -PathType Leaf) {
        $manifest = [IO.File]::ReadAllText($manifestPath) | ConvertFrom-Json
        foreach ($entry in $manifest.entries) {
            $sourceText = [string]$entry.source
            if ([string]::IsNullOrWhiteSpace($sourceText)) { continue }
            $source = $sourceText.Replace('/', '\')
            if ($source -match '(?i)[\\/]Anomaly Coop - Engine[\\/]gamedata[\\/]') {
                $engineWinners[([string]$entry.rel).Replace('/', '\').ToLowerInvariant()] = $true
            }
        }
    }
    if (Test-Path -LiteralPath $engineData -PathType Container) {
        foreach ($file in Get-ChildItem -LiteralPath $engineData -Recurse -File -Force) {
            $relative = $file.FullName.Substring($engineData.Length + 1)
            if ($engineWinners.ContainsKey(('gamedata\' + $relative).ToLowerInvariant())) {
                $jobs['gamedata\' + $relative] = $file.FullName
            }
        }
    }

    foreach ($layer in @(
        [pscustomobject]@{ Source = (Join-Path $PayloadRoot 'Anomaly Coop - Core\gamedata'); Name = 'Core' },
        [pscustomobject]@{ Source = (Join-Path $PayloadRoot 'Anomaly Coop - GAMMA\gamedata'); Name = 'GAMMA' }
    )) {
        if (-not (Test-Path -LiteralPath $layer.Source -PathType Container)) { continue }
        foreach ($file in Get-ChildItem -LiteralPath $layer.Source -Recurse -File -Force) {
            $relative = $file.FullName.Substring($layer.Source.Length + 1)
            $parts = $relative.Split('\')
            if ($file.Name -in @('axr_options.ltx', 'cache_dbg.ltx') -or
                $file.Extension.ToLowerInvariant() -in @('.bak', '.tmp', '.log', '.orig') -or
                $parts -contains 'temp' -or $parts -contains '__pycache__') {
                continue
            }
            $jobs['gamedata\' + $relative] = $file.FullName
        }
    }
    $engineExe = Join-Path $PayloadRoot 'Anomaly Coop - Engine\bin\AnomalyCoopDX11AVX.exe'
    if (Test-Path -LiteralPath $engineExe -PathType Leaf) {
        $jobs['bin\AnomalyCoopDX11AVX.exe'] = $engineExe
    }
    return $jobs
}

function Get-RetiredOwnedFiles([string]$GameStand, [string]$PayloadRoot) {
    $manifestPath = Join-Path $GameStand '.raylink-stand.json'
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) { return @() }
    $manifest = [IO.File]::ReadAllText($manifestPath) | ConvertFrom-Json
    $retired = New-Object System.Collections.Generic.List[string]
    foreach ($name in $RetiredCoreScripts) {
        $relative = 'gamedata\scripts\' + $name
        $payloadFile = Join-Path $PayloadRoot ('Anomaly Coop - Core\gamedata\scripts\' + $name)
        if (Test-Path -LiteralPath $payloadFile -PathType Leaf) { continue }
        if (-not (Test-Path -LiteralPath (Join-Path $GameStand $relative) -PathType Leaf)) { continue }
        $entry = $manifest.entries | Where-Object {
            ([string]$_.rel).Replace('/', '\').Equals($relative, [StringComparison]::OrdinalIgnoreCase)
        } | Select-Object -First 1
        if (-not $entry) { continue }
        $source = ([string]$entry.source).Replace('/', '\')
        if ($source -match '(?i)[\\/]Anomaly Coop - Core[\\/]gamedata[\\/]scripts[\\/]') {
            $retired.Add($relative)
        }
    }
    return $retired.ToArray()
}

function Update-Stand([string]$PayloadRoot, [string]$GameStand, [string]$BackupRoot) {
    if (-not (Test-StandRoot $GameStand)) { throw "Not a game stand: $GameStand" }
    $jobs = Get-OverlayJobs $PayloadRoot $GameStand
    $retired = Get-RetiredOwnedFiles $GameStand $PayloadRoot
    $todo = New-Object System.Collections.Generic.List[object]
    foreach ($relative in $jobs.Keys) {
        Test-NoReparseInPath $GameStand $relative
        $destination = Join-Path $GameStand $relative
        $same = $false
        if (Test-Path -LiteralPath $destination -PathType Leaf) {
            $same = (Get-FileHash -LiteralPath $jobs[$relative] -Algorithm SHA256).Hash -eq
                (Get-FileHash -LiteralPath $destination -Algorithm SHA256).Hash
        }
        if (-not $same) {
            $todo.Add([pscustomobject]@{ Relative = $relative; Source = $jobs[$relative]; Destination = $destination })
        }
    }
    Write-Host ('Stand overlay: {0} file(s) to update in {1}' -f $todo.Count, $GameStand)
    Write-Host ('Retired Coop scripts to remove: {0}' -f $retired.Count)
    if ($DryRun) { return }

    foreach ($relative in $retired) {
        $destination = Join-Path $GameStand $relative
        if (-not (Test-Path -LiteralPath $destination -PathType Leaf)) { continue }
        $backup = Join-Path (Join-Path $BackupRoot 'stand') $relative
        if (-not (Test-Path -LiteralPath $backup)) {
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $backup) | Out-Null
            Copy-Item -LiteralPath $destination -Destination $backup
        }
        Remove-Item -LiteralPath $destination -Force
        Write-Host "Removed obsolete Coop script: $relative"
    }

    foreach ($job in $todo) {
        $destination = $job.Destination
        $relative = $job.Relative
        if (Test-Path -LiteralPath $destination -PathType Leaf) {
            $backup = Join-Path (Join-Path $BackupRoot 'stand') $relative
            if (-not (Test-Path -LiteralPath $backup)) {
                New-Item -ItemType Directory -Force -Path (Split-Path -Parent $backup) | Out-Null
                Copy-Item -LiteralPath $destination -Destination $backup
            }
            Remove-Item -LiteralPath $destination -Force
        } else {
            $newList = Join-Path (Join-Path $BackupRoot 'stand') 'new_files.txt'
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $newList) | Out-Null
            Add-Content -LiteralPath $newList -Value $relative -Encoding UTF8
        }
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $destination) | Out-Null
        Copy-Item -LiteralPath $job.Source -Destination $destination -Force
    }
}

try {
    foreach ($name in $ModuleNames) {
        $source = Join-Path $BundleRoot $name
        if (-not (Test-Path -LiteralPath $source -PathType Container)) { throw "Bundle module missing: $source" }
    }
    $exeInBundle = Join-Path $BundleRoot 'Anomaly Coop - Engine\bin\AnomalyCoopDX11AVX.exe'
    if (-not (Test-Path -LiteralPath $exeInBundle -PathType Leaf)) { throw "Engine executable missing: $exeInBundle" }

    if (-not $StandRoot) {
        $standCandidates = Get-StandCandidates
        if ($standCandidates.Count -gt 0) {
            $StandRoot = Select-Path $standCandidates 'Choose the game-dev stand number'
        }
    }
    if ($StandRoot -and -not (Test-StandRoot $StandRoot)) { throw "Invalid stand root: $StandRoot" }

    $mo2Root = ''
    $installRoot = ''
    $installKind = ''
    if ($TargetRoot) {
        $TargetRoot = [IO.Path]::GetFullPath($TargetRoot)
        if (Test-StandRoot $TargetRoot) {
            if (-not $StandRoot) { $StandRoot = $TargetRoot }
            $installRoot = Get-ModuleRootFromStand $TargetRoot
        } elseif (Test-Mo2Root $TargetRoot) {
            $mo2Root = $TargetRoot
        } else {
            $installRoot = $TargetRoot
        }
    }

    if (-not $installRoot -and $StandRoot) {
        $installRoot = Get-ConfiguredManagedBuild
        if (-not $installRoot) { $installRoot = Get-ModuleRootFromStand $StandRoot }
        if (-not $installRoot) {
            $nearMo2 = Join-Path (Split-Path -Parent $StandRoot) 'mo2'
            if (Test-Mo2Root $nearMo2) { $mo2Root = $nearMo2 }
        }
    }
    if (-not $installRoot -and -not $mo2Root) {
        $mo2Candidates = Get-Mo2Candidates
        if ($mo2Candidates.Count -gt 0) {
            $mo2Root = Select-Path $mo2Candidates 'Choose the MO2 root number'
        }
    }
    if (-not $installRoot -and -not $mo2Root) {
        $entered = Read-Host 'Enter the MO2 root or RayLink build root (folder with ModOrganizer.ini or the three Coop folders)'
        if ([string]::IsNullOrWhiteSpace($entered)) { throw 'No installation path was selected.' }
        $entered = [IO.Path]::GetFullPath($entered.Trim('"'))
        if (Test-Mo2Root $entered) { $mo2Root = $entered } else { $installRoot = $entered }
    }

    $mo2 = $null
    if ($mo2Root) {
        $mo2 = Get-Mo2Info $mo2Root
        if (-not $Profile) { $Profile = $mo2.SelectedProfile }
        $profileDirs = @(Get-ChildItem -LiteralPath $mo2.ProfilesPath -Directory | Select-Object -ExpandProperty Name)
        if (-not $Profile -or $ProfileDirs -notcontains $Profile) {
            Write-Host ('Available MO2 profiles: ' + ($ProfileDirs -join ', '))
            $answer = Read-Host 'Enter the profile name to update'
            if ($profileDirs -notcontains $answer) { throw "Profile not found: $answer" }
            $Profile = $answer
        } elseif (-not $PSBoundParameters.ContainsKey('Profile') -and $profileDirs.Count -gt 1) {
            $answer = Read-Host "MO2 currently selects '$Profile'. Press Enter to use it, or type another profile"
            if ($answer) {
                if ($profileDirs -notcontains $answer) { throw "Profile not found: $answer" }
                $Profile = $answer
            }
        }
        $installRoot = $mo2.ModsPath
        if (-not $StandRoot) {
            $gameParent = Split-Path -Parent $mo2.GamePath
            $nearStand = Join-Path $gameParent 'game-dev'
            if (Test-StandRoot $nearStand) { $StandRoot = $nearStand }
        }
        $installKind = 'MO2'
    } else {
        if (-not (Test-Path -LiteralPath $installRoot -PathType Container)) {
            throw "Installation root not found: $installRoot"
        }
        $installKind = 'RayLink build'
        if (-not $StandRoot -and (Test-StandRoot (Join-Path $installRoot 'game-dev'))) {
            $StandRoot = Join-Path $installRoot 'game-dev'
        }
    }

    $launcherManagedBuild = $false
    if (-not $mo2 -and (Test-Path -LiteralPath (Join-Path $installRoot '.raylink-build.json') -PathType Leaf)) {
        if (-not $StandRoot -or $NoStandOverlay) {
            throw 'This is a launcher-managed build. Provide its game-dev stand and allow stand overlay; changing its packaged modules would invalidate .raylink-build.json.'
        }
        $launcherManagedBuild = $true
        $installKind = 'RayLink managed stand'
    }

    $PayloadRoot = if ($launcherManagedBuild) { $installRoot } else { $BundleRoot }
    $isGamma = ($Profile -match '(?i)GAMMA') -or ($mo2 -and $mo2.GamePath -match '(?i)\\GAMMA\\')
    $backupBase = if ($launcherManagedBuild) { Split-Path -Parent $StandRoot } elseif ($mo2) { $mo2.Root } else { $installRoot }
    $backupRoot = Join-Path $backupBase ("RayLink-Coop-Backup\" + $Stamp)
    Write-Host "Target type: $installKind"
    Write-Host "Install root: $installRoot"
    if ($mo2) { Write-Host "MO2 profile: $Profile" }
    if ($StandRoot -and -not $NoStandOverlay) { Write-Host "Game stand: $StandRoot" }
    Write-Host "Backup folder: $backupRoot"
    if ($StandRoot -and -not $NoStandOverlay) {
        $preflightJobs = Get-OverlayJobs $PayloadRoot $StandRoot
        foreach ($relative in $preflightJobs.Keys) {
            Test-NoReparseInPath $StandRoot $relative
        }
        foreach ($relative in (Get-RetiredOwnedFiles $StandRoot $PayloadRoot)) {
            Test-NoReparseInPath $StandRoot $relative
        }
    }
    if (-not $DryRun) {
        $confirmation = Read-Host 'Continue with installation? [Y/n]'
        if ($confirmation -match '^(?i)n(o)?$') { throw 'Installation cancelled.' }
        New-Item -ItemType Directory -Force -Path $backupRoot | Out-Null
    }

    if ($launcherManagedBuild) {
        Write-Host "Keeping the launcher package and its file manifest unchanged; syncing its payload to game-dev: $PayloadRoot"
    } else {
        foreach ($name in $ModuleNames) {
            Install-ModuleFolder (Join-Path $BundleRoot $name) (Join-Path $installRoot $name) $backupRoot ([bool]$mo2)
        }
    }
    if ($mo2) {
        $profilePath = Join-Path $mo2.ProfilesPath $Profile
        Update-Mo2Profile $profilePath $Profile $isGamma $backupRoot
    }
    if ($StandRoot -and -not $NoStandOverlay) {
        Update-Stand $PayloadRoot $StandRoot $backupRoot
    } elseif ($mo2) {
        Write-Warning 'No game-dev stand was found. Rebuild the stand once with the launcher before using the bypass BAT.'
    }

    $configPath = Get-UserConfigPath
    if (-not $DryRun) {
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $configPath) | Out-Null
        $config = [pscustomobject]@{
            installRoot = $installRoot
            standRoot = if ($StandRoot) { [IO.Path]::GetFullPath($StandRoot) } else { '' }
            gamePath = if ($mo2) { $mo2.GamePath } else { '' }
            profile = $Profile
            installedAt = (Get-Date).ToString('o')
        }
        [IO.File]::WriteAllText($configPath, ($config | ConvertTo-Json -Depth 3), (New-Object System.Text.UTF8Encoding($false)))
    }
    if ($DryRun) {
        Write-Host 'Dry run complete; no files or configuration changed.'
    } else {
        Write-Host 'Installation completed.'
        Write-Host "Launch configuration: $configPath"
    }
} catch {
    Write-Error $_
    exit 1
}
