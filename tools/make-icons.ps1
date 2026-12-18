# make-icons.ps1 - rebuild the two desktop shortcut icons as proper multi-size .ico files
#
# Why this exists (measured 2026-12-13):
#   * IwaraTimeSaver\iwaraMachine.ico was corrupt: all 6 embedded images decoded to
#     random noise (avg neighbour delta ~250/255) -> Explorer fell back to the generic
#     "blank document + shortcut arrow" icon.
#   * lan_video\public\icon.ico carried a single 256x256 DIB entry only -> Explorer has
#     no 48/32/16 frame to draw on the desktop and also showed the generic icon.
#   Both are rebuilt here as 16/24/32/48/64/128 (32bpp DIB) + 256 (PNG) entries.
#
# ASCII only on purpose: PowerShell 5.1 reads BOM-less UTF-8 as GBK, non-ASCII comments
# would turn into mojibake.

Add-Type -AssemblyName System.Drawing

$ErrorActionPreference = 'Stop'
# Works both from <workspace>\tools\make-icons.ps1 and from <workspace>\IwaraTimeSaver\tools\make-icons.ps1
$ParentDir = Split-Path -Parent $PSScriptRoot
if (Test-Path -LiteralPath (Join-Path $ParentDir 'IwaraTimeSaver\iwaraMachine.ico')) {
    $Root = $ParentDir                              # workspace-level tools dir
} else {
    $Root = Split-Path -Parent $ParentDir           # repo-level tools dir
}
$ItsIco   = Join-Path $Root 'IwaraTimeSaver\iwaraMachine.ico'
$FumoIco  = Join-Path $Root 'lan_video\public\icon.ico'
$FumoPng  = Join-Path $PSScriptRoot 'icon-source\fumofumo-256.png'

$Sizes = @(16, 24, 32, 48, 64, 128, 256)

function New-RoundedPath([single]$x, [single]$y, [single]$w, [single]$h, [single]$r) {
    $p = New-Object System.Drawing.Drawing2D.GraphicsPath
    $d = [single]($r * 2)
    $p.AddArc($x, $y, $d, $d, 180, 90)
    $p.AddArc([single]($x + $w - $d), $y, $d, $d, 270, 90)
    $p.AddArc([single]($x + $w - $d), [single]($y + $h - $d), $d, $d, 0, 90)
    $p.AddArc($x, [single]($y + $h - $d), $d, $d, 90, 90)
    $p.CloseFigure()
    return $p
}

function Get-PngBytes([System.Drawing.Bitmap]$bmp) {
    $ms = New-Object System.IO.MemoryStream
    $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
    $bytes = $ms.ToArray()
    $ms.Dispose()
    return , $bytes
}

