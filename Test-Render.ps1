# Offscreen only, using the two local synthetic desktops.
param([switch]$Video)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Drawing
$folder=Join-Path $PSScriptRoot 'Preview'
[void][IO.Directory]::CreateDirectory($folder)
$exe=Join-Path $PSScriptRoot 'FieryDesktop.exe'
$prefix='--duration 75 --seed 28 --mute'
function Invoke-FieryRender([string]$Source,[string]$Options) {
    $psi=[Diagnostics.ProcessStartInfo]::new($exe,"--image $Source $prefix $Options")
    $psi.WorkingDirectory=$PSScriptRoot
    $psi.UseShellExecute=$false
    $psi.CreateNoWindow=$true
    $psi.RedirectStandardError=$true
    $proc=[Diagnostics.Process]::Start($psi)
    try {
        $err=$proc.StandardError.ReadToEndAsync()
        if (!$proc.WaitForExit(120000)) { $proc.Kill(); throw 'Offline render timeout.' }
        if ($proc.ExitCode) { throw "Render failed. $($err.Result)" }
    } finally { $proc.Dispose() }
}

function Write-FieryMovie([string]$Audio) {
    $ffmpeg=(Get-Command ffmpeg.exe -ErrorAction SilentlyContinue).Source
    if (!$ffmpeg) {
        $ffmpeg=Get-ChildItem "$env:LOCALAPPDATA\Microsoft\WinGet\Packages\Gyan.FFmpeg*\*\bin\ffmpeg.exe" |
            Select-Object -First 1 -ExpandProperty FullName
    }
    if (!$ffmpeg) { throw 'FFmpeg is required for -Video.' }
    $movie=Join-Path $folder 'v1-burn.mp4'
    $src=[Diagnostics.ProcessStartInfo]::new($exe,"--image Sample-ui.png $prefix --frames 60 78")
    $src.RedirectStandardOutput=$true
    $dst=[Diagnostics.ProcessStartInfo]::new($ffmpeg,(
        '-hide_banner -loglevel error -y -f rawvideo -pixel_format bgra -video_size 1280x720 -framerate 60 -i pipe:0 '+
        "-i ""$Audio"" -c:v libx264 -preset fast -crf 17 -pix_fmt yuv420p -c:a aac -b:a 192k -movflags +faststart ""$movie"""))
    $dst.RedirectStandardInput=$true
    foreach ($psi in $src,$dst) {
        $psi.WorkingDirectory=$PSScriptRoot
        $psi.UseShellExecute=$false
        $psi.CreateNoWindow=$true
        $psi.RedirectStandardError=$true
    }
    $reader=$writer=$null
    try {
        Write-Host 'Encoding 4,680 synthetic frames with stereo fire audio...'
        $writer=[Diagnostics.Process]::Start($dst)
        $log=$writer.StandardError.ReadToEndAsync()
        $reader=[Diagnostics.Process]::Start($src)
        $err=$reader.StandardError.ReadToEndAsync()
        # Binary stream avoids PowerShell text conversion and temporary frames.
        $reader.StandardOutput.BaseStream.CopyTo($writer.StandardInput.BaseStream,262144)
        $writer.StandardInput.Close()
        $reader.WaitForExit()
        $writer.WaitForExit()
        if ($reader.ExitCode -or $writer.ExitCode) { throw "Encoding failed. $($err.Result) $($log.Result)" }
        Write-Host "Created $movie"
    } finally {
        foreach ($p in $reader,$writer) {
            if ($p) {
                if (!$p.HasExited) { $p.Kill() }
                $p.Dispose()
            }
        }
    }
}

if (!('FieryProbe' -as [type])) {
    Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @"
using System;
using System.Drawing;
using System.IO;
public static class FieryProbe {
    public static double[] Measure(Bitmap src,Bitmap img,Rectangle box,int stride) {
        int n=0,changed=0,dark=0,fire=0,ember=0;
        double diff=0;
        for(int y=box.Top;y<box.Bottom;y+=stride)
        for(int x=box.Left;x<box.Right;x+=stride) {
            Color a=src.GetPixel(x,y),b=img.GetPixel(x,y);
            int d=Math.Abs(a.R-b.R)+Math.Abs(a.G-b.G)+Math.Abs(a.B-b.B);
            diff+=d;
            n++;
            if (d>42) changed++;
            if (b.R+b.G+b.B<58) dark++;
            if (b.R>210 && b.G>50 && b.G<230 && b.B<110) fire++;
            if (b.R>45 && b.R>3*b.G && b.G<60) ember++;
        }
        return new double[]{diff/(3*n),100.0*changed/n,100.0*dark/n,100.0*fire/n,100.0*ember/n};
    }
    public static double Level(string file,int start,int seconds) {
        using (var r=new BinaryReader(File.OpenRead(file))) {
            if(r.ReadInt32()!=0x46464952 || r.BaseStream.Length!=44+78*192000)
                throw new Exception("Unexpected WAV format or size.");
            r.BaseStream.Position=44+192000*start;
            double sum=0;
            for(int i=0;i<96000*seconds;i++) {
                double sample=r.ReadInt16()/32768.0;
                sum+=sample*sample;
            }
            return 10*Math.Log10(sum/(96000*seconds));
        }
    }
}
"@
}

