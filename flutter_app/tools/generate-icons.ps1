$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$project = Split-Path $PSScriptRoot -Parent
$res = Join-Path $project 'android/app/src/main/res'
$branding = Join-Path $project 'assets/branding'
$mark = 'M79,36 L70,35 L80,28 Z M32,45 Q29,45 29,48 L29,60 Q29,63 32,63 L34,63 L34,45 Z M38,39 Q35,39 35,42 L35,66 Q35,69 38,69 L40,69 Q43,69 43,66 L43,42 Q43,39 40,39 Z M43,51 L65,51 L65,57 L43,57 Z M68,39 Q65,39 65,42 L65,66 Q65,69 68,69 L70,69 Q73,69 73,66 L73,42 Q73,39 70,39 Z M74,45 L76,45 Q79,45 79,48 L79,60 Q79,63 76,63 L74,63 Z'
$bar = $mark.Substring($mark.IndexOf('M32'))
$arc = 'M75.21,75.21 A30,30 0,1 1,75.21,32.79'
$svg = "<svg xmlns=`"http://www.w3.org/2000/svg`" width=`"1024`" height=`"1024`" viewBox=`"0 0 108 108`"><rect width=`"108`" height=`"108`" fill=`"#1C201C`"/><path d=`"$arc`" fill=`"none`" stroke=`"#B6A0FF`" stroke-width=`"4`" stroke-linecap=`"round`"/><path d=`"M79,36 L70,35 L80,28 Z`" fill=`"#B6A0FF`"/><path d=`"$bar`" fill=`"#D1FF5A`"/></svg>"
Set-Content -LiteralPath (Join-Path $branding 'myroutine-icon.svg') -Value $svg -Encoding utf8
function Write-Icon([int]$size, [string]$path) {
    $renderSize = $size * 4
    $bitmap = [System.Drawing.Bitmap]::new($renderSize, $renderSize)
    $g = [System.Drawing.Graphics]::FromImage($bitmap)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.Clear([System.Drawing.ColorTranslator]::FromHtml('#1C201C'))
    $g.ScaleTransform($renderSize / 108.0, $renderSize / 108.0)
    $purple = [System.Drawing.SolidBrush]::new([System.Drawing.ColorTranslator]::FromHtml('#B6A0FF'))
    $lime = [System.Drawing.SolidBrush]::new([System.Drawing.ColorTranslator]::FromHtml('#D1FF5A'))
    $pen = [System.Drawing.Pen]::new($purple, 4)
    $pen.StartCap = $pen.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
    $g.DrawArc($pen, 24, 24, 60, 60, 45, 270)
    $g.FillPolygon($purple, [System.Drawing.PointF[]]@([System.Drawing.PointF]::new(79,36), [System.Drawing.PointF]::new(70,35), [System.Drawing.PointF]::new(80,28)))
    foreach ($r in @(@(29,45,5,18,3), @(35,39,8,30,3), @(65,39,8,30,3), @(74,45,5,18,3))) {
        $x,$y,$w,$h,$radius = $r
        $d = $radius * 2
        $p = [System.Drawing.Drawing2D.GraphicsPath]::new()
        $p.AddArc($x,$y,$d,$d,180,90)
        $p.AddArc(($x+$w-$d),$y,$d,$d,270,90)
        $p.AddArc(($x+$w-$d),($y+$h-$d),$d,$d,0,90)
        $p.AddArc($x,($y+$h-$d),$d,$d,90,90)
        $p.CloseFigure()
        $g.FillPath($lime,$p)
        $p.Dispose()
    }
    $g.FillRectangle($lime,43,51,22,6)
    $output = [System.Drawing.Bitmap]::new($size,$size,[System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
    $outGraphics = [System.Drawing.Graphics]::FromImage($output)
    $outGraphics.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $outGraphics.DrawImage($bitmap,0,0,$size,$size)
    $output.Save($path,[System.Drawing.Imaging.ImageFormat]::Png)
    $outGraphics.Dispose(); $output.Dispose(); $pen.Dispose(); $purple.Dispose(); $lime.Dispose(); $g.Dispose(); $bitmap.Dispose()
}
foreach ($pair in @(@('mdpi',48),@('hdpi',72),@('xhdpi',96),@('xxhdpi',144),@('xxxhdpi',192))) {
    $dir = Join-Path $res "mipmap-$($pair[0])"
    Write-Icon $pair[1] (Join-Path $dir 'ic_launcher.png')
    $old = Join-Path $dir 'ic_launcher.webp'
    if (Test-Path -LiteralPath $old) { Remove-Item -LiteralPath $old }
}
$ios = Join-Path $project 'ios/Runner/Assets.xcassets/AppIcon.appiconset'
$contents = Get-Content -LiteralPath (Join-Path $ios 'Contents.json') -Raw | ConvertFrom-Json
foreach ($item in $contents.images) {
    $size = [int]([double]($item.size.Split('x')[0]) * [double]($item.scale.Replace('x','')))
    Write-Icon $size (Join-Path $ios $item.filename)
}
Write-Icon 1024 (Join-Path $branding 'myroutine-icon.png')
Write-Icon 256 (Join-Path (Split-Path $project -Parent) 'artifacts/MyRoutine-Launcher-Icon.png')
foreach ($dir in @('drawable','mipmap-anydpi-v26','mipmap-anydpi-v33')) { New-Item -ItemType Directory -Force (Join-Path $res $dir) | Out-Null }
$foreground = "<vector xmlns:android=`"http://schemas.android.com/apk/res/android`" android:width=`"108dp`" android:height=`"108dp`" android:viewportWidth=`"108`" android:viewportHeight=`"108`"><path android:pathData=`"$arc`" android:strokeColor=`"#B6A0FF`" android:strokeWidth=`"4`" android:strokeLineCap=`"round`"/><path android:pathData=`"M79,36 L70,35 L80,28 Z`" android:fillColor=`"#B6A0FF`"/><path android:pathData=`"$bar`" android:fillColor=`"#D1FF5A`"/></vector>"
Set-Content (Join-Path $res 'drawable/ic_launcher_foreground.xml') $foreground -Encoding utf8
Set-Content (Join-Path $res 'drawable/ic_launcher_monochrome.xml') ($foreground.Replace('#B6A0FF','#FFFFFF').Replace('#D1FF5A','#FFFFFF')) -Encoding utf8
$adaptive = '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android"><background android:drawable="@color/launcher_background"/><foreground android:drawable="@drawable/ic_launcher_foreground"/></adaptive-icon>'
Set-Content (Join-Path $res 'mipmap-anydpi-v26/ic_launcher.xml') $adaptive -Encoding utf8
Set-Content (Join-Path $res 'mipmap-anydpi-v33/ic_launcher.xml') ($adaptive.Replace('</adaptive-icon>','<monochrome android:drawable="@drawable/ic_launcher_monochrome"/></adaptive-icon>')) -Encoding utf8
Set-Content (Join-Path $res 'values/launcher_colors.xml') '<resources><color name="launcher_background">#1C201C</color></resources>' -Encoding utf8
Write-Output 'Launcher assets generated for Android and iOS.'