# 32bpp BGRA DIB + 1bpp AND mask, bottom-up, as required by the ICO format
function Get-DibBytes([System.Drawing.Bitmap]$bmp) {
    $s = $bmp.Width
    $rect = New-Object System.Drawing.Rectangle 0, 0, $s, $s
    $data = $bmp.LockBits($rect, [System.Drawing.Imaging.ImageLockMode]::ReadOnly, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $stride = $data.Stride
    $raw = New-Object byte[] ([Math]::Abs($stride) * $s)
    [System.Runtime.InteropServices.Marshal]::Copy($data.Scan0, $raw, 0, $raw.Length)
    $bmp.UnlockBits($data)

    $maskStride = [int]([Math]::Floor(($s + 31) / 32) * 4)
    $mask = New-Object byte[] ($maskStride * $s)
    for ($y = 0; $y -lt $s; $y++) {
        for ($x = 0; $x -lt $s; $x++) {
            $a = $raw[($y * $stride) + ($x * 4) + 3]
            if ($a -eq 0) {
                $bi = ($y * $maskStride) + [int][Math]::Floor($x / 8)
                $mask[$bi] = [byte]($mask[$bi] -bor (0x80 -shr ($x % 8)))
            }
        }
    }

    $ms = New-Object System.IO.MemoryStream
    $bw = New-Object System.IO.BinaryWriter($ms)
    $bw.Write([int]40)                  # biSize
    $bw.Write([int]$s)                  # biWidth
    $bw.Write([int]($s * 2))            # biHeight (XOR + AND)
    $bw.Write([uint16]1)                # biPlanes
    $bw.Write([uint16]32)               # biBitCount
    $bw.Write([uint32]0)                # biCompression = BI_RGB
    $bw.Write([uint32]($s * $s * 4))    # biSizeImage
    $bw.Write([int]0); $bw.Write([int]0); $bw.Write([uint32]0); $bw.Write([uint32]0)
    for ($y = $s - 1; $y -ge 0; $y--) { $bw.Write($raw, $y * $stride, $s * 4) }
    $bw.Write($mask)
    $bw.Flush()
    $bytes = $ms.ToArray()
    $bw.Dispose(); $ms.Dispose()
    return , $bytes
}

function Write-Ico([System.Drawing.Bitmap]$master, [string]$outPath) {
    $count = $Sizes.Count
    $payloads = @()
    foreach ($s in $Sizes) {
        $small = New-Object System.Drawing.Bitmap $s, $s, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
        $g = [System.Drawing.Graphics]::FromImage($small)
        $g.CompositingMode = [System.Drawing.Drawing2D.CompositingMode]::SourceCopy
        $g.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality
        $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
        $g.DrawImage($master, (New-Object System.Drawing.Rectangle 0, 0, $s, $s), 0, 0, $master.Width, $master.Height, [System.Drawing.GraphicsUnit]::Pixel)
        $g.Dispose()
        if ($s -ge 256) { $payloads += , (Get-PngBytes $small) }
        else { $payloads += , (Get-DibBytes $small) }
        $small.Dispose()
    }

    $ms = New-Object System.IO.MemoryStream
    $bw = New-Object System.IO.BinaryWriter($ms)
    $bw.Write([uint16]0)
    $bw.Write([uint16]1)
    $bw.Write([uint16]$count)
    $offset = 6 + (16 * $count)
    for ($i = 0; $i -lt $count; $i++) {
        $s = $Sizes[$i]
        $wb = [byte]0
        if ($s -lt 256) { $wb = [byte]$s }
        $bw.Write($wb)
        $bw.Write($wb)
        $bw.Write([byte]0)
        $bw.Write([byte]0)
        $bw.Write([uint16]1)
        $bw.Write([uint16]32)
        $bw.Write([uint32]$payloads[$i].Length)
        $bw.Write([uint32]$offset)
        $offset += $payloads[$i].Length
    }
    foreach ($p in $payloads) { $bw.Write($p) }
    $bw.Flush()
    [System.IO.File]::WriteAllBytes($outPath, $ms.ToArray())
    $bw.Dispose(); $ms.Dispose()
}

function New-TransparentMaster([int]$size) {
    return (New-Object System.Drawing.Bitmap $size, $size, ([System.Drawing.Imaging.PixelFormat]::Format32bppPArgb))
}

# ---- fumofumo video library: keep the existing artwork, cut the white margin
#      (the "AI" watermark lives in that white margin, so it disappears too)
function New-FumoMaster {
    if (-not (Test-Path -LiteralPath $FumoPng)) { throw "missing source art: $FumoPng" }
    $src = [System.Drawing.Bitmap]::FromFile($FumoPng)
    $m = New-TransparentMaster 256
    $g = [System.Drawing.Graphics]::FromImage($m)
    $g.Clear([System.Drawing.Color]::Transparent)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $clip = New-RoundedPath 10 9 236 238 56
    $g.SetClip($clip)
    $g.DrawImage($src, 0, 0, 256, 256)
    $g.ResetClip()
    $g.Dispose(); $clip.Dispose(); $src.Dispose()
    return $m
}

# ---- ITS (IwaraTimeSaver): the shipped icon decoded to noise, art is unrecoverable
#      (git has a single revision of that same corrupt file), so draw a fresh one in
#      the same visual family: dark rounded tile + pink/violet gradient download arrow.
function New-ItsMaster {
    $m = New-TransparentMaster 256
    $g = [System.Drawing.Graphics]::FromImage($m)
    $g.Clear([System.Drawing.Color]::Transparent)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality

    $tile = New-RoundedPath 8 8 240 240 58
    $bgRect = New-Object System.Drawing.RectangleF 8, 8, 240, 240
    $bg = New-Object System.Drawing.Drawing2D.LinearGradientBrush($bgRect, [System.Drawing.Color]::FromArgb(255, 34, 33, 48), [System.Drawing.Color]::FromArgb(255, 15, 15, 21), 60)
    $g.FillPath($bg, $tile)

    # soft ring
    $ring = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(38, 255, 255, 255)), 5
    $g.DrawEllipse($ring, 30, 30, 196, 196)

    # download arrow: stem + head, one gradient
    $arrowRect = New-Object System.Drawing.RectangleF 84, 50, 88, 152
    $grad = New-Object System.Drawing.Drawing2D.LinearGradientBrush($arrowRect, [System.Drawing.Color]::FromArgb(255, 255, 128, 186), [System.Drawing.Color]::FromArgb(255, 141, 107, 255), 90)
    $stem = New-RoundedPath 111 50 34 96 12
    $g.FillPath($grad, $stem)
    $head = New-Object System.Drawing.Drawing2D.GraphicsPath
    $head.AddPolygon(@(
        (New-Object System.Drawing.Point 84, 132),
        (New-Object System.Drawing.Point 172, 132),
        (New-Object System.Drawing.Point 128, 200)
    ))
    $g.FillPath($grad, $head)
    # rounded tip of the head
    $g.FillEllipse($grad, 96, 150, 64, 50)

    # small baseline tray hint (two bars) so 16px still reads as "fetch into library"
    $bar = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(70, 255, 255, 255))
    $g.FillRectangle($bar, 96, 210, 64, 8)

    $bar.Dispose(); $head.Dispose(); $stem.Dispose(); $grad.Dispose(); $ring.Dispose(); $bg.Dispose(); $tile.Dispose()
    $g.Dispose()
    return $m
}

