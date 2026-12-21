# SkyAbove resource use

## Multiple displays

Each screen keeps its own map image. In [Span](Map.md#display-layout), SkyAbove samples traffic once across the desktop and clips the animation layers to each window. In Independent mode it projects the same reports onto each active map separately.

Span requests enough detail for the most demanding display. During loading, a less dense panel may briefly need a larger image. SkyAbove downsamples it in the background to the panel’s backing pixel dimensions before caching it. Changing the display resolution invalidates a cached image even if the map covers the same area.

For extreme differences in density, SkyAbove limits excess sampling on an individual screen to 8,192 pixels along the longer edge, always allowing the screen’s full resolution. The physical scale and map extent stay the same. MapKit may draw built-in labels at a different size on a screen that reaches this limit.

Tracking covers visible maps and the selected display while its preview is open. Distinct regions can add [flight requests](Flights.md#location-and-network-use) and [local orbit searches](Satellites.md#calculation). All screens share the satellite download. The December 17 release comparison used one display.

### Map transitions

For a slow [map change](Map.md#loading-and-display), SkyAbove makes one temporary copy of the previous map at up to 448 pixels on its longer edge. Three background box-filter passes approximate a Gaussian blur with a standard deviation near 4% of that edge. The filter extends edge pixels to avoid dark borders. Mixing the result equally with a neutral gray at the source image's average luma reduces contrast without a fixed light tint. The same image covers the swap. Once the incoming map is ready, Core Animation fades out the cover and releases its layers.

#### Brightness during a map change

An AppKit test reused the same Seattle and Tokyo MapKit satellite images with a simulated 1.1-second wait. Each version rendered 96 samples of the presentation layers at 800 × 460, targeting 30 Hz. For each pair of consecutive frames, the test averaged the absolute change in 8-bit luma over all pixels. The largest such average fell from 4.30 to 2.07. The previous version blended two lightly blurred maps. The stronger glass kept the displayed pixels unchanged across the swap itself.

A separate test used solid backgrounds at gray levels 8 and 247 on two simulated displays. With an 850 ms load delay the first display took 443 ms to move from 10% to 90% of the brightness change, up from 189 ms. With a 90 ms delay it took 446 ms, up from 168 ms. The test also changed the display dimensions twice during a fade. Four of the 2,736 desktop samples had no measurable presentation layer immediately after window creation. All other desktop samples and all 1,368 preview samples retained full map coverage. The test measured rendered layers. Physical display output and perceived flicker can vary.

#### Initial coverage check

An AppKit comparison sampled two simulated displays and a SwiftUI settings preview at about 60 Hz. The requests used synthetic images and an 850 ms delay. The sequence included changing destinations mid-load, a window hidden and restored with the Space-change handler, switching to Span, changing the center display, two consecutive resolution changes, a failed load, a retry and a fast switch back to Independent.

| Surface | Samples without a visible, fully covered map before | After |
| --- | ---: | ---: |
| Desktop windows | 566 of 1,752 | 0 of 1,754 |
| Settings preview | 260 of 876 | 0 of 877 |

The check counted hidden or transparent desktop windows and missing full-size map layers. The updated Core Animation presentation trees also retained full coverage in every sample. The harness used the Space-change callback and synthetic screen geometries. It did not capture display output, physically switch Spaces or unplug a monitor.

### Span resolution check, December 18, 2026

An AppKit test used two connected displays, the production wallpaper layers and live MapKit snapshots of Osaka at a 380 km range. Both **Explore** and **Satellite** returned these dimensions with either screen as the center. The previous build used an average across the two displays.

| Panel | Backing pixels | Previous image | New MapKit image | New cached image |
| --- | --- | --- | --- | --- |
| MacBook | 3024 × 1964 | 2216 × 1438 | 3024 × 1964 | 3024 × 1964 |
| LG 4K | 3840 × 2160 | 4402 × 2506 | 6006 × 3420 | 3840 × 2160 |

Using the dimensions reported by macOS, a 10 km segment at the center latitude measured 15.75 mm on both panels with the LG as center and 7.93 mm on both with the MacBook as center. These lengths come from the rendered layer transforms. The test measured pixel dimensions and placement, without measuring perceived sharpness or peak memory.

## Christmas animation

Follow moves a group of nine tiles with a single Core Animation position animation. Every tile references the same evergreen image. The group wraps between camera updates, leaving an extra tile on each side for uninterrupted motion. No new background is drawn while panning. The preview uses the desktop image and the same offsets.

The soft background lights use two shared 192 × 192 textures. Each visible surface schedules six seconds of lights ahead and retires expired layers every five seconds. Only Core Animation updates their brightness and scale between batches. The preview can reconstruct the current lights from the artwork ID and desktop clock. Covering a display or hiding the preview releases its scheduler. Reduce Motion uses static layers.

The existing traffic sampler places one to four small groups of flecks per second along each satellite path. Groups born together share one camera transform. Flecks fade over 3.4–5.9 seconds, with fewer groups at wider ranges. Each star uses a single looping rotation animation for both its steady rotation and its occasional bursts of speed. Each bulb uses one opacity animation for the filament and halo behind a separate glass and socket layer.

### Offscreen measurements, December 2026

Three paired runs compared fixed and animated background lights with no traffic on a 3000 × 1880 Metal texture. The renderer sampled two frames 1/60 second apart at each of 120 simulated one-second updates after 10 warm-ups. The median of the three runs’ median second-frame times rose from 0.869 to 1.403 ms with a fixed camera and from 0.972 to 1.701 ms in Follow. Unique image data increased by 0.281 MiB in both cases. These measurements cover offscreen rendering only. They do not measure desktop power use.

On an M1 Pro, a Core Animation renderer drew to a 3000 × 1880 Metal texture. Each of three runs used 10 warm-up updates followed by 120 simulated one-second updates with synthetic traffic. The table compares the original fixed background and attached trails to the first scrolling version, before the separate glass layer and continuous star rotation. Each value is the median of the three run medians.

| Follow workload | Update CPU before | Update CPU after | Frame before | Frame after |
| --- | ---: | ---: | ---: | ---: |
| 48 aircraft and 10 satellites at 400 km | 0.58 ms | 1.63 ms | 1.28 ms | 1.52 ms |
| 180 aircraft and 76 satellites at 970 km | 1.99 ms | 4.46 ms | 2.59 ms | 3.62 ms |

With traffic removed, the same renderer took 0.899 ms per full frame for a stationary background and 0.963 ms for Follow. The camera update used 0.129 ms of main-thread CPU time in Follow. All 390 Follow checks, including warm-up, found just one 21.5 MiB image backing the nine tiles. GPU allocations were outside the image count. Across nine wraps the largest position error modulo the tile size was below 0.001 point. A stationary desktop can remain idle in normal use.

Update time covers main-thread layer changes and the transaction flush. Frame time covers the second full frame after each update, including the wait for the Metal queue. Both runs linked debug builds of SkyAbove to the same optimized harness. They exclude feed processing, WindowServer and display synchronization. These measurements do not establish on-screen frame rates or power consumption.

### Glass and star rotation

Three more paired Follow runs compared the first scrolling version with the separate glass layer, continuous rotation and hidden Follow ring in Christmas. At 58 targets the median frame time changed from 1.482 to 1.494 ms. At 256 targets it changed from 3.728 to 3.940 ms. The new version adds one static layer per aircraft and removes one ring. Both versions had the same number of active animation keys. Unique image data in the layer tree increased by 0.44 MiB.

An 8× close-up rendered three stationary lights for 300 frames. Every one of the 1,992 sampled pixels inside their brass sockets kept the same RGB values throughout. Mean brightness in the central light varied by 160–166 levels on an 8-bit scale. The translucent glass picked up some light at the edges.

## Desktop motion

The wallpaper windows retain `.stationary`. During some desktop animations, the system displays a still frame even as Core Animation's presentation layers advance. Waiting for the active Space notification can leave a visible jump at the end.

While a visible desktop has animated traffic, SkyAbove checks the on-screen window list in the background roughly ten times a second. It looks for sliding Dock copies, the WindowManager overlays for Mission Control and Show Desktop, Finder icons reappearing, or a displaced window moving back from a screen edge. These are observations on macOS 27.4. Window arrangements can change with the OS. With no matching signal the animation continues normally. A return from Show Desktop can be missed without a displaced window, and independent displays with the same size and vertical alignment may react together to a swipe. Reduce Motion, empty maps and sustained coverage of all desktops disable these checks.

The wallpaper holds layer time for about 0.4 seconds during an overview transition. During a Space switch, each observation of the Dock copies keeps the original frame in place, even when their positions stop changing. The copies disappear when the swipe finishes or reverses. A 1.25-second timeout runs from the last confirmation if the window list becomes unavailable. Ordinary coverage timing resumes after the gesture. Sleep, loss of tracking and extended stalls retain their separate reset behavior.

Aircraft, satellites and the follow camera use the same delayed sample times. Report validity and network polling still follow real time. During recovery the catalog search includes the positions at the displayed time so fast satellites can finish crossing the map. A smoothstep curve clears the accumulated delay over three times its duration, with a two-second minimum. Its prediction clock peaks at 1.5× normal speed. Actual frame timing and aircraft report corrections can affect measured speeds. All slices of a spanning map move together.

### Holding and reversing a trackpad swipe

On a 1512 × 982 point display the Dock copies remained present for 9.08 seconds, including about 7.5 seconds with the wallpaper held 613 points off center. Reversing the swipe removed the copies without requiring a Space change. The [transition tests](../Tests/SkyAboveTests/App/DesktopTransitionProbeTests.swift) replay this sequence.

An offscreen renderer test used a matching 9.083-second hold at 60 samples per second on a 513 km map. With the former fixed timeout the synthetic satellite and 480-knot aircraft had advanced 187.07 and 6.57 points from the held frame at release. With continuous detection both offsets were zero at release and the next frame advanced 0.356 and 0.013 points. A wider 1,000 km map kept both targets in view for the full recovery. Both came within 0.1 seconds of their live positions in about 26 seconds. These are layer measurements with simulated traffic. The trackpad observation recorded window geometry only.

### Earlier keyboard shortcut measurements

On a 1512 × 982 point Retina display, a synthetic near-polar satellite moved at approximately 20.6 pt/s on a 513 km map. The test used keyboard shortcuts and sampled a narrow strip of the composited display. The table gives the largest vertical step between adjacent samples with a visible marker in one run per build. Sampling gaps and differences in system animation timing affect these numbers. Obscured frames were excluded. The test did not exercise a physical trackpad.

| Operation | Before (pt) | With recovery (pt) |
| --- | ---: | ---: |
| Switch Spaces | 20.0 | 1.0 |
| Mission Control | 8.8 | 1.5 |
| Show Desktop | 8.0 | 1.8 |

An optimized offscreen test alternated the monitor off and on for four six-second intervals each. With 180 synthetic aircraft, 81 nearby satellites and one position update per second, process CPU increased from 0.26% to 0.61% of one core at 9.8 window queries per second. Stable window lists took about 21 µs to process on the main thread. These figures exclude WindowServer, GPU and whole-device power. The older release comparison below predates this monitor.

## Release comparison, December 17, 2026

These results are from an M1 Pro MacBook Pro with a 3024 × 1964 built-in display, macOS 27.4 and Swift 6.4.4. The baseline is the source tree before the performance changes. Both versions used Release optimization, the same map resolution and display refresh policy, one-second motion samples, a three-second Reduce Motion interval and a 300 ms hover delay. These measurements predate the removal of the traffic icon limit.

### Repeatable workload

The [benchmark](../Scripts/Benchmark/Run.swift) runs the real AppModel, AppKit event loop, projection, orbit search and Core Animation layers with 180 synthetic aircraft in view. It uses the same copy of a current CelesTrak catalog for both versions. The region is Seattle at 1,000 km with a 1512 × 982 point desktop at 2×. Orbits follow wall time, so satellite counts vary. The settings window stays closed. The synthetic map sits behind the normal desktop to avoid interfering with other apps. The benchmark feeds visibility transitions into the scheduler. The baseline keeps running in the covered phase because it has no visibility gate.

Each cell below is the median of three consecutive intervals per phase after five seconds of warm-up. The requested interval is 60 seconds. macOS timer coalescing can lengthen it, especially when idle. The script divides work by actual elapsed time. These samples quantify application work and include scheduling noise. They do not measure display presentation, WindowServer, whole-device battery draw or GPU power.

| Metric | Showing traffic, original | Showing traffic, updated | Covered, original | Covered, updated |
| --- | ---: | ---: | ---: | ---: |
| CPU as % of one core | 0.861 | 0.317 | 1.395 | 0.0008 |
| Interrupt wakeups/s | 25.03 | 1.40 | 24.95 | 0.047 |
| Process energy per second, mW | 7.634 | 1.891 | 5.992 | 0.0032 |
| Physical footprint at sample end, MiB | 115.7 | 66.6 | 85.2 | 66.6 |
| Mock flight requests per interval | 4 | 4 | 4 | 0 |
| Disk bytes written during sample | 0 | 0 | 0 | 0 |

The benchmark uses process user and system time from `getrusage`. It reads `ri_interrupt_wkups`, `ri_energy_nj`, `ri_phys_footprint` and `ri_diskio_byteswritten` from `proc_pid_rusage`. Interrupt wakeups are distinct from CPU package idle exits. The process energy counter excludes work charged elsewhere. A zero write delta describes these intervals only. It excludes catalog replacement and any caching performed by other processes.

### What changed

- Each desktop waits for five continuous seconds of full coverage and rechecks visibility before dropping its traffic layers and halo. Becoming visible during the wait cancels the pending pause, preserving the original animations and polling deadlines. Repeated hidden notifications keep the original deadline. Screen parameter notifications rebuild desktops only when the display layout, primary display, display IDs or backing scales change.
- When all desktops have paused and the settings panel is hidden, SkyAbove cancels both traffic loops and the animation clock. A visible panel can keep its preview current without animating the covered desktop. The benchmark measures settled coverage and excludes the five-second transition.
- The first flight response now updates the layer tree immediately. One paired synthetic startup observation measured 1,013 ms before and 14 ms after, from completion of the mock response to publication of the aircraft count following the layer update. That timing excludes the network, map loading, actual scanout and the entry fade.
- Pointer movement wakes an idle hover sampler. A timed hover still rechecks moving icons, paths and fade deadlines. Rapid movements share a 40 ms sampling interval. If AppKit cannot install the movement monitors, the sampler falls back to polling. The monitors observe only motion and dragging, and are removed when no targets remain.
- The [satellite search](Satellites.md#verification) rejects orbital planes too far from the search region before calculating precise positions. The search radius and exact in-range position calculation are unchanged. A successful catalog refresh now writes Apple LZ4 data. A 2,566,391-byte local CSV compressed to 1,499,693 bytes and decompressed byte-for-byte. Compression is local and separate from network transfer encoding.
- [Flight polling](Flights.md#location-and-network-use) reuses an unexpired response for the same rounded region without shifting its next deadline. Six consecutive same-region calls within a single refresh interval used one mock download instead of six. Ordinary visible polling continues every 15 seconds. A 200-aircraft synthetic response took 2.22 ms of CPU time to decode and prepare before and 1.42 ms after, measured as the median of seven batches of 100 iterations. Cards are formatted only on hover.
- The app waits to create the settings window until first use. It skips secondary calculations for fully clipped objects, lazily draws sprites and releases finished hover images.

After a long pause, SkyAbove resamples valid local reports at the current time. The restored overlay fades in over 200 ms while moving, unless Reduce Motion is enabled. Aircraft older than 60 seconds need a fresh response. Satellite candidates are recalculated on resume. Network monitoring, map requests, opt-in location following and the independent software updater can still do work while the wallpaper is covered.

### Switching Spaces

On macOS 27.4, a temporary AppKit test window used the production desktop window behavior, tracking model and renderer with one synthetic flight and one satellite. Each build switched four times between two Spaces with no normal windows open. Both received eight occlusion notifications and zero display parameter notifications. The previous build cleared the two icons on all four switches. The updated build cleared them on zero switches. In 383 samples taken about 10 ms apart, both original layers remained attached with position animations and full opacity. These are layer observations, not captured display frames.

In a separate run, covers lasting approximately 180, 450 and 800 ms preserved both layers. An uninterrupted cover retired them 5.2 seconds after the hidden notification. On reveal, both new layers had position animations immediately. The overlay's presentation opacity rose from 0.47 at the first check to 1 at the second. The [visibility tests](../Tests/SkyAboveTests/App/VisibilityTests.swift) also check the deadline, animation handoff, Reduce Motion and feed cancellation.

### Memory and long runs

The isolated traffic layer was exercised for 28,800 simulated one-second ticks per run, with 80 synthetic aircraft, 28 visible, one replaced ID every 15 seconds and 5,760 hover cycles. Three runs per build ended at a median 6.91 MiB before and 5.80 MiB after. The updated runs changed by −32 to +48 KiB from simulated hour one to hour eight. These were accelerated offscreen runs. They do not establish eight-hour memory behavior of the full app.

A second paired launch used a real Explore snapshot for Seattle, the same mock flight feed and a transparent settings panel with a running preview. Over four consecutive 30-second samples per build, the median physical footprint was 188.0 MiB before and 150.5 MiB after. The two processes ran concurrently. Peak footprint was similar at 560.2 and 562.5 MiB. These measurements include map loading and differ from a long-running desktop. The [raw samples](Performance.csv) include both the synthetic-map and Explore runs. Counts in covered rows are the last published counts, not continuing animation updates.

### Installed app

The live comparison used the existing 1,000 km Explore map, both traffic feeds and hover enabled, one Retina display and the settings panel open. The previous process was already warm. The updated process was measured soon after launch. Five-second samples were averaged over ten minutes before and four minutes after. Changes in traffic, system activity and the time since launch affect these numbers.

| Measurement | Original | Updated |
| --- | ---: | ---: |
| CPU as % of one core | 2.09 | 0.97 |
| Interrupt wakeups/s | 26.29 | 2.83 |
| Process energy per second, mW | 3.09 | 1.20 |
| Physical footprint, last minute average in MiB | 66.7 | 72.1 |
| Peak physical footprint since launch, MiB | 475.6 | 563.7 |
| Observed disk writes, bytes | 0 | 0 |

Memory results depend on the workload. The updated live app dropped from about 124 MiB to 72 MiB during the observation. The previous live process remained smaller. A standalone Apple Maps snapshot at the same display size peaked above 430 MiB without any traffic layers. The synthetic map benchmark does not capture that cost.

With the wallpaper active, the updated process received about 610 kB in four minutes. Raw network usage varies with aircraft density. Keeping the visible 15-second update cadence means bandwidth savings come primarily from fully hidden periods and repeated restarts.

The system GPU utilization counter had a median of 13% in both sets of 90 readings. Other apps were active. System load fluctuated substantially, and the privileged power sampler was unavailable. There is no conclusive measurement of GPU savings or incremental whole-Mac watts. The repeatable test verifies removal of traffic work when covered, and the visibility tests check that icons and repeating animations are removed.

### Repeating the comparison

Run `swift test` and `swift test -c release` first. The script needs a recent CelesTrak CSV or the app’s compressed cache. SwiftPM may need to fetch the package dependency. The benchmark substitutes local data for map and traffic requests and uses disposable preferences. It creates a temporary build with an alternate entry point. The installed app, live settings and cache are left alone.

```sh
Scripts/benchmark.sh 60 3 > current.csv
SOURCE_ROOT=/path/to/other/checkout CATALOG=/path/to/active.csv Scripts/benchmark.sh 60 3 > comparison.csv
```

The arguments are seconds per sample and number of samples per phase. Use the same uncompressed CSV for both versions when comparing to a build predating compression. Keep the pointer still and use the same hardware, power mode, appearance and accessibility settings. For a live power comparison, use an otherwise idle machine and alternate a static wallpaper, the previous build and the current build at fixed brightness, with the same map, panel state, display count and foreground workload.
