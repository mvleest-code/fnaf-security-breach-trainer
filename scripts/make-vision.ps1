# Tekent de maskers van de nachtkijker (FnafSBTrainer/Assets):
# - nightvision-binocular.png: twee overlappende kokers met anti-aliased rand en vignet naar de rand;
# - nightvision-vignette.png: zacht donker wordende rand voor zonder verrekijkermasker;
# - heat.png: zachte ronde vlek voor de warmtebeelden van de thermische kijker.
# Volledig scherm 16:9. Opnieuw maken: powershell -File scripts/make-vision.ps1
param([string]$OutDir = (Join-Path $PSScriptRoot '..\FnafSBTrainer\Assets'))
Add-Type -AssemblyName System.Drawing
Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @'
using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
public static class VisionMask {
    static byte[] Pixels(int w, int h, Func<double, double, double> alpha, byte rgb = 0) {
        var data = new byte[w * h * 4];
        for (int y = 0; y < h; y++)
            for (int x = 0; x < w; x++) {
                double a = Math.Max(0, Math.Min(1, alpha(x + .5, y + .5)));
                int i = (y * w + x) * 4;
                data[i] = rgb; data[i + 1] = rgb; data[i + 2] = rgb;
                data[i + 3] = (byte)Math.Round(a * 255);
            }
        return data;
    }
    // Zachte ronde warmtevlek: wit, van vol in het midden naar 0 aan de rand.
    public static void Heat(string path) {
        int s = 128;
        Save(Pixels(s, s, (x, y) => {
            double r = Math.Sqrt((x - 64) * (x - 64) + (y - 64) * (y - 64)) / 64;
            if (r >= 1) return 0;
            double t = 1 - r;
            return t * t * (3 - 2 * t);
        }, 255), s, s, path);
    }
    static void Save(byte[] data, int w, int h, string path) {
        using (var bmp = new Bitmap(w, h, PixelFormat.Format32bppArgb)) {
            var lk = bmp.LockBits(new Rectangle(0, 0, w, h), ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
            Marshal.Copy(data, 0, lk.Scan0, data.Length);
            bmp.UnlockBits(lk);
            bmp.Save(path, ImageFormat.Png);
        }
    }
    public static void Binocular(string path) {
        int w = 1920, h = 1080; double r = 497, cy = 540, c1 = 576, c2 = 1344, soft = 230;
        Save(Pixels(w, h, (x, y) => {
            double d1 = r - Math.Sqrt((x - c1) * (x - c1) + (y - cy) * (y - cy));
            double d2 = r - Math.Sqrt((x - c2) * (x - c2) + (y - cy) * (y - cy));
            double e = Math.Max(d1, d2); // pixels binnen de dichtstbijzijnde rand
            if (e <= 0) return 1;
            double edge = e < 1.5 ? 1 - e / 1.5 : 0; // anti-aliasing
            double v = Math.Max(0, 1 - e / soft);
            double vignette = .92 * v * v * v + .1 * v; // donker naar de rand, helder midden
            return Math.Max(edge, vignette);
        }), w, h, path);
    }
    public static void Vignette(string path) {
        int w = 1920, h = 1080;
        Save(Pixels(w, h, (x, y) => {
            double nx = (x - w / 2.0) / (w / 2.0), ny = (y - h / 2.0) / (h / 2.0);
            double rr = Math.Sqrt(nx * nx * .78 + ny * ny);
            double t = Math.Max(0, (rr - .45) / .75);
            return Math.Min(.97, Math.Pow(t, 1.7) * 1.15);
        }), w, h, path);
    }
}
'@
$dir = [IO.Path]::GetFullPath($OutDir)
[VisionMask]::Binocular((Join-Path $dir 'nightvision-binocular.png'))
[VisionMask]::Vignette((Join-Path $dir 'nightvision-vignette.png'))
[VisionMask]::Heat((Join-Path $dir 'heat.png'))
"Saved to $dir"