# ---------------------------------------------------------------- main
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
foreach ($f in @($ItsIco, $FumoIco)) {
    if (Test-Path -LiteralPath $f) { Copy-Item -LiteralPath $f -Destination "$f.bak-$stamp" -Force }
}
Write-Host "backup suffix: .bak-$stamp"

$its = New-ItsMaster
Write-Ico $its $ItsIco
$its.Dispose()
Write-Host "written: $ItsIco"

$fumo = New-FumoMaster
Write-Ico $fumo $FumoIco
$fumo.Dispose()
Write-Host "written: $FumoIco"

# verify: every entry must decode to a non-noise image
foreach ($f in @($ItsIco, $FumoIco)) {
    $b = [System.IO.File]::ReadAllBytes($f)
    $cnt = [BitConverter]::ToUInt16($b, 4)
    $line = @()
    for ($i = 0; $i -lt $cnt; $i++) {
        $off = 6 + ($i * 16)
        $w = $b[$off]; if ($w -eq 0) { $w = 256 }
        $line += "${w}"
    }
    $ico = New-Object System.Drawing.Icon($f, 48, 48)
    $bmp = $ico.ToBitmap()
    $diff = 0; $n = 0
    for ($y = 0; $y -lt $bmp.Height - 1; $y++) {
        for ($x = 0; $x -lt $bmp.Width - 1; $x++) {
            $c1 = $bmp.GetPixel($x, $y); $c2 = $bmp.GetPixel($x + 1, $y)
            $diff += [Math]::Abs($c1.R - $c2.R) + [Math]::Abs($c1.G - $c2.G) + [Math]::Abs($c1.B - $c2.B)
            $n++
        }
    }
    Write-Host ("{0}: {1} entries [{2}], 48px avg-neighbour-diff={3}" -f (Split-Path -Leaf $f), $cnt, ($line -join ','), [Math]::Round($diff / [Math]::Max($n, 1), 1))
    $bmp.Dispose(); $ico.Dispose()
}

# ---------------------------------------------------------------- install + generic shortcut repair
# ROOT CAUSE (measured 2026-12-13, A/B tested):
#   The project lives in "E:\administrator\1!5!\script". Any shortcut whose IconLocation
#   points into a path containing "!" is resolved by the shell to the generic
#   "blank document + shortcut arrow" icon - even when the .ico itself is valid.
#   Same .ico copied to %TEMP% (no "!") renders fine; imageres.dll,3 renders fine.
#   That is why ITS / fumofumo / 超级炎炎舞_bdw / 超级爆爆回_compress all looked broken:
#   every one of their icons lives under "1!5!".
#   Fix: copy the .ico to %PUBLIC%\ShortcutIcons (no special characters) and point the
#   shortcut there. Re-run this script after moving the project or updating an icon.
$SafeDir = Join-Path $env:PUBLIC 'ShortcutIcons'
New-Item -ItemType Directory -Force -Path $SafeDir | Out-Null

