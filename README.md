# Fiery Desktop

A Windows screensaver that burns through a single snapshot of the primary display. Fire starts at a few UI corners, spreads along window borders and the taskbar, then creeps across the panels. The default burn takes 75 seconds. Faint coals, wisps of smoke and quiet ticks continue until exit.

[Watch the 1× preview with sound](Preview/v1-burn.mp4) · [Inspect the full-resolution crop](Preview/v1-closeup.png)

| Synthetic desktop | Ignition | Spread | Char | Embers |
| --- | --- | --- | --- | --- |
| File Explorer | [5 s](Preview/v1-sample-05s.png) | [20 s](Preview/v1-sample-20s.png) | [45 s](Preview/v1-sample-45s.png) | [75 s](Preview/v1-sample-burnt.png) |
| Workspace | [5 s](Preview/v1-ui-05s.png) | [20 s](Preview/v1-ui-20s.png) | [45 s](Preview/v1-ui-45s.png) | [75 s](Preview/v1-ui-burnt.png) |

## Build and try it

Use 64-bit Windows with .NET Framework 4.x, Direct3D 11 and d3dcompiler_47.dll. Run these commands in Windows PowerShell from the project folder.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Build.ps1
.\Test-Windowed.bat --image Sample-ui.png --seed 28 --mute
```

Build.ps1 calls the Framework64 v4.0.30319 C# compiler and embeds the HLSL and fallback image. It produces byte-identical FieryDesktop.scr and FieryDesktop.exe. No NuGet packages or network connection are needed. The batch file passes extra arguments through to the EXE. Press **Esc** to close the test window.

## Modes and settings

| Argument | Effect |
| --- | --- |
| `/c`, `/c:HWND` or no arguments | Open settings. Choose a burn duration from 20 to 150 seconds and optionally check **Mute fire sounds**. |
| `/s` | Run on the primary display. A key, mouse click, wheel action or movement beyond four pixels exits. Session lock and deactivation also close it. |
| `/p HWND` or `/p:HWND` | Render inside a Windows preview host at 3× speed with audio disabled. |
| `--windowed` | Run in a resizable test window. |
| `--image FILE` | Read an image in place of the live snapshot. |
| `--seed N` | Repeat ignition, turbulence, charcoal texture and sound. Offline default is 28. Live runs use a fresh seed. |
| `--duration N` | Override the burn duration in seconds for this process. |
| `--time-scale F` | Multiply elapsed time by 0.01 to 100 for live animation, streamed frames and the audio envelope. |
| `--mute` | Disable live audio for this run. |
| `--screenshot-at S FILE.png` | Render an absolute simulation time in seconds offscreen. Repeat for multiple PNGs. |
| `--benchmark FILE.txt` | Write the adapter, resolution, map build time and synchronized active-burn frame rate. |
| `--export-audio S FILE.wav` | Write S seconds of stereo 48 kHz 16-bit PCM without opening the audio device. Explicit exports work even when playback is muted. |
| `--frames FPS S` | Stream raw BGRA frames to binary stdout for S seconds at 1280 pixels wide, preserving aspect ratio with an even height. Use a binary pipe as in Test-Render.ps1. |

**Save** writes only the application's preferences to `%LOCALAPPDATA%\FieryDesktop\settings.txt`. **Defaults** sets 75 seconds and sound on in the dialog. **Cancel** discards edits.

In live modes without an image, the application takes one capture in memory before showing its window. That snapshot can show sensitive content until the burn covers it. In offline modes the default source is the embedded synthetic Sample.png. Offline runs do not capture the display or play audio. Output paths are relative to the working directory. When combining `--frames` with screenshots or a benchmark, all three use the stream resolution.

## How it works

* **Program.cs and Settings.cs** adapt the Frosty Desktop Windows Forms host. The screensaver uses its own rendering window and leaves the desktop pixels and files alone.
* **Contours.cs** computes Sobel gradients in the strongest colour channel, thins edges and uses hysteresis, straight runs and a corner tensor to distinguish controls and panel borders from text.
* **Growth.cs** selects four spaced ignition points and solves a weighted shortest-path problem on a four-pixel grid. Panel borders conduct heat quickly. Open areas have variable resistance and a slight upward bias. The solver balances distance and burned area to control pacing. A second channel pair stores ash texture and cracks based on irregular cell boundaries.
* **Renderer.cs and Fire.hlsl** use two Direct3D 11 passes. The first integrates 48 fuel samples up a column at one fifth of each output dimension. The second warps that heat field with layers of rising fractal noise. It refracts nearby desktop pixels, casts warm light and shades the transition through brown paper, the incandescent rim and cracked black char. A few sparks and thin wisps drift up. The effect is a screen-space approximation. Thermal shading and motion are evaluated directly at the requested time.
* **Sound.cs** continuously synthesizes a stereo fire bed from filtered noise, varying gusts and short noise bursts through damped resonators. A histogram of newly burning area drives the roar and frequency of pops. The same generator feeds four queued waveOut buffers or the WAV writer. Shutdown interrupts the worker, resets the device, releases the buffers and closes waveOut. If the device cannot open, the animation continues silently.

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

Test-Render.ps1 regenerates the eight 1920×1080 PNGs, the 840×505 unscaled crop of the UI frame at 20 seconds and two benchmark reports. It checks the original frame, corner and taskbar ignition, a readable center, inward spread, identical same-seed renders, changed seed and duration, final darkness, moving embers and WAV levels.

The optional video step finds an existing FFmpeg on PATH or in the local WinGet Gyan.FFmpeg package. It pipes 4,680 offscreen Sample-ui.png frames into FFmpeg and muxes the matching offline WAV. The movie runs in real time for 75 seconds plus three seconds of continuing embers, with H.264 yuv420p at 1280×720 and 60 fps and stereo AAC at 48 kHz. FFmpeg is only needed to recreate the movie.

### Measured performance

| Intel UHD Graphics 770, 1920×1080, seed 28 | One-time growth | Active burn |
| --- | ---: | ---: |
| [Sample.png](Preview/v1-sample-benchmark.txt) | 127 ms | 146.4 fps |
| [Sample-ui.png](Preview/v1-ui-benchmark.txt) | 156 ms | 147.8 fps |

The benchmark warms up, draws 180 offscreen frames from 25% to 65% of the burn and waits for GPU completion with a final staging readback. It excludes startup, capture, audio, PNG encoding and display presentation. Live rendering requests vertical sync. Performance depends on the driver and resolution. The WARP software fallback may be much slower. Fullscreen covers only the primary monitor.

## Manual installation

1. In File Explorer, create or open `%LOCALAPPDATA%\Microsoft\Windows\Screen Savers`.
2. Copy **FieryDesktop.scr** into that directory. The EXE and source files can stay here.
3. Open **Change screen saver** from Start. Select **Fiery Desktop** in **Screen Saver Settings**, choose **Settings** to adjust duration and mute, then select **Apply** when ready.

Building and testing do not install a screensaver or change Windows screen saver settings.
