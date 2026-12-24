param(
    [ValidateSet('Install','Upgrade','Restore','Check','CheckUpgrade')][string]$Mode = 'Install',
    [string]$GameRoot = ''
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2
Add-Type -AssemblyName System.IO.Compression.FileSystem

function File-Hash([string]$Path) {
    $stream = [IO.File]::OpenRead($Path)
    $hasher = [Security.Cryptography.SHA256]::Create()
    try { [BitConverter]::ToString($hasher.ComputeHash($stream)).Replace('-','').ToLowerInvariant() } finally { $hasher.Dispose(); $stream.Dispose() }
}
function Read-Entry($Archive, [string]$Name) {
    $entry = $Archive.GetEntry($Name)
    if (!$entry) { throw "Missing patch entry: $Name" }
    $stream = $entry.Open()
    $buffer = New-Object IO.MemoryStream
    try {
        $stream.CopyTo($buffer)
        return ,$buffer.ToArray()
    } finally { $stream.Dispose(); $buffer.Dispose() }
}
function Decode-Data([byte[]]$Original, [byte[]]$Delta) {
    $reader = New-Object IO.BinaryReader(,[IO.MemoryStream]::new($Delta))
    $result = New-Object IO.MemoryStream
    try {
        if ([Text.Encoding]::ASCII.GetString($reader.ReadBytes(4)) -cne 'B4K1') { throw 'Invalid patch format' }
        $size = $reader.ReadUInt32()
        while ($reader.BaseStream.Position -lt $reader.BaseStream.Length) {
            $op = $reader.ReadByte()
            if ($op -eq 67) {
                $offset = $reader.ReadUInt32()
                $len = $reader.ReadUInt32()
                $result.Write($Original, $offset, $len)
            } elseif ($op -eq 76) {
                $len = $reader.ReadUInt32()
                $literal = $reader.ReadBytes($len)
                if ($literal.Length -ne $len) { throw 'Incomplete patch data' }
                $result.Write($literal, 0, $len)
            } else { throw 'Invalid patch operation' }
            if ($result.Length -gt $size) { throw 'Invalid reconstructed size' }
        }
        if ($result.Length -ne $size) { throw 'Incomplete reconstructed archive' }
        return ,$result.ToArray()
    } finally { $reader.Dispose(); $result.Dispose() }
}

. (Join-Path $PSScriptRoot 'find-game.ps1')
$root = Resolve-Bof4Game $GameRoot
$data = Join-Path $root 'japanese\DAT'
$launcher = Join-Path $root '4249150_Launcher.ini'
$backup = Join-Path $root '_bof4_ko_originals'
$setting = Join-Path $backup 'launcher-language.txt'
$codec = [Text.Encoding]::GetEncoding(28591)
$pattern = [regex]'(?im)^(LanguageSetting=)([a-z]+)(?=\r?$)'
if ($Mode -eq 'Upgrade' -and ![IO.File]::Exists((Join-Path $backup 'START.DAT'))) { $Mode = 'Install' }
$selective = $Mode -eq 'Upgrade' -or $Mode -eq 'CheckUpgrade'
$checking = $Mode -eq 'Check' -or $Mode -eq 'CheckUpgrade'
$installing = $Mode -eq 'Install' -or $Mode -eq 'Upgrade'
if (!(Test-Path -LiteralPath $data -PathType Container)) { throw '게임 폴더가 아닙니다. japanese\DAT 폴더가 들어 있는 게임 설치 폴더를 선택해 주세요.' }
# The launcher INI exists only in the Steam edition. Without it, only the language setting step is skipped.
$hasLauncher = Test-Path -LiteralPath $launcher -PathType Leaf
if (!$checking) {
    $rootPrefix = $root.TrimEnd('\') + '\'
    foreach ($process in (Get-Process -Name 'BOF4','4249150_Launcher' -ErrorAction SilentlyContinue)) {
        if (!$process.Path -or $process.Path.StartsWith($rootPrefix, [StringComparison]::OrdinalIgnoreCase)) {
            throw 'Close Breath of Fire IV and its launcher, then retry.'
        }
    }
}
$sha = [Security.Cryptography.SHA256]::Create()
try { $installId = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::Unicode.GetBytes($root.ToUpperInvariant()))).Replace('-','') } finally { $sha.Dispose() }
$mutex = [Threading.Mutex]::new($false, "Local\Bof4Korean-$installId")
$locked = $false
$package = [IO.Compression.ZipFile]::OpenRead((Join-Path $PSScriptRoot 'data.zip'))
$temp = $null
$clean = New-Object 'Collections.Generic.List[string]'
$commit = New-Object 'Collections.Generic.List[object]'
$undo = New-Object 'Collections.Generic.List[object]'
try {
    try { $locked = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $locked = $true }
    if (!$locked) { throw 'Another patch operation is already running for this game folder.' }
    $manifest = [Text.Encoding]::UTF8.GetString((Read-Entry $package 'manifest.json')) | ConvertFrom-Json
    if ($manifest.schema -ne 2) { throw 'Unexpected package format.' }
    $records = @($manifest.files)
    if ($selective) { $records = @($records | Where-Object { $_.upgrade }) }
    if (!$records.Count) { throw 'No matching patch entries.' }
    $current = @{}
    foreach ($record in $records) {
        $name = $record.file
        if ($name -cnotmatch '^[A-Za-z0-9_]+\.DAT$' -or $current.ContainsKey($name)) { throw "Invalid patch filename: $name" }
        $dest = Join-Path $data $name
        $hash = File-Hash $dest
        if ($hash -ne $record.korean -and $hash -ne $record.original -and $hash -ne $record.previous) { throw "Different game build or another modification: $name. No game files changed." }
        $current[$name] = $hash
    }
    $before = '(unchanged)'
    if (!$selective -and $hasLauncher) {
        $iniBytes = [IO.File]::ReadAllBytes($launcher)
        $hashAlgorithm = [Security.Cryptography.SHA256]::Create()
        try { $launcherHash = [BitConverter]::ToString($hashAlgorithm.ComputeHash($iniBytes)).Replace('-','').ToLowerInvariant() } finally { $hashAlgorithm.Dispose() }
        $iniText = $codec.GetString($iniBytes)
        $match = $pattern.Match($iniText)
        if (!$match.Success -or $pattern.Matches($iniText).Count -ne 1) { throw 'Unrecognized launcher language setting.' }
        $before = $match.Groups[2].Value
    }
    if ($checking) {
        $installed = @($records | Where-Object { $current[$_.file] -eq $_.korean }).Count
        if ($hasLauncher) { Write-Output "Steam build $($manifest.build), Korean archives $installed/$($current.Count), launcher language $before" }
        else { Write-Output "Patch build $($manifest.build), Korean archives $installed/$($current.Count), no Steam launcher file (language setting not checked)" }
        return
    }
    $temp = Join-Path $root ('.bof4-ko-' + [Guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($temp)
    if ($installing) { [void][IO.Directory]::CreateDirectory($backup) }
    foreach ($record in $records) {
        $name = $record.file
        $dest = Join-Path $data $name
        $saved = Join-Path $backup $name
        $stage = Join-Path $temp $name
        if ($installing) {
            if (!(Test-Path -LiteralPath $saved)) {
                if ($current[$name] -ne $record.original) { throw "Original backup missing: $name" }
                $pendingBackup = Join-Path $temp ($name + '.original')
                $clean.Add($pendingBackup)
                [IO.File]::Copy($dest, $pendingBackup)
                if ((File-Hash $pendingBackup) -ne $record.original) { throw "File changed while saving original: $name" }
                [IO.File]::Move($pendingBackup, $saved)
            }
            if ((File-Hash $saved) -ne $record.original) { throw "Unexpected backup contents: $saved" }
            if ($current[$name] -eq $record.korean) { continue }
            $bytes = Decode-Data ([IO.File]::ReadAllBytes($saved)) (Read-Entry $package ($name + '.bin'))
            $clean.Add($stage)
            [IO.File]::WriteAllBytes($stage, $bytes)
            $expected = $record.korean
        } else {
            if ($current[$name] -eq $record.original) { continue }
            if (!(Test-Path -LiteralPath $saved) -or (File-Hash $saved) -ne $record.original) { throw "Verified original backup required: $saved" }
            $clean.Add($stage)
            [IO.File]::Copy($saved, $stage)
            $expected = $record.original
        }
        if ((File-Hash $stage) -ne $expected) { throw "Reconstruction failed: $name" }
        $commit.Add(@{target=$dest; staged=$stage; before=$current[$name]; after=$expected})
    }
    $language = $before
    if ($Mode -eq 'Install' -and $hasLauncher) {
        if (!(Test-Path -LiteralPath $setting)) { [IO.File]::WriteAllText($setting, $before, [Text.Encoding]::ASCII) }
        $language = 'japanese'
    } elseif ($Mode -eq 'Restore' -and $before -ieq 'japanese' -and (Test-Path -LiteralPath $setting)) {
        $language = [IO.File]::ReadAllText($setting)
        if ($language -notmatch '^[a-z]+$') { throw 'Invalid launcher language backup' }
    }
    if ($before -cne $language) {
        $stage = Join-Path $temp 'launcher.ini'
        $clean.Add($stage)
        [IO.File]::WriteAllBytes($stage, $codec.GetBytes($iniText.Remove($match.Groups[2].Index, $before.Length).Insert($match.Groups[2].Index, $language)))
        $commit.Add(@{target=$launcher; staged=$stage; before=$launcherHash; after=(File-Hash $stage)})
    }
    foreach ($op in $commit) {
        if ((File-Hash $op.target) -ne $op.before) { throw "File changed while the patch was staged: $($op.target)" }
        $previous = $op.staged + '.previous'
        [IO.File]::Replace($op.staged, $op.target, $previous)
        $undo.Add(@{previous=$previous; target=$op.target; after=$op.after})
        if ((File-Hash $previous) -ne $op.before) { throw "Concurrent change detected: $($op.target)" }
    }
    foreach ($op in $undo) { $clean.Add($op.previous) }
    Write-Output "$Mode complete. $($current.Count) game archives verified."
    if ($installing -and !$hasLauncher) { Write-Output '런처 설정 파일(4249150_Launcher.ini)이 없어 언어 설정은 건너뛰었습니다. 게임 언어를 일본어로 직접 바꿔 주세요.' }
} catch {
    for ($i = $undo.Count - 1; $i -ge 0; $i--) {
        $op = $undo[$i]
        if (![IO.File]::Exists($op.target) -or (File-Hash $op.target) -ne $op.after) {
            Write-Warning "File changed during rollback; retained prior copy at $($op.previous)"
            continue
        }
        [IO.File]::Replace($op.previous, $op.target, (Join-Path $temp ("undo-$i.tmp")))
        $clean.Add((Join-Path $temp ("undo-$i.tmp")))
    }
    throw
} finally {
    $package.Dispose()
    foreach ($file in $clean) { if ([IO.File]::Exists($file)) { [IO.File]::Delete($file) } }
    if ($temp -and [IO.Directory]::Exists($temp) -and [IO.Directory]::GetFileSystemEntries($temp).Length -eq 0) { [IO.Directory]::Delete($temp) }
    if ($locked) { $mutex.ReleaseMutex() }
    $mutex.Dispose()
}