function Get-FieryHash([string]$Name) {
    (Get-FileHash -LiteralPath (Join-Path $folder $Name)).Hash
}
function Test-FierySample([string]$Source,[string]$Label) {
    $base="v1-$Label"
    $render="--screenshot-at 0 Preview\check-start.png --benchmark Preview\$base-benchmark.txt"
    foreach ($t in '05s','20s','45s','burnt') {
        $time=if ($t -eq 'burnt') {75} else {[int]$t.TrimEnd('s')}
        $render+=" --screenshot-at $time Preview\$base-$t.png"
    }
    Invoke-FieryRender $Source $render
    Invoke-FieryRender $Source '--screenshot-at 20 Preview\check-repeat.png --screenshot-at 80 Preview\check-late.png'
    $mid=Get-FieryHash "$base-20s.png"
    if ($mid -ne (Get-FieryHash 'check-repeat.png')) { throw "Seeded frames differ for $Source" }
    if ((Get-FieryHash "$base-burnt.png") -eq (Get-FieryHash 'check-late.png')) { throw 'Inactive ember tail.' }
    foreach ($variant in '--seed 17','--duration 100') {
        Invoke-FieryRender $Source "$variant --screenshot-at 20 Preview\check-repeat.png"
        if ($mid -eq (Get-FieryHash 'check-repeat.png')) { throw "No change for $variant" }
    }
    $original=[Drawing.Bitmap]::new((Join-Path $PSScriptRoot $Source))
    $images=@()
    try {
        foreach ($f in 'check-start',"$base-05s","$base-20s","$base-45s","$base-burnt",'check-late') {
            $images+=[Drawing.Bitmap]::new((Join-Path $folder "$f.png"))
        }
        $all=[Drawing.Rectangle]::new(0,0,1920,1080)
        $measure=@()
        foreach ($img in $images) { $measure+=,([FieryProbe]::Measure($original,$img,$all,4)) }
        $first,$early,$middle,$late,$end,$tail=$measure
        # Seed 28 starts near the upper-right window corner and one taskbar end.
        if ($Label -eq 'ui') {
            $corner=[Drawing.Rectangle]::new(1518,145,64,92)
            $bar=[Drawing.Rectangle]::new(0,995,100,42)
        } else {
            $corner=[Drawing.Rectangle]::new(1520,175,65,100)
            $bar=[Drawing.Rectangle]::new(1810,1000,110,48)
        }
        $center=[Drawing.Rectangle]::new(710,445,460,140)
        $edge=[FieryProbe]::Measure($original,$images[1],$corner,1)
        $taskbar=[FieryProbe]::Measure($original,$images[1],$bar,1)
        $inside=[FieryProbe]::Measure($original,$images[1],$center,2)
        $inward=[FieryProbe]::Measure($original,$images[3],$center,2)
        Write-Host ('{0} | 5s flame pixels at corner {1:F1}%, taskbar {2:F1}%, interior change {3:F1}% | changed at 5/20/45s {4:F1}/{5:F1}/{6:F1}% | dark end {7:F1}%, embers {8:F2}%' -f $Source,$edge[3],$taskbar[3],$inside[1],$early[1],$middle[1],$late[1],$end[2],$end[4])
        if ($first[0] -gt 0.1) { throw 'First frame differs from source.' }
        if ($edge[3] -lt 2 -or $taskbar[3] -lt 2 -or $inside[1] -gt 2 -or $early[1] -gt 35) { throw 'Check initial UI ignition.' }
        if ($middle[1] -lt $early[1]+12 -or $late[1] -lt $middle[1]+15 -or $inward[1] -lt 15 -or $middle[3] -lt 1) { throw 'Check advancing burn.' }
        foreach ($m in $end,$tail) {
            if ($m[2] -lt 92 -or $m[3] -gt .1 -or $m[4] -lt .02) { throw 'Check final char and embers.' }
        }
        if ($Label -eq 'ui') {
            $crop=$images[2].Clone([Drawing.Rectangle]::new(90,130,840,505),$images[2].PixelFormat)
            try { $crop.Save((Join-Path $folder 'v1-closeup.png'),[Drawing.Imaging.ImageFormat]::Png) }
            finally { $crop.Dispose() }
        }
    } finally {
        $original.Dispose()
        foreach ($img in $images) { $img.Dispose() }
    }
    Get-Content -LiteralPath (Join-Path $folder "$base-benchmark.txt")
}

$wav=Join-Path $folder 'check-fire.wav'
try {
    Test-FierySample 'Sample.png' 'sample'
    Test-FierySample 'Sample-ui.png' 'ui'
    Invoke-FieryRender 'Sample-ui.png' '--export-audio 78 Preview\check-fire.wav'
    $begin=[FieryProbe]::Level($wav,0,5)
    $burn=[FieryProbe]::Level($wav,25,10)
    $tail=[FieryProbe]::Level($wav,73,5)
    Write-Host ('WAV RMS in dBFS, opening {0:F1}, active {1:F1}, embers {2:F1}' -f $begin,$burn,$tail)
    if ($burn -lt $begin+4 -or $burn -lt $tail+12 -or $tail -lt -85 -or $burn -gt -15) { throw 'Check audio envelope.' }
    Write-Host 'Render and audio checks passed.'
    if ($Video) { Write-FieryMovie $wav }
} finally {
    foreach ($name in 'check-start.png','check-repeat.png','check-late.png','check-fire.wav') {
        $path=Join-Path $folder $name
        if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path }
    }
}