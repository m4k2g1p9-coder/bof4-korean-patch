function Read-Bof4Folder {
    Add-Type -AssemblyName System.Windows.Forms
    $dialog = New-Object Windows.Forms.FolderBrowserDialog
    $dialog.Description = '게임이 설치된 폴더(japanese 폴더가 든 폴더)를 고르세요.'
    $dialog.ShowNewFolderButton = $false
    try {
        while ($dialog.ShowDialog() -eq 'OK') {
            if ([IO.Directory]::Exists([IO.Path]::Combine($dialog.SelectedPath, 'japanese\DAT'))) { return $dialog.SelectedPath }
            if ([Windows.Forms.MessageBox]::Show('이 폴더에는 japanese\DAT 폴더가 없습니다. 다시 고르시겠습니까?', '브레스 오브 파이어 IV 한글패치', 'RetryCancel', 'Warning') -ne 'Retry') { break }
        }
    } finally { $dialog.Dispose() }
    return $null
}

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
            $index = [IO.Path]::Combine($root, 'steamapps\libraryfolders.vdf')
            if (![IO.File]::Exists($index)) { continue }
            foreach ($match in [regex]::Matches([IO.File]::ReadAllText($index), '(?im)^\s*"(?:path|[0-9]+)"\s+"([^"]+)"\s*$')) {
                $match.Groups[1].Value.Replace('\\','\')
            }
        }
    )
    $matchesFound = @(
        foreach ($library in ($libraries | Sort-Object -Unique)) {
            $apps = [IO.Path]::Combine($library, 'steamapps')
            $acf = [IO.Path]::Combine($apps, 'appmanifest_4249150.acf')
            if (![IO.File]::Exists($acf)) { continue }
            $install = [regex]::Match([IO.File]::ReadAllText($acf), '(?im)^\s*"installdir"\s+"([^"\\/:]+)"\s*$')
            if (!$install.Success) { continue }
            $candidate = Join-Path ([IO.Path]::Combine($apps, 'common')) $install.Groups[1].Value
            if ([IO.File]::Exists(([IO.Path]::Combine($candidate, '4249150_Launcher.ini')))) {
                (Get-Item -LiteralPath $candidate).FullName
            }
        }
    )
    $unique = @($matchesFound | Sort-Object -Unique)
    if ($unique.Count -eq 1) { return $unique[0] }
    # Steam에서 하나로 정해지지 않으면 폴더를 직접 고르게 한다.
    $picked = Read-Bof4Folder
    if ($picked) { return $picked }
    throw '게임 폴더를 고르지 않았습니다. japanese 폴더가 든 게임 폴더를 이 CMD 파일 위에 끌어다 놓아도 됩니다.'
}
