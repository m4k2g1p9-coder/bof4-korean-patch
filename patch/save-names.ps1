param(
    [ValidateSet('Preview','Ask','Convert','Japanese')][string]$Mode = 'Preview',
    [string]$GameRoot = '',
    [string]$Slot = ''
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2
. (Join-Path $PSScriptRoot 'find-game.ps1')
$root = Resolve-Bof4Game $GameRoot
$saveDir = Join-Path $root 'japanese\SAV'
$fontFile = Join-Path $root 'japanese\DAT\INIT.DAT'
$records = @(
    @('류',     'D5E3B0',   '1B71'),
    @('니나',   'C3FFC2',   '1A251A2F'),
    @('크레이', 'B5D7AF',   '1ACD1AAA1A14'),
    @('사이아스','B8AFAEBA','1A381EDE1A52'),
    @('아스라', 'AEFFBAD4', '1A201A521A32'),
    @('마스터', 'CCBABDFF', '1A3B1A521AA2'),
    @('포우루', 'C9E0B0D6', '1ADE1A651AB7')
)

function As-Field([string]$Hex) {
    $result = New-Object byte[] 6
    for ($i=0; $i -lt $Hex.Length; $i+=2) {
        $result[$i/2] = [Convert]::ToByte($Hex.Substring($i,2),16)
    }
    return ,$result
}

function Get-Checksum([byte[]]$Data) {
    $value = 0
    for ($i=0; $i -lt 0x184F; $i++) { $value = $value -bxor $Data[$i] }
    return $value
}

function Bytes-Hash([byte[]]$Data) {
    $hash = [Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($hash.ComputeHash($Data)) } finally { $hash.Dispose() }
}

function Test-NameGlyphs([string]$Path) {
    if (![IO.File]::Exists($Path)) { return $false }
    $data=[IO.File]::ReadAllBytes($Path)
    if ($data.Length -lt 160) { return $false }
    $indices=@(244,256,261,271,274,280,283,306,325,386,394,407,429,446,593,1470)
    $pixels=New-Object IO.MemoryStream
    try {
        foreach ($bank in @(@(8,128,0x1000),@(9,288,0x1801))) {
            $entry=$bank[0]*16
            $stride=$bank[1]
            $offset=[BitConverter]::ToUInt32($data,$entry)
            $size=[BitConverter]::ToUInt32($data,$entry+4)
            if ([BitConverter]::ToUInt32($data,$entry+8) -ne 5 -or
                [BitConverter]::ToUInt32($data,$entry+12) -ne $bank[2] -or
                $size -lt ($indices[-1]+1)*$stride -or [long]$offset+$size -gt $data.Length) { return $false }
            foreach ($index in $indices) { $pixels.Write($data,$offset+$index*$stride,$stride) }
        }
        return (Bytes-Hash ($pixels.ToArray())).Replace('-','') -ieq 'bd20c7387a60e7d92a522a35e5f0cb712f23b2b15925f3b341a2a8a2daa26ef5'
    } finally { $pixels.Dispose() }
}

if (!(Test-Path -LiteralPath $saveDir -PathType Container)) { throw "일본어판 저장 폴더를 찾을 수 없습니다. $saveDir" }
if ($Slot -and $Slot -notmatch '^(?:0[1-9]|1[0-5])\.dat$|^bof4_[0-9][0-9]\.sav$') { throw '슬롯 파일 이름을 확인해 주세요.' }
if ($Slot -and !(Test-Path -LiteralPath (Join-Path $saveDir $Slot) -PathType Leaf)) { throw "저장 슬롯을 찾을 수 없습니다. $Slot" }
$files = @(Get-ChildItem -LiteralPath $saveDir -File | Where-Object {
    $_.Name -match '^(?:0[1-9]|1[0-5])\.dat$|^bof4_[0-9][0-9]\.sav$' -and (!$Slot -or $_.Name -ieq $Slot)
} | Sort-Object Name)
if (!$files.Count) { Write-Host '일본어판 저장 슬롯이 없습니다. 게임에서 저장한 뒤 다시 실행해 주세요.'; return }

$plans = New-Object 'Collections.Generic.List[object]'
foreach ($file in $files) {
    if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "연결 파일은 지원하지 않습니다. $($file.Name)" }
    $bytes = [IO.File]::ReadAllBytes($file.FullName)
    if ($bytes.Length -ne 0x1880 -or (Get-Checksum $bytes) -ne $bytes[0x184F]) { throw "지원하는 PC판 세이브의 길이 또는 체크섬과 일치하지 않습니다. $($file.Name)" }
    $after = [byte[]]$bytes.Clone()
    $names = New-Object 'Collections.Generic.List[string]'
    for ($member=0; $member -lt 7; $member++) {
        $offset = 0x180 + 0x98*$member
        $japanese = $records[$member][1]
        $korean = $records[$member][2]
        if ($Mode -eq 'Japanese') { $from = $korean; $to = $japanese } else { $from = $japanese; $to = $korean }
        $actual = [BitConverter]::ToString($bytes,$offset,6).Replace('-','')
        if ($actual -cne $from.PadRight(12,'0')) { continue }
        [Array]::Copy((As-Field $to),0,$after,$offset,6)
        $names.Add($records[$member][0])
    }
    if (!$names.Count) { Write-Host "$($file.Name)  변경할 기본 이름이 없습니다."; continue }
    $after[0x184F] = Get-Checksum $after
    Write-Host "$($file.Name)  $($names -join ', ')"
    $plans.Add([PSCustomObject]@{ Path=$file.FullName; Name=$file.Name; Before=$bytes; After=$after })
}
if (!$plans.Count -or $Mode -eq 'Preview') { return }
if ($Mode -eq 'Ask' -and (Read-Host '위 저장 슬롯의 일본어 기본 이름을 한글로 바꿀까요? [Y/N]') -ine 'Y') { return }
if ($Mode -ne 'Japanese' -and !(Test-NameGlyphs $fontFile)) {
    throw '이름용 글꼴이 포함된 한글패치를 먼저 설치해 주세요.'
}
foreach ($proc in @(Get-Process -Name BOF4 -ErrorAction SilentlyContinue)) {
    if (!$proc.Path -or $proc.Path.StartsWith($root.TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase)) {
        throw '게임을 종료한 뒤 변환기를 다시 실행해 주세요.'
    }
}
$backupDir = Join-Path (Join-Path $root '_bof4_ko_save_backups') ((Get-Date -Format 'yyyyMMdd-HHmmss-fff')+'-'+[Guid]::NewGuid().ToString('N').Substring(0,8))
[void][IO.Directory]::CreateDirectory($backupDir)
$leases = New-Object 'Collections.Generic.List[object]'
$done = New-Object 'Collections.Generic.List[object]'
try {
    foreach ($entry in $plans) {
        # Allow atomic replacement but prevent ordinary write access during the transaction.
        $leases.Add([IO.File]::Open($entry.Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,
            ([IO.FileShare]::Read -bor [IO.FileShare]::Delete)))
        if ((Bytes-Hash ([IO.File]::ReadAllBytes($entry.Path))) -cne (Bytes-Hash $entry.Before)) { throw "검사 후 저장 파일이 바뀌었습니다. $($entry.Name)" }
    }
    foreach ($entry in $plans) {
        $tmp = Join-Path $saveDir ('.bof4-names-'+[Guid]::NewGuid().ToString('N')+'.tmp')
        $bak = Join-Path $backupDir $entry.Name
        try {
            [IO.File]::WriteAllBytes($tmp,$entry.After)
            [IO.File]::Replace($tmp,$entry.Path,$bak,$true)
            $done.Add($entry)
            if ((Bytes-Hash ([IO.File]::ReadAllBytes($bak))) -cne (Bytes-Hash $entry.Before) -or
                (Bytes-Hash ([IO.File]::ReadAllBytes($entry.Path))) -cne (Bytes-Hash $entry.After)) {
                throw "저장 파일 검증에 실패했습니다. $($entry.Name)"
            }
        } finally { if ([IO.File]::Exists($tmp)) { [IO.File]::Delete($tmp) } }
    }
} catch {
    for ($i=$done.Count-1; $i -ge 0; $i--) {
        $entry=$done[$i]
        $bak=Join-Path $backupDir $entry.Name
        # Do not overwrite an external save that replaced our output.
        if ([IO.File]::Exists($bak) -and (Bytes-Hash ([IO.File]::ReadAllBytes($entry.Path))) -ceq (Bytes-Hash $entry.After)) {
            $recovery=Join-Path $saveDir ('.bof4-name-rollback-'+[Guid]::NewGuid().ToString('N')+'.tmp')
            try {
                [IO.File]::Copy($bak,$recovery)
                [IO.File]::Replace($recovery,$entry.Path,(Join-Path $backupDir ($entry.Name+'.failed')),$true)
            } finally { if ([IO.File]::Exists($recovery)) { [IO.File]::Delete($recovery) } }
        }
    }
    throw
} finally { foreach ($lease in $leases) { $lease.Dispose() } }
Write-Host "저장 슬롯 $($plans.Count)개를 변환했습니다. 원본 백업 폴더는 $backupDir 입니다."
