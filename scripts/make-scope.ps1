# Tekent het richtkijkerbeeld van de Fazblaster (FnafSBTrainer/Assets/scope.png):
# zwart masker met rond, anti-aliased kijkergat, donkere lensrand en een rood HUD-vizier.
# Volledig scherm 16:9; de trainer rekt het over het scherm. Opnieuw maken: powershell -File scripts/make-scope.ps1
param([string]$Out = (Join-Path $PSScriptRoot '..\FnafSBTrainer\Assets\scope.png'))
Add-Type -AssemblyName System.Drawing
$W, $H = 1920, 1080
$cx, $cy, $R = 960.0, 540.0, 507.0
$bmp = New-Object Drawing.Bitmap $W, $H, ([Drawing.Imaging.PixelFormat]::Format32bppArgb)
$g = [Drawing.Graphics]::FromImage($bmp)
$g.SmoothingMode = 'AntiAlias'; $g.PixelOffsetMode = 'HighQuality'; $g.CompositingQuality = 'HighQuality'
$g.Clear([Drawing.Color]::Transparent)

function Circle([float]$r) { New-Object Drawing.RectangleF ($cx - $r), ($cy - $r), (2 * $r), (2 * $r) }
function Polar([float]$r, [float]$deg) { $a = $deg * [math]::PI / 180; New-Object Drawing.PointF ($cx + $r * [math]::Cos($a)), ($cy + $r * [math]::Sin($a)) }
function NewPen($a, $red, $green, $blue, [float]$w, [bool]$round = $true) {
    $p = New-Object Drawing.Pen ([Drawing.Color]::FromArgb($a, $red, $green, $blue)), $w
    if ($round) { $p.StartCap = 'Round'; $p.EndCap = 'Round' }
    $p
}
# Rood met gloed: eerst brede, doorzichtige lagen, dan de kern.
$red = @(255, 36, 24)
function Glow([scriptblock]$draw, [float]$w, [int]$a = 235, $color = $red) {
    foreach ($layer in @(@(($w + 10), 18), @(($w + 5), 45), @($w, $a))) {
        $pen = NewPen $layer[1] $color[0] $color[1] $color[2] $layer[0]
        & $draw $pen
        $pen.Dispose()
    }
}

# 1. Masker: zwart met een rond gat (anti-aliased rand).
$path = New-Object Drawing.Drawing2D.GraphicsPath
$path.FillMode = 'Alternate'
$path.AddRectangle((New-Object Drawing.RectangleF 0, 0, $W, $H))
$path.AddEllipse((Circle $R))
$g.FillPath((New-Object Drawing.SolidBrush ([Drawing.Color]::Black)), $path)

# 2. Lensrand: van zwart aan de rand naar helder, binnen de buitenste ~16% van het gat.
$lens = New-Object Drawing.Drawing2D.GraphicsPath
$lens.AddEllipse((Circle ($R + 1)))
$brush = New-Object Drawing.Drawing2D.PathGradientBrush $lens
$brush.CenterColor = [Drawing.Color]::FromArgb(0, 0, 0, 0)
$brush.SurroundColors = @([Drawing.Color]::FromArgb(255, 0, 0, 0))
$blend = New-Object Drawing.Drawing2D.Blend 5
$blend.Positions = [single[]]@(0, .025, .07, .16, 1)
$blend.Factors = [single[]]@(0, .45, .8, 1, 1)
$brush.Blend = $blend
$g.FillEllipse($brush, (Circle ($R + 1)))

# 3. Ringen.
Glow { param($p) $g.DrawEllipse($p, (Circle ($R - 16))) } 2 170
$thin = NewPen 110 255 60 40 1; $g.DrawEllipse($thin, (Circle ($R - 28)))

# 4. Dikke boogstukken (linksboven en rechtsonder) met een gloeiend uiteinde.
Glow { param($p) $g.DrawArc($p, (Circle ($R - 44)), 192, 66) } 7
Glow { param($p) $g.DrawArc($p, (Circle ($R - 44)), 12, 66) } 7
foreach ($ring in @(@(26, 30), @(15, 70), @(8, 160), @(4, 255))) {
    $pt = Polar ($R - 44) 258
    $b = New-Object Drawing.SolidBrush ([Drawing.Color]::FromArgb($ring[1], 255, 150, 60))
    $g.FillEllipse($b, $pt.X - $ring[0], $pt.Y - $ring[0], 2 * $ring[0], 2 * $ring[0])
}
# Zachte witte binnenboog links.
$white = NewPen 70 255 255 255 4; $g.DrawArc($white, (Circle ($R - 92)), 140, 70)

