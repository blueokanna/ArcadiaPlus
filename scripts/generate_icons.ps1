[CmdletBinding()]
param(
    [string]$Source = "assets/AcadiaPlusLight.jpg",
    [string]$DarkSource = "assets/AcadiaPlusDark.jpg"
)

$ErrorActionPreference = "Stop"
$repoRoot = Split-Path -Parent $PSScriptRoot
$sourcePath = [System.IO.Path]::GetFullPath((Join-Path $repoRoot $Source))

if (-not (Test-Path -LiteralPath $sourcePath -PathType Leaf)) {
    throw "Icon source not found: $sourcePath"
}

Add-Type -AssemblyName System.Drawing

function Resolve-RepoPath([string]$RelativePath) {
    $path = [System.IO.Path]::GetFullPath((Join-Path $repoRoot $RelativePath))
    if (-not $path.StartsWith($repoRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Refusing to write outside repository: $path"
    }
    return $path
}

function New-IconBitmap([System.Drawing.Image]$Image, [int]$Size, [switch]$Opaque) {
    $format = if ($Opaque) { [System.Drawing.Imaging.PixelFormat]::Format24bppRgb } else { [System.Drawing.Imaging.PixelFormat]::Format32bppArgb }
    $bitmap = [System.Drawing.Bitmap]::new($Size, $Size, $format)
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    try {
        $graphics.CompositingMode = [System.Drawing.Drawing2D.CompositingMode]::SourceCopy
        $graphics.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality
        $graphics.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
        $graphics.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
        $sampling = [System.Drawing.Imaging.ImageAttributes]::new()
        try {
            $sampling.SetWrapMode([System.Drawing.Drawing2D.WrapMode]::TileFlipXY)
            $rect = [System.Drawing.Rectangle]::new(0, 0, $Size, $Size)
            $graphics.DrawImage($Image, $rect, 0, 0, $Image.Width, $Image.Height, [System.Drawing.GraphicsUnit]::Pixel, $sampling)
        } finally { $sampling.Dispose() }
    } finally {
        $graphics.Dispose()
    }
    return $bitmap
}

function New-RoundedIcon([System.Drawing.Image]$Image, [int]$Inset = 0) {
    $edge = 2048 - 2 * $Inset
    $diameter = [int]($edge * .445)
    $far = 2048 - $Inset - $diameter
    $bitmap = [System.Drawing.Bitmap]::new(2048, 2048)
    $g = [System.Drawing.Graphics]::FromImage($bitmap)
    $path = [System.Drawing.Drawing2D.GraphicsPath]::new()
    $brush = [System.Drawing.TextureBrush]::new($Image)
    try {
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $brush.TranslateTransform($Inset, $Inset)
        $brush.ScaleTransform($edge / $Image.Width, $edge / $Image.Height)
        $path.AddArc($Inset, $Inset, $diameter, $diameter, 180, 90)
        $path.AddArc($far, $Inset, $diameter, $diameter, 270, 90)
        $path.AddArc($far, $far, $diameter, $diameter, 0, 90)
        $path.AddArc($Inset, $far, $diameter, $diameter, 90, 90)
        $path.CloseFigure()
        $g.FillPath($brush, $path)
    } finally {
        $path.Dispose()
        $brush.Dispose()
        $g.Dispose()
    }
    return $bitmap
}

function Write-Png([System.Drawing.Image]$Image, [int]$Size, [string]$RelativePath, [switch]$Opaque) {
    $path = Resolve-RepoPath $RelativePath
    [System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($path)) | Out-Null
    $bitmap = New-IconBitmap $Image $Size -Opaque:$Opaque
    try {
        $bitmap.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
    } finally {
        $bitmap.Dispose()
    }
}

function Get-IcoImageBytes([System.Drawing.Image]$Image, [int]$Size) {
    # MSVC's resource compiler rejects PNG-compressed ICO entries
    # (RC2176 "old DIB"), so every entry is written as a 32bpp BMP:
    # BITMAPINFOHEADER, bottom-up BGRA pixels, then a 1bpp AND mask whose
    # bits stay zero because the alpha channel carries the transparency.
    $bitmap = New-IconBitmap $Image $Size
    try {
        $stride = $Size * 4
        $maskStride = [int]([Math]::Ceiling($Size / 32.0) * 4)
        $maskSize = $maskStride * $Size
        $stream = [System.IO.MemoryStream]::new()
        $writer = [System.IO.BinaryWriter]::new($stream)
        try {
            $writer.Write([uint32]40)
            $writer.Write([int32]$Size)
            $writer.Write([int32]($Size * 2))
            $writer.Write([uint16]1)
            $writer.Write([uint16]32)
            $writer.Write([uint32]0)
            $writer.Write([uint32]($stride * $Size + $maskSize))
            $writer.Write([int32]0)
            $writer.Write([int32]0)
            $writer.Write([uint32]0)
            $writer.Write([uint32]0)

            $rect = [System.Drawing.Rectangle]::new(0, 0, $Size, $Size)
            $data = $bitmap.LockBits(
                $rect,
                [System.Drawing.Imaging.ImageLockMode]::ReadOnly,
                [System.Drawing.Imaging.PixelFormat]::Format32bppArgb
            )
            try {
                $row = [byte[]]::new($stride)
                for ($y = $Size - 1; $y -ge 0; $y--) {
                    [System.Runtime.InteropServices.Marshal]::Copy(
                        [System.IntPtr]::Add($data.Scan0, $y * $stride),
                        $row,
                        0,
                        $stride
                    )
                    $writer.Write($row, 0, $stride)
                }
            } finally {
                $bitmap.UnlockBits($data)
            }

            $writer.Write([byte[]]::new($maskSize), 0, $maskSize)
            $writer.Flush()
            # The leading comma stops PowerShell from enumerating the byte
            # array into its output stream; without it each call site would
            # receive one element per byte and every ICONDIRENTRY would carry
            # a bogus size, which rc.exe rejects with RC2176.
            return ,$stream.ToArray()
        } finally {
            $writer.Dispose()
            $stream.Dispose()
        }
    } finally {
        $bitmap.Dispose()
    }
}

function Write-Ico([System.Drawing.Image]$Image, [int[]]$Sizes, [string]$RelativePath) {
    $images = @($Sizes | ForEach-Object { Get-IcoImageBytes $Image $_ })
    $path = Resolve-RepoPath $RelativePath
    [System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($path)) | Out-Null
    $stream = [System.IO.File]::Create($path)
    $writer = [System.IO.BinaryWriter]::new($stream)
    try {
        $writer.Write([uint16]0)
        $writer.Write([uint16]1)
        $writer.Write([uint16]$Sizes.Count)
        $offset = 6 + (16 * $Sizes.Count)
        for ($index = 0; $index -lt $Sizes.Count; $index++) {
            $sizeByte = if ($Sizes[$index] -eq 256) { 0 } else { $Sizes[$index] }
            $writer.Write([byte]$sizeByte)
            $writer.Write([byte]$sizeByte)
            $writer.Write([byte]0)
            $writer.Write([byte]0)
            $writer.Write([uint16]1)
            $writer.Write([uint16]32)
            $writer.Write([uint32]$images[$index].Length)
            $writer.Write([uint32]$offset)
            $offset += $images[$index].Length
        }
        foreach ($bytes in $images) {
            $writer.Write($bytes)
        }
    } finally {
        $writer.Dispose()
        $stream.Dispose()
    }
}

function Write-MacIconSet([System.Drawing.Image]$Image, [string]$RelativeDirectory) {
    $directory = Resolve-RepoPath $RelativeDirectory
    $manifest = Get-Content -LiteralPath (Join-Path $directory "Contents.json") -Raw | ConvertFrom-Json
    foreach ($entry in $manifest.images) {
        if (-not $entry.filename) { continue }
        $points = [double]($entry.size -split 'x')[0]
        $scale = [int]($entry.scale.TrimEnd('x'))
        $pixels = [int][Math]::Round($points * $scale)
        Write-Png $Image $pixels (Join-Path $RelativeDirectory $entry.filename)
    }
}

$image = [System.Drawing.Image]::FromFile($sourcePath)
$dark = [System.Drawing.Image]::FromFile((Resolve-RepoPath $DarkSource))
try {
    foreach ($sourceImage in @($image, $dark)) {
        if ($sourceImage.Width -ne $sourceImage.Height -or $sourceImage.Width -lt 1024) {
            throw "Both icons must be square and at least 1024x1024"
        }
    }

    # Android adaptive icons use the checked-in day/night vector marks. iOS
    # supplies its own mask and requires opaque square source artwork.
    $ios = 'ios/Runner/Assets.xcassets/AppIcon.appiconset'
    Write-Png $image 1024 "$ios/Icon-App-1024x1024@1x.png" -Opaque
    Write-Png $dark 1024 "$ios/Icon-Dark.png" -Opaque
    foreach ($mode in @('base', 'dark')) {
        $isDark = $mode -eq 'dark'
        $art = if ($isDark) { $dark } else { $image }
        $suffix = if ($isDark) { '_dark' } else { '' }
        $rounded = New-RoundedIcon $art
        $mac = New-RoundedIcon $art 200
        try {
            Write-Ico $rounded @(16, 24, 32, 48, 64, 128, 256) "windows/runner/resources/app_icon$suffix.ico"
            Write-Png $rounded 256 "linux/runner/resources/app_icon$suffix.png"
            Write-Png $rounded 1024 "ohos/AppScope/resources/$mode/media/app_icon.png"
            Write-Png $rounded 1024 "ohos/entry/src/main/resources/$mode/media/icon.png"
            Write-Png $rounded 1024 "ohos/entry/src/main/resources/$mode/media/startIcon.png"
            if ($isDark) {
                foreach ($size in @(512, 1024)) {
                    Write-Png $mac $size "macos/Runner/Assets.xcassets/AppIconDark.imageset/dark_$size.png"
                }
            } else {
                Write-MacIconSet $mac 'macos/Runner/Assets.xcassets/AppIcon.appiconset'
            }
        } finally {
            $rounded.Dispose()
            $mac.Dispose()
        }
    }

    Write-Png $image 32 "web/favicon.png"
    Write-Png $image 192 "web/icons/Icon-192.png"
    Write-Png $image 512 "web/icons/Icon-512.png"
    Write-Png $image 192 "web/icons/Icon-maskable-192.png"
    Write-Png $image 512 "web/icons/Icon-maskable-512.png"

} finally {
    $dark.Dispose()
    $image.Dispose()
}

Write-Host "Generated ArcadiaPlus icons for Android, iOS, macOS, Windows, Linux, Web, and HarmonyOS."