# stable, unique, readable file name per source icon: "<parent-dir>_<file>.ico"
function Install-IconCopy([string]$srcPath) {
    $dir = Split-Path -Parent $srcPath
    $tag = Split-Path -Leaf $dir
    if (@('assets','public','icons','web','static','img','Images') -contains $tag) {
        $tag = Split-Path -Leaf (Split-Path -Parent $dir)
    }
    $name = ('{0}_{1}.ico' -f $tag, [IO.Path]::GetFileNameWithoutExtension($srcPath))
    $dest = Join-Path $SafeDir $name
    Copy-Item -LiteralPath $srcPath -Destination $dest -Force
    return $dest
}

$desk = [Environment]::GetFolderPath('Desktop')
$ws = New-Object -ComObject WScript.Shell

# ITS / fumofumo are rebuilt above, so refresh their installed copies first
$ItsSafe  = Install-IconCopy $ItsIco
$FumoSafe = Install-IconCopy $FumoIco
Write-Host "installed: $ItsSafe"
Write-Host "installed: $FumoSafe"

$repaired = @()
$skipped = @()
# the old per-project icon dir from the first pass is superseded - drop it BEFORE repairing,
# so shortcuts still pointing at it are caught and re-pointed
$legacy = Join-Path $env:PUBLIC 'IwaraMachine\icons'
if (Test-Path -LiteralPath $legacy) {
    Remove-Item -LiteralPath $legacy -Recurse -Force -ErrorAction SilentlyContinue
    Write-Host "removed legacy icon dir: $legacy"
}
$deskDirs = @($desk, (Join-Path $env:PUBLIC 'Desktop')) | Select-Object -Unique

# 1) the two shortcuts this script owns, matched by TARGET (their names contain CJK)
foreach ($d in $deskDirs) {
    if (-not (Test-Path -LiteralPath $d)) { continue }
    foreach ($f in (Get-ChildItem -LiteralPath $d -Filter *.lnk -ErrorAction SilentlyContinue)) {
        $s = $ws.CreateShortcut($f.FullName)
        $want = $null
        if ($s.TargetPath -like '*\IwaraTimeSaver\start.vbs') { $want = $ItsSafe }
        elseif ($s.Arguments -like '*\lan_video\open.vbs*') { $want = $FumoSafe }
        if (-not $want) { continue }
        $before = [string]$s.IconLocation
        $s.IconLocation = "$want,0"
        $s.Save()
        $repaired += [pscustomobject]@{ Name = $f.Name; Path = $f.FullName; Before = $before; After = "$want,0" }
        Write-Host ("FIXED {0}`n      {1}`n   -> {2},0" -f $f.Name, $before, $want)
    }
}

# 2) any other desktop shortcut whose icon lives under a "!" path (or points at a vanished file)
foreach ($d in $deskDirs) {
    if (-not (Test-Path -LiteralPath $d)) { continue }
    foreach ($f in (Get-ChildItem -LiteralPath $d -Filter *.lnk -ErrorAction SilentlyContinue)) {
        $s = $ws.CreateShortcut($f.FullName)
        $loc = [string]$s.IconLocation
        if (-not $loc) { continue }
        $bits = $loc -split ','
        $src = $bits[0]
        if ([string]::IsNullOrWhiteSpace($src)) { continue }
        $idx = '0'
        if ($bits.Count -gt 1 -and $bits[1] -match '^\d+$') { $idx = $bits[1] }
        $hasBang = ($src -match '!')
        $missing = -not (Test-Path -LiteralPath $src)
        if (-not $hasBang) { continue }
        if ($missing) {
            $skipped += "$($f.Name) (icon file not found: $src)"
            Write-Host "SKIP  $($f.Name): icon file not found"
            continue
        }
        if ([IO.Path]::GetExtension($src).ToLower() -ne '.ico') {
            $skipped += "$($f.Name) (non-ico icon source: $src)"
            Write-Host "SKIP  $($f.Name): non-ico icon source, handle manually"
            continue
        }
        if ($repaired | Where-Object { $_.Path -eq $f.FullName }) { continue }
        $dest = Install-IconCopy $src
        $before = [string]$s.IconLocation
        $s.IconLocation = "$dest,$idx"
        $s.Save()
        $repaired += [pscustomobject]@{ Name = $f.Name; Path = $f.FullName; Before = $before; After = "$dest,$idx" }
        Write-Host ("FIXED {0}`n      {1}`n   -> {2},{3}" -f $f.Name, $before, $dest, $idx)
    }
}
if (-not $repaired) { Write-Host 'no shortcut needed icon repair' }

