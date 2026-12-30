# Fiery Desktop v0.2.0 Beta

A Windows screensaver that burns through a single snapshot of the primary display. Fire starts at a few UI corners, spreads along window borders and the taskbar, then creeps across the panels. The default burn takes 75 seconds. A light breeze carries the flames, smoke and sparks in one direction throughout the run. Falling pieces land hot, fade from orange through dull red to charcoal, and cool into pale, flaky ash while ember cracks continue to pulse.

Download the latest release: [Fiery Desktop v0.2.0 Beta](https://github.com/jiludkumar-therealone/fiery-desktop/releases/tag/v0.2.0-beta)

## Features

* **Layered realistic flames** — blue-white roots, amber tongues and translucent red-orange tips driven by dual-layer rising turbulence along UI edges.
* **Subtle fixed-direction wind** — a steady breeze (rightward for even seeds, leftward for odd seeds) gently bends flames, smoke and drifting embers without reversing.
* **Sparks and embers** — GPU-rendered spark showers erupt from the burn front while glowing ember cracks pulse in the remaining char.
* **Falling charred flakes** — torn debris detaches behind the burn front and falls under gravity and drag with local eddies and tumbling.
* **Cooling ash pile** — landed pieces accumulate into an uneven 512-column height map, lose heat over 16–24 simulation seconds and turn into pale, flaky ash.
* **Smoke and heat light** — rising smoke wisps and quarter-resolution firelight scatter over the unburned desktop.
* **Dynamic synthesised CC0 sound** — original 48 kHz stereo procedural audio (roar, wind, crackles, landing rustles, smouldering hiss and ember ticks) with a mute option.

[Watch the 78-second preview with sound](Preview/v3-burn.mp4) · [Inspect hot coals and cooled ash at 60 seconds](Preview/v3-closeup.png)

| Synthetic desktop | Ignition | Spread | Char | Embers |
| --- | --- | --- | --- | --- |
| File Explorer | [5 s](Preview/v3-sample-05s.png) | [20 s](Preview/v3-sample-20s.png) | [45 s](Preview/v3-sample-45s.png) | [78 s](Preview/v3-sample-burnt.png) |
| Workspace | [5 s](Preview/v3-ui-05s.png) | [20 s](Preview/v3-ui-20s.png) | [45 s](Preview/v3-ui-45s.png) | [78 s](Preview/v3-ui-burnt.png) |

## Build and try it

Use 64-bit Windows with .NET Framework 4.x, Direct3D 11 and d3dcompiler_47.dll. Run these commands in Windows PowerShell from the project folder.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Build.ps1
.\Test-Windowed.bat --image Sample-ui.png --seed 28 --mute
```

Build.ps1 calls the Framework64 v4.0.30319 C# compiler and embeds the HLSL and fallback image. It produces version 3.0.0.0 as byte-identical FieryDesktop.scr and FieryDesktop.exe. No NuGet packages or network connection are needed. The batch file passes extra arguments through to the EXE. Press **Esc** to close the test window.

## Modes and settings

| Argument | Effect |
| --- | --- |
| `/c`, `/c:HWND` or no arguments | Open settings. Choose a burn duration from 20 to 150 seconds and optionally check **Mute fire sounds**. |
| `/s` | Run on the primary display. A key, mouse click, wheel action or movement beyond four pixels exits. Session lock and deactivation also close it. |
| `/p HWND` or `/p:HWND` | Render inside a Windows preview host at 3× speed with audio disabled. |
| `--windowed` | Run in a resizable test window. |
| `--image FILE` | Read an image in place of the live snapshot. |
| `--seed N` | Repeat ignition, wind, turbulence, sparks, falling pieces, pile and sound. Offline default is 28. Live runs use a fresh seed. |
| `--duration N` | Override the burn duration in seconds for this process. |
| `--time-scale F` | Multiply elapsed time by 0.01 to 100 for live animation, streamed frames and the audio simulation. PNG timestamps stay absolute. |
| `--mute` | Disable live audio for this run. |
| `--screenshot-at S FILE.png` | Render an absolute simulation time in seconds offscreen. Repeat for multiple PNGs. |
| `--benchmark FILE.txt` | Write the adapter, resolution, map build time and synchronized active-burn frame rate. Report the wind range and reversals. With screenshots, also list particle counts, pile heights, wind, mean heat, ash fraction and smouldering sound level at each time. |
| `--export-audio S FILE.wav` | Write S seconds of stereo 48 kHz 16-bit PCM without opening the audio device. Explicit exports work even when playback is muted. |
| `--frames FPS S` | Stream raw BGRA frames to binary stdout for S seconds at 1280 pixels wide, preserving aspect ratio with an even height. Use a binary pipe as in Test-Render.ps1. |

**Save** writes only the application's preferences to `%LOCALAPPDATA%\FieryDesktop\settings.txt`. **Defaults** sets 75 seconds and sound on in the dialog. **Cancel** discards edits.

In live modes without an image, the application takes one capture in memory before showing its window. That snapshot can show sensitive content until the burn covers it. In offline modes the default source is the embedded synthetic Sample.png. Offline runs start from the 75-second default, accept an explicit duration and never capture the display or play audio. Output paths are relative to the working directory. When combining `--frames` with screenshots or a benchmark, all three use the stream resolution.

## How it works

* **Program.cs and Settings.cs** adapt the Frosty Desktop Windows Forms host. The screensaver uses its own rendering window and leaves the desktop pixels and files alone.
* **Contours.cs** computes Sobel gradients in the strongest colour channel, thins edges and uses hysteresis, straight runs and a corner tensor to distinguish controls and panel borders from text.
* **Growth.cs** selects four spaced ignition points and solves a weighted shortest-path problem on a four-pixel grid. Panel borders conduct heat quickly. Open areas have variable resistance and a slight upward bias. The solver balances distance and burned area to control pacing. A second channel pair stores ash texture and cracks based on irregular cell boundaries.
* **Simulation.cs** uses the arrival map to start spark showers on the burn front. Flakes break off behind it and fall under gravity and drag. Even seeds give a rightward breeze and odd seeds a leftward one. The strength varies slowly between 0.085 and 0.185. The shader uses the integral of that same wind to move the turbulence. Local eddies and tumbling can carry individual particles sideways against the prevailing breeze.
* **Pile cooling** uses 512 columns with four-pixel depth slices at 1080p. Each landing adds material to the height map, redistributes loose grains on steep slopes and stamps the new layers with an impact time and cooling rate. Individual pieces retain their position and shape. They lose heat over roughly 16 to 24 simulation seconds depending on size. Pale folds appear as the last heat drains away. Fresh material can still glow over a cold lower layer.
* **Renderer.cs and Fire.hlsl** trace 48 samples back toward the fuel at one fifth of each output dimension. Two layers of turbulence rise at different speeds. The blue-white roots give way to amber tongues and translucent red-orange tips. GPU quads draw sparks, glowing torn edges and settled flakes. A quarter-resolution pass spreads light from the fire and coals over two radii while preserving the unburned desktop. Hot areas and warm pile surfaces emit smoke. The fire is a screen-space approximation.
* **Sound.cs** mixes a stereo roar controlled by active area and its horizontal centre, filtered wind panned with the breeze, crackles on spark bursts and rustles on landings. The remaining heat of landed pieces controls the hiss and ember tick rate. The same 48 kHz synthesizer feeds four queued waveOut buffers or the offline WAV writer. If waveOut cannot open, the animation continues silently.

Rendering and audio each step through the same seeded schedule at 60 physics ticks per simulation second. This lets the audio thread fill its queue independently of the frame rate. Seeking backwards resets the physics and replays from zero. Rendering a given timestamp with the same source, seed, duration and GPU gives the same particle positions and pile whether reached directly or through earlier frames.

### Sound source and licence

All fire audio is original procedural synthesis. No recordings, sampled loops or external sound libraries are used. The synthesis in Sound.cs and its generated audio are offered under CC0 1.0 Universal (CC0-1.0), including the soundtrack in the MP4. This dedication covers the sound work only.

The rest of the project is licensed under the [MIT License](LICENSE).

## Offscreen tests and video

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Test-Render.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Test-Render.ps1 -Video
.\FieryDesktop.exe --image Sample.png --seed 28 --duration 75 --screenshot-at 5 early.png --screenshot-at 45 late.png --benchmark timing.txt
.\FieryDesktop.exe --image Sample-ui.png --seed 28 --duration 75 --export-audio 78 fire.wav
```

Test-Render.ps1 builds the project, checks the version and binary hashes, and uses only Sample.png and Sample-ui.png. It renders the eight 1920×1080 PNGs at 5, 20, 45 and 78 seconds with seed 28 and a 75-second burn. The 1100×520 close-up is an unscaled crop of the lower UI frame at 60 seconds.

The tests check the first frame against its source, corner and taskbar ignition, inward spread, airborne flakes and sparks, uneven pile growth, end-state embers, backward seeks, seed and duration changes, stereo separation, the audio envelope and repeatable WAV output.

* Wind checks cover 6,301 samples at 60 Hz from 0 to 105 seconds. They test the signed wind and the direction of accumulated drift. Seed 28 stayed rightward at 0.08527 to 0.18469. Seed 17 stayed leftward. Both had zero reversals.
* The image checks compare upper and lower layers at 60 seconds, then count hot and pale pixels at 78, 84 and 106 seconds. With no new impacts, the simulation must lose heat and gain ash. The UI pile reached 92.94% ash at 78 seconds and 100% at 106 seconds, averaged across pieces. A separate audio export checks that the cooled pile falls quiet.

The optional video step uses an existing FFmpeg on PATH or in the local WinGet Gyan.FFmpeg package. It streams 2,340 offscreen UI frames and muxes the matching audio. The included 20.16 MB movie runs at 1× speed for 75 seconds plus three seconds of embers. It uses H.264 yuv420p at 1280×720 and 30 fps with stereo AAC at 48 kHz. The script checks a 22 MB size limit and verifies the streams and duration when FFprobe is available beside FFmpeg. FFmpeg is only needed to recreate the movie.

### Measured performance

| Intel UHD Graphics 770, 1920×1080, seed 28 | One-time growth | Active burn |
| --- | ---: | ---: |
| [Sample.png](Preview/v3-sample-benchmark.txt) | 169 ms | 91.7 fps |
| [Sample-ui.png](Preview/v3-ui-benchmark.txt) | 205 ms | 90.8 fps |

The benchmark warms up, draws 180 offscreen frames from 25% to 65% of the burn and waits for GPU completion with a final staging readback. It includes physics and particle drawing. It excludes startup, capture, audio, PNG encoding and display presentation. Live rendering requests vertical sync. Performance depends on the driver and resolution. The WARP software fallback may be much slower. Fullscreen covers only the primary monitor.

## Manual installation

1. In File Explorer, create or open `%LOCALAPPDATA%\Microsoft\Windows\Screen Savers`.
2. Copy **FieryDesktop.scr** into that directory. The EXE and source files can stay here.
3. Open **Change screen saver** from Start. Select **Fiery Desktop** in **Screen Saver Settings**, choose **Settings** to adjust duration and mute, then select **Apply** when ready.

Building and testing do not install a screensaver or change Windows screen saver settings.