# 5. Schaalstreepjes onderaan, oplopend in lengte.
for ($i = 0; $i -le 20; $i++) {
    $deg = 62 + $i * 2.8
    $len = 8 + $i * .9
    $pen = NewPen (90 + $i * 7) 255 40 28 3 $false
    $g.DrawLine($pen, (Polar ($R - 62) $deg), (Polar ($R - 62 - $len) $deg))
}
# Stippen buiten het gat, links en rechts, vervagend.
for ($i = 0; $i -lt 10; $i++) {
    foreach ($side in @(180, 0)) {
        $deg = $side - 40 + $i * 9
        $pt = Polar ($R + 26) $deg
        $alpha = [int](230 - $i * 18); if ($side -eq 0) { $alpha = [int](60 + $i * 18) }
        $b = New-Object Drawing.SolidBrush ([Drawing.Color]::FromArgb($alpha, 255, 40, 28))
        $g.FillEllipse($b, $pt.X - 3.5, $pt.Y - 3.5, 7, 7)
    }
}

# 6. Kruisdraad: dikke staven bij de rand, gestippelde lijnen naar het midden.
foreach ($dir in @(@(1, 0), @(-1, 0), @(0, 1), @(0, -1))) {
    $dx, $dy = $dir
    $outer = $R + 40; $postEnd = $R - 95; $inner = 58
    Glow { param($p) $g.DrawLine($p, ($cx + $dx * $outer), ($cy + $dy * $outer), ($cx + $dx * $postEnd), ($cy + $dy * $postEnd)) } 4
    $dash = NewPen 200 255 50 36 1.6 $false
    $dash.DashPattern = [single[]]@(6, 4)
    $g.DrawLine($dash, ($cx + $dx * $postEnd), ($cy + $dy * $postEnd), ($cx + $dx * $inner), ($cy + $dy * $inner))
    # Midden: vier dikke streepjes die de kleine cirkel kruisen.
    Glow { param($p) $g.DrawLine($p, ($cx + $dx * 50), ($cy + $dy * 50), ($cx + $dx * 20), ($cy + $dy * 20)) } 5
}
Glow { param($p) $g.DrawEllipse($p, (Circle 34)) } 2.5
foreach ($ring in @(@(9, 40), @(5, 110), @(2.6, 255))) {
    $b = New-Object Drawing.SolidBrush ([Drawing.Color]::FromArgb($ring[1], 255, 40, 28))
    $g.FillEllipse($b, $cx - $ring[0], $cy - $ring[0], 2 * $ring[0], 2 * $ring[0])
}

# 7. Witte hoekhaken om het midden en kleine plustekens bij de rand.
$bracket = NewPen 215 255 255 255 2.5 $false
$s, $arm = 118, 24
foreach ($corner in @(@(-1, -1), @(1, -1), @(-1, 1), @(1, 1))) {
    $x = $cx + $corner[0] * $s; $y = $cy + $corner[1] * $s
    $g.DrawLine($bracket, $x, $y, ($x - $corner[0] * $arm), $y)
    $g.DrawLine($bracket, $x, $y, $x, ($y - $corner[1] * $arm))
}
$plus = NewPen 200 255 255 255 1.6 $false
foreach ($deg in @(232, 300, 146, 160, 34, 62)) {
    $pt = Polar ($R - 6) $deg
    $g.DrawLine($plus, ($pt.X - 5), $pt.Y, ($pt.X + 5), $pt.Y)
    $g.DrawLine($plus, $pt.X, ($pt.Y - 5), $pt.X, ($pt.Y + 5))
}

$g.Dispose()
$full = [IO.Path]::GetFullPath($Out)
$bmp.Save($full, [Drawing.Imaging.ImageFormat]::Png)
$bmp.Dispose()
"Saved $full"
