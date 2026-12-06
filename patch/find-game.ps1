function Resolve-Bof4Game([string]$RequestedRoot) {
    if ($RequestedRoot) {
        return (Get-Item -LiteralPath $RequestedRoot -ErrorAction Stop).FullName
    }
    $roots = @(
        Get-ItemPropertyValue -LiteralPath 'HKCU:\Software\Valve\Steam' -Name SteamPath -ErrorAction Ignore
        Get-ItemPropertyValue -LiteralPath 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam' -Name InstallPath -ErrorAction Ignore
        Get-ItemPropertyValue -LiteralPath 'HKLM:\SOFTWARE\Valve\Steam' -Name InstallPath -ErrorAction Ignore
        if (${env:ProgramFiles(x86)}) { Join-Path ${env:ProgramFiles(x86)} 'Steam' }
        if ($env:ProgramFiles) { Join-Path $env:ProgramFiles 'Steam' }
        foreach ($drive in (Get-PSDrive -PSProvider FileSystem)) {
            Join-Path $drive.Root 'Steam'
            Join-Path $drive.Root 'SteamLibrary'
        }
    )
    $libraries = @(
        foreach ($root in ($roots | Where-Object { $_ } | Sort-Object -Unique)) {
            $root
            $index = Join-Path $root 'steamapps\libraryfolders.vdf'
            if (![IO.File]::Exists($index)) { continue }
            foreach ($match in [regex]::Matches([IO.File]::ReadAllText($index), '(?im)^\s*"(?:path|[0-9]+)"\s+"([^"]+)"\s*$')) {
                $match.Groups[1].Value.Replace('\\','\')
            }
        }
    )
    $matchesFound = @(
        foreach ($library in ($libraries | Sort-Object -Unique)) {
            $apps = Join-Path $library 'steamapps'
            $acf = Join-Path $apps 'appmanifest_4249150.acf'
            if (![IO.File]::Exists($acf)) { continue }
            $install = [regex]::Match([IO.File]::ReadAllText($acf), '(?im)^\s*"installdir"\s+"([^"\\/:]+)"\s*$')
            if (!$install.Success) { continue }
            $candidate = Join-Path (Join-Path $apps 'common') $install.Groups[1].Value
            if ([IO.File]::Exists((Join-Path $candidate '4249150_Launcher.ini'))) {
                (Get-Item -LiteralPath $candidate).FullName
            }
        }
    )
    $unique = @($matchesFound | Sort-Object -Unique)
    if ($unique.Count -eq 1) { return $unique[0] }
    throw 'Open Steam > Breath of Fire IV > Manage > Browse local files. Drag that game folder onto the patch CMD file.'
}
