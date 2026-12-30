# Offscreen only, using the two local synthetic desktops.
param([switch]$Video)
$ErrorActionPreference='Stop'
& (Join-Path $PSScriptRoot 'Build.ps1')
Add-Type -AssemblyName System.Drawing
$folder=Join-Path $PSScriptRoot 'Preview'
[void][IO.Directory]::CreateDirectory($folder)
$exe=Join-Path $PSScriptRoot 'FieryDesktop.exe'
$scr=Join-Path $PSScriptRoot 'FieryDesktop.scr'
if ((Get-FileHash $exe).Hash -ne (Get-FileHash $scr).Hash -or [Diagnostics.FileVersionInfo]::GetVersionInfo($exe).FileVersion -ne '3.0.0.0') {
    throw 'Build version or binary mismatch.'
}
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
    $movie=Join-Path $folder 'v3-burn.mp4'
    $src=[Diagnostics.ProcessStartInfo]::new($exe,"--image Sample-ui.png $prefix --frames 30 78")
    $src.RedirectStandardOutput=$true
    $dst=[Diagnostics.ProcessStartInfo]::new($ffmpeg,(
        '-hide_banner -loglevel error -y -f rawvideo -pixel_format bgra -video_size 1280x720 -framerate 30 -i pipe:0 '+
        "-i ""$Audio"" -c:v libx264 -preset medium -crf 23 -maxrate 2020k -bufsize 4040k -pix_fmt yuv420p -c:a aac -b:a 144k -movflags +faststart ""$movie"""))
    $dst.RedirectStandardInput=$true
    foreach ($psi in $src,$dst) {
        $psi.WorkingDirectory=$PSScriptRoot
        $psi.UseShellExecute=$false
        $psi.CreateNoWindow=$true
        $psi.RedirectStandardError=$true
    }
    $reader=$writer=$null
    try {
        Write-Host 'Encoding 2,340 synthetic frames with stereo fire audio...'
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
        $bytes=(Get-Item -LiteralPath $movie).Length
        if ($bytes -gt 22000000) { throw "Video too large ($bytes bytes)" }
        $probe=Join-Path (Split-Path $ffmpeg) 'ffprobe.exe'
        if (Test-Path -LiteralPath $probe) {
            $info=(& $probe -v error -show_streams -show_format -of json $movie | Out-String | ConvertFrom-Json)
            $video=$info.streams | Where-Object codec_type -eq 'video'
            $sound=$info.streams | Where-Object codec_type -eq 'audio'
            if ($video.codec_name -ne 'h264' -or $video.pix_fmt -ne 'yuv420p' -or $video.width -ne 1280 -or
                $video.height -ne 720 -or $video.avg_frame_rate -ne '30/1' -or $video.nb_frames -ne '2340' -or
                $sound.codec_name -ne 'aac' -or $sound.channels -ne 2 -or $sound.sample_rate -ne '48000' -or
                [Math]::Abs([double]$sound.duration-78) -gt .03 -or [Math]::Abs([double]$info.format.duration-78) -gt .04) {
                throw 'Unexpected movie format or duration.'
            }
        }
        Write-Host "Created $movie ($bytes bytes)"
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
        int n=0,changed=0,dark=0,fire=0,ember=0,ash=0,hot=0;
        double diff=0;
        for(int y=box.Top;y<box.Bottom;y+=stride)
        for(int x=box.Left;x<box.Right;x+=stride) {
            Color a=src.GetPixel(x,y),b=img.GetPixel(x,y);
            int d=Math.Abs(a.R-b.R)+Math.Abs(a.G-b.G)+Math.Abs(a.B-b.B);
            diff+=d;
            n++;
            if (d>42) changed++;
            if ((2*b.R+5*b.G+b.B)<8*50) dark++;
            if (b.R>210 && b.G>50 && b.G<230 && b.B<110) fire++;
            if (b.B>80 && Math.Abs(b.R-b.B)<25 && Math.Abs(b.G-b.B)<18) ash++;
            if (b.R>155 && b.R>2*b.G && b.R>3*b.B) hot++;
            if (b.R>45 && b.R>3*b.G && b.G<60) ember++;
        }
        return new double[]{diff/(3*n),100.0*changed/n,100.0*dark/n,100.0*fire/n,100.0*ember/n,100.0*ash/n,100.0*hot/n};
    }
    public static double Level(string file,int start,int seconds,bool stereo=false,int length=78) {
        using (var r=new BinaryReader(File.OpenRead(file))) {
            if(r.ReadInt32()!=0x46464952 || r.BaseStream.Length!=44+length*192000)
                throw new Exception("Unexpected WAV format or size.");
            r.BaseStream.Position=20;
            if (r.ReadInt16()!=1 || r.ReadInt16()!=2 || r.ReadInt32()!=48000 || r.ReadInt32()!=192000 ||
                r.ReadInt16()!=4 || r.ReadInt16()!=16) throw new Exception("Expected 48 kHz stereo PCM16.");
            r.BaseStream.Position=44+192000*start;
            double sum=0;
            for(int i=0;i<48000*seconds;i++) {
                double l=r.ReadInt16()/32768.0,rgt=r.ReadInt16()/32768.0;
                sum+=stereo?(l-rgt)*(l-rgt):l*l+rgt*rgt;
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
function Test-FieryWind([string[]]$Report,[int]$Direction) {
    $row=$Report | Where-Object { $_ -like 'Wind samples=*' }
    if ($row -notmatch '^Wind samples=(\d+) min=(-?[\d.]+) max=(-?[\d.]+) reversals=(\d+)$') { throw 'Missing wind measurements.' }
    $lo=[double]$Matches[2]
    $hi=[double]$Matches[3]
    if ([int]$Matches[1] -ne 6301 -or [int]$Matches[4] -ne 0 -or $lo -gt $hi -or
        $Direction*$lo -lt .084 -or $Direction*$hi -lt .084 -or [Math]::Max([Math]::Abs($lo),[Math]::Abs($hi)) -gt .186) {
        throw "Wind is too strong, stalled or reversed. $row"
    }
    if ($Direction -lt 0) { Write-Host "Seed 17 | $row" }
}
function Test-FierySample([string]$Source,[string]$Label) {
    $base="v3-$Label"
    $render="--screenshot-at 0 Preview\check-start.png --benchmark Preview\$base-benchmark.txt"
    foreach ($t in '05s','20s','45s','60s','burnt') {
        $time=if ($t -eq 'burnt') {78} else {[int]$t.TrimEnd('s')}
        $name=if ($time -eq 60) {'check-pile'} else {"$base-$t"}
        $render+=" --screenshot-at $time Preview\$name.png"
    }
    $render+=' --screenshot-at 84 Preview\check-red.png --screenshot-at 106 Preview\check-cold.png'
    Invoke-FieryRender $Source $render
    Invoke-FieryRender $Source '--screenshot-at 80 Preview\check-late.png --screenshot-at 45 Preview\check-seek.png --screenshot-at 20 Preview\check-repeat.png'
    if ((Get-FieryHash "$base-45s.png") -ne (Get-FieryHash 'check-seek.png')) { throw 'Backward seek changed the particles.' }
    $mid=Get-FieryHash "$base-20s.png"
    if ($mid -ne (Get-FieryHash 'check-repeat.png')) { throw "Seeded frames differ for $Source" }
    if ((Get-FieryHash "$base-burnt.png") -eq (Get-FieryHash 'check-late.png')) { throw 'Inactive ember tail.' }
    foreach ($variant in '--seed 17','--duration 100') {
        $extra=if ($variant -eq '--seed 17' -and $Label -eq 'ui') {'--benchmark Preview\check-left.txt'} else {''}
        Invoke-FieryRender $Source "$variant --screenshot-at 20 Preview\check-repeat.png $extra"
        if ($extra) { Test-FieryWind (Get-Content -LiteralPath (Join-Path $folder 'check-left.txt')) -1 }
        if ($mid -eq (Get-FieryHash 'check-repeat.png')) { throw "No change for $variant" }
    }
    $original=[Drawing.Bitmap]::new((Join-Path $PSScriptRoot $Source))
    $images=@()
    try {
        foreach ($f in 'check-start',"$base-05s","$base-20s","$base-45s","$base-burnt",'check-late','check-pile','check-red','check-cold') {
            $images+=[Drawing.Bitmap]::new((Join-Path $folder "$f.png"))
        }
        $all=[Drawing.Rectangle]::new(0,0,1920,1080)
        $measure=@()
        foreach ($img in $images) { $measure+=,([FieryProbe]::Measure($original,$img,$all,4)) }
        $first,$early,$middle,$late,$end,$tail,$mix,$red,$cold=$measure
        foreach ($img in $images) {
            if ($img.Width -ne 1920 -or $img.Height -ne 1080) { throw 'Expected 1080p.' }
        }
        # Check rendered colour independently of simulation statistics.
        $bed=[Drawing.Rectangle]::new(0,990,1920,90)
        $above=[Drawing.Rectangle]::new(0,350,1920,300)
        $char=[FieryProbe]::Measure($original,$images[4],$above,2)
        $mixed=[FieryProbe]::Measure($original,$images[6],$bed,1)
        $bottom=[FieryProbe]::Measure($original,$images[4],$bed,1)
        $fading=[FieryProbe]::Measure($original,$images[7],$bed,1)
        $cool=[FieryProbe]::Measure($original,$images[8],$bed,1)
        $baseLayer=[FieryProbe]::Measure($original,$images[6],[Drawing.Rectangle]::new(0,1055,1920,25),1)
        $topLayer=[FieryProbe]::Measure($original,$images[6],[Drawing.Rectangle]::new(0,990,1920,25),1)
        Write-Host ('Hot pixels at 60/78/106s {0:F2}/{1:F2}/{2:F2}%, pale ash {3:F2}/{4:F2}/{5:F2}%, field embers {6:F2}%' -f $mixed[6],$bottom[6],$cool[6],$mixed[5],$bottom[5],$cool[5],$char[4])
        if ($char[4] -lt 2 -or $bottom[6] -lt .2 -or $bottom[5] -lt 15) { throw 'Missing visible pile, hot remnants or ember field.' }
        if ($mixed[6] -lt $bottom[6]+2 -or $bottom[6] -le $fading[6] -or $fading[6] -le $cool[6] -or
            $mixed[5] -ge $bottom[5] -or $bottom[5] -ge $fading[5] -or $fading[5] -ge $cool[5] -or
            $baseLayer[5] -le $topLayer[5] -or $baseLayer[6] -ge $topLayer[6]) {
            throw 'Expected fresh heat over older pale ash, then fading glow and more ash.'
        }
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
            if ($m[2] -lt 75 -or $m[3] -gt 6 -or $m[4] -lt 3) { throw 'Check final char and embers.' }
        }
        if ($Label -eq 'ui') {
            $crop=$images[6].Clone([Drawing.Rectangle]::new(405,560,1100,520),$images[6].PixelFormat)
            try { $crop.Save((Join-Path $folder 'v3-closeup.png'),[Drawing.Imaging.ImageFormat]::Png) }
            finally { $crop.Dispose() }
        }
    } finally {
        $original.Dispose()
        foreach ($img in $images) { $img.Dispose() }
    }
    $report=Get-Content -LiteralPath (Join-Path $folder "$base-benchmark.txt")
    $report | ForEach-Object { Write-Host $_ }
    Test-FieryWind $report 1
    $cooling=@{}
    $previous=0
    $seen=0
    foreach ($row in $report) {
        if ($row -match '^(78|84|106)s .*landed=(\d+) .*heat=([\d.]+) ash=([\d.]+) smoulder=([\d.]+)$') {
            $cooling[[int]$Matches[1]]=@([int]$Matches[2],[double]$Matches[3],[double]$Matches[4],[double]$Matches[5])
        }
        if ($row -match '^(20|45|78)s sparks=(\d+) airborne=(\d+) landed=(\d+) meanPx=([\d.]+) peakPx=([\d.]+)') {
            $seen++
            $mean=[double]$Matches[5]
            if ($mean -le $previous+3 -or [double]$Matches[6] -le $mean+8) { throw 'Pile missing, flat or stagnant.' }
            if ($Matches[1] -eq '78') {
                if ($mean -lt 65 -or [int]$Matches[4] -lt 1000) { throw 'Not enough debris accumulated.' }
            } elseif ([int]$Matches[2] -lt 300 -or [int]$Matches[3] -lt 8) { throw 'Missing sparks or falling flakes.' }
            $previous=$mean
        }
    }
    if ($seen -ne 3 -or $cooling.Count -ne 3) { throw 'Missing simulation checks.' }
    $a=$cooling[78]
    foreach ($time in 84,106) {
        $b=$cooling[$time]
        if ($a[0] -ne $b[0] -or $a[1] -le $b[1] -or $a[2] -ge $b[2] -or $a[3] -le $b[3]) {
            throw 'After the last impact, deposited heat and smoulder must fall while ash increases.'
        }
        $a=$b
    }
    if ($a[1] -gt .001 -or $a[2] -lt .999 -or $a[3] -gt .001) { throw 'Pile has not cooled.' }
}

$wav=Join-Path $folder 'check-fire.wav'
try {
    Test-FierySample 'Sample.png' 'sample'
    Test-FierySample 'Sample-ui.png' 'ui'
    Invoke-FieryRender 'Sample-ui.png' '--export-audio 78 Preview\check-fire.wav'
    Invoke-FieryRender 'Sample-ui.png' '--export-audio 78 Preview\check-repeat.wav'
    if ((Get-FieryHash 'check-fire.wav') -ne (Get-FieryHash 'check-repeat.wav')) { throw 'Seeded audio differs.' }
    $difference=[FieryProbe]::Level($wav,10,40,$true)
    Write-Host ('Stereo difference {0:F1} dBFS' -f $difference)
    if (!($difference -gt -55)) { throw 'No meaningful stereo separation.' }
    $begin=[FieryProbe]::Level($wav,0,5)
    $burn=[FieryProbe]::Level($wav,25,10)
    $tail=[FieryProbe]::Level($wav,73,5)
    Write-Host ('WAV RMS in dBFS, opening {0:F1}, active {1:F1}, embers {2:F1}' -f $begin,$burn,$tail)
    if ($burn -lt $begin+4 -or $burn -lt $tail+12 -or $tail -lt -85 -or $burn -gt -15) { throw 'Check audio envelope.' }
    # At 2x, 51-53 seconds covers 102-106 seconds of simulation.
    Invoke-FieryRender 'Sample-ui.png' '--time-scale 2 --export-audio 53 Preview\check-repeat.wav'
    $spent=[FieryProbe]::Level((Join-Path $folder 'check-repeat.wav'),51,2,$false,53)
    if (!($spent -lt $tail-18)) { throw 'Smouldering sound persisted beyond cooling.' }
    Write-Host 'Render and audio checks passed.'
    if ($Video) { Write-FieryMovie $wav }
} finally {
    foreach ($name in 'check-start.png','check-repeat.png','check-seek.png','check-late.png','check-repeat.wav','check-fire.wav','check-pile.png','check-red.png','check-cold.png','check-left.txt') {
        $path=Join-Path $folder $name
        if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path }
    }
}