# ---------------------------------------------------------------- verify through the shell
# SHGetFileInfo is what Explorer itself uses, so this is the real pass/fail signal.
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public class IcoCheck {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct SHFILEINFO { public IntPtr hIcon; public int iIcon; public uint dwAttributes;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string szDisplayName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 80)] public string szTypeName; }
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    public static extern IntPtr SHGetFileInfo(string p, uint a, ref SHFILEINFO f, uint c, uint u);
    public static IntPtr GetLarge(string p) { SHFILEINFO f = new SHFILEINFO(); SHGetFileInfo(p, 0, ref f, (uint)Marshal.SizeOf(f), 0x100); return f.hIcon; }
    [DllImport("user32.dll")] public static extern bool DestroyIcon(IntPtr h);
}
'@ -Language CSharp

$ok = 0
$fail = 0
$checkList = @()
foreach ($p in $repaired) { $checkList += $p.Path }
foreach ($d in $deskDirs) {
    if (-not (Test-Path -LiteralPath $d)) { continue }
    foreach ($f in (Get-ChildItem -LiteralPath $d -Filter *.lnk -ErrorAction SilentlyContinue)) {
        $s = $ws.CreateShortcut($f.FullName)
        if ([string]$s.IconLocation -like "$SafeDir*") { $checkList += $f.FullName }
    }
}
$checkList = $checkList | Select-Object -Unique
foreach ($lnk in $checkList) {
    $h = [IcoCheck]::GetLarge($lnk)
    if ($h -eq [IntPtr]::Zero) { Write-Host ("FAIL  {0}: shell returned no icon" -f (Split-Path -Leaf $lnk)); $fail++; continue }
    $ico = [System.Drawing.Icon]::FromHandle($h)
    $bmp = $ico.ToBitmap()
    $w = $bmp.Width; $hh = $bmp.Height; $diff = 0; $n = 0
    for ($y = 0; $y -lt $hh - 1; $y++) {
        for ($x = 0; $x -lt $w - 1; $x++) {
            $c1 = $bmp.GetPixel($x, $y); $c2 = $bmp.GetPixel($x + 1, $y)
            $diff += [Math]::Abs($c1.R - $c2.R) + [Math]::Abs($c1.G - $c2.G) + [Math]::Abs($c1.B - $c2.B)
            $n++
        }
    }
    $var = [Math]::Round($diff / [Math]::Max($n, 1), 1)
    # generic "blank page + arrow" icon measures ~93 at 32px; a real icon is well below
    $verdict = 'OK  '
    if ($var -gt 80) { $verdict = 'FAIL'; $fail++ } else { $ok++ }
    Write-Host ("{0}  {1}: {2}x{3} variance={4}" -f $verdict, (Split-Path -Leaf $lnk), $w, $hh, $var)
    $bmp.Dispose(); $ico.Dispose()
    [void][IcoCheck]::DestroyIcon($h)
}
Write-Host ""
if ($skipped.Count) { Write-Host ("WARN  {0} shortcut(s) need manual attention:" -f $skipped.Count); foreach ($s0 in $skipped) { Write-Host "      $s0" } }
if ($fail -eq 0 -and $ok -gt 0) { Write-Host ("RESULT: {0} desktop shortcut icon(s) resolve through the shell." -f $ok) }
elseif ($ok -eq 0) { Write-Host 'RESULT: nothing to verify.' }
else { Write-Host 'RESULT: some icons still fall back to the generic icon - refresh the cache and rerun.' }

