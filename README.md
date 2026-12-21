# SkyAbove

SkyAbove is a free, native macOS live wallpaper that shows aircraft and near-Earth satellites behind your Finder icons. Watch them cross a regional map or appear as Christmas lights and stars. No account, API key or paid service is required.

> **For personal, non-commercial use only.** SkyAbove is decorative. Positions can be delayed, incomplete or inaccurate. Never rely on them for navigation, flight planning, airspace monitoring or safety decisions. See the [personal-use notice and data credits](NOTICE.md).

Flight reports come from [adsb.fi](https://adsb.fi/) and satellite elements from [CelesTrak](https://celestrak.org/). Apple Maps supplies map imagery, and [Natural Earth](https://www.naturalearthdata.com/) supplies the offline city list. Read [Data and privacy](#data-and-privacy) for details.

## Getting started

SkyAbove requires a Mac with Apple silicon running macOS 14 or later. [Build from source](#build-and-test) or, when available, download the signed `SkyAbove-<version>.zip` from [GitHub Releases](https://github.com/SteveGan/SkyAbove/releases). Unzip it and move SkyAbove.app to Applications.

Open SkyAbove.app and click the airplane in the menu bar to open the controls on the display under your pointer. If another window covers the controls, click the airplane to bring them forward. Click it again while the controls have focus to hide them. If macOS hides the menu bar item, open the app again from Finder.

The settings panel uses your Mac’s accent color. A margin around the rounded map preview keeps the window distinct from the desktop map. On macOS 26 and later, the preview controls and action buttons use Liquid Glass. On shorter displays you can scroll through the settings while the map preview and Save button stay in place.

The initial preview shows Seattle. Under **Map Center**, choose one of three options. Only the selected option shows its controls.

- **Use My Location** keeps the map centered on this Mac once you allow location access.
- **Use a Fixed Location** keeps the map centered on a city or coordinates. Type a city name and select a match, or enter decimal coordinates such as `35.68, 139.76`. City search works offline and shows results only after you type.
- **[Follow a Flight or Satellite](#follow)** keeps a moving object centered. Search for a target, click it in the settings preview or choose **Follow** on your Watchlist.

Click **Change…** to choose another fixed location or object. Click **Cancel** while searching to keep your previous selection.

The settings below apply to all three options.

1. **Style, Theme, Units and Range**
   - The **Style** menu defaults to **Satellite**. Use **Show city names** to turn its labels on or off. **Explore** shows roads and place names. Choose [**Christmas**](#christmas-wallpaper) to see lights and stars on an evergreen background.
   - The **Theme** menu controls the two maps and the settings window. Choose **Light**, **Dark** or **System**. **System** follows your Mac’s appearance by default. Dark mode dims the satellite image while keeping labels and icons at full brightness.
   - Choose **Metric** or **Imperial** from the **Units** menu for map range and aircraft details. Switching units keeps the same area in view.
   - Drag **Range** to set the longer dimension of the map from 180 to 1,000 km (about 112 to 621 mi). The number updates as you drag. Release the slider to load the new map.
2. **Flights, Satellites, Watchlist and Hover labels** control the two traffic layers, highlights and hover details independently.
3. **Manage Watchlist** opens your [list of flights and satellites to highlight](#watchlist).
4. **Launch at login** starts SkyAbove when you sign in. It’s off by default.

Click **Save** to close the panel. Changes are saved as you make them. Closing the panel leaves the wallpaper as you set it.

**Turn Off Wallpaper** restores your usual desktop on all displays. The preview stays the same size and keeps the last map without aircraft or satellites. SkyAbove stays in the menu bar. Click the airplane and choose **Turn On Wallpaper** to resume. SkyAbove remembers this setting across launches, including login. With the panel active, **⌘Q** turns off the wallpaper and **⌥⌘Q** quits SkyAbove.

Turning off the wallpaper cancels map requests and retries, stops location updates and stops both live feeds. You can still change the map, choose a city offline and select layers for next time. Turning off **Flights** or **Satellites** on every display stops that feed while the other layer keeps its schedule. The **Satellite** map is independent of the **Satellites** tracking switch.

## Christmas wallpaper

**Christmas** turns each flight into a red, gold or ivory bulb. The glass and brass socket stay visible while the light inside and the surrounding glow brighten and dim together. Each light has its own rhythm. Golden satellite stars rotate slowly, occasionally speeding up for one or two extra turns. Flecks of light drift apart and fade along their path. In Follow, the evergreen background scrolls seamlessly under the centered target. Reduce Motion holds the background, lights and stars steady between position updates.

Soft gold and green circles appear at random across the desktop, expand slightly in place and fade away over 6–15 seconds. They keep appearing offline and with both traffic feeds turned off.

Christmas uses the same center, range, projection, tracking and display layout as the maps. It hides city names and the blue location dot. Hover over a bulb for flight details or a star for the satellite’s name and ground track. Click either in the settings preview to follow it.

## Map backgrounds

Explore and Satellite use Apple Maps. When you change the center, range, style or display layout, the wallpaper and preview keep the last map visible. Quick changes dissolve directly into the new map. During longer waits the image softens behind frosted glass. The glass stays still while the map changes underneath, then fades away over 0.8 seconds. Switching Spaces and routine [Follow](#follow) updates keep a usable map sharp.

If loading fails while online, SkyAbove tries again after 2 seconds, then 5, then 10, then every 30 seconds. If the first retry also fails, **Retry** lets you skip the wait. The last image stays in place during retries. A display without a previous map shows the system wallpaper until its first image arrives. Near the poles, try a smaller range or a different center.

A **blue dot with a light gray edge** marks the center, whether you follow this Mac or choose a fixed location. While online, a blue halo expands and fades every 2.5 seconds. The halo stays steady when Reduce Motion is on.

When macOS reports a lost connection, the loaded map and dot stay visible. The halo, aircraft, satellites, hover labels and tracks disappear immediately. SkyAbove resumes your selected layers automatically once you reconnect and tracking is active.

Satellite and dark Explore maps show amber planes and turquoise satellites by default. Light Explore shows yellow planes and blue satellites with fine translucent black outlines. Satellite names and ground tracks use the satellite color. When icons overlap, highlighted objects draw above ordinary traffic. Within each group satellites appear above planes.

Each desktop, the live preview and exported maps draw every aircraft and satellite with a valid position in the visible area of an enabled layer. There’s no icon count limit, even in dense traffic. The panel counts eligible objects within the selected display’s geographic bounds. The small live preview crops that display’s map to fit its frame.

## Follow

Select **Follow a Flight or Satellite** under **Map Center**. An empty search shows the objects in view. Click a result or a marker in the settings preview to start following. Turn on the corresponding layer first.

- **Satellites** searches the shared near-Earth catalog by name or NORAD number. Try `ISS` or `25544`. SkyAbove calculates the selected position locally, even if the satellite is on the other side of the Earth.
- **Flights** shows matching loaded reports as you type. To look farther away, enter the full ICAO call sign, six-digit hexadecimal address or registration. Check the suggested identifier type, then click **Search worldwide** or press Return. Choose a result by its aircraft address if several share a call sign. Only current airborne positions qualify.
- In **All**, Return gives an exact satellite match priority. Use **Flights** if you meant an aircraft with the same identifier.

The selected object stays centered. Explore and Satellite highlight it with the blue location pulse. With Reduce Motion enabled, the pulse becomes a steady glow. In Christmas, selecting a visible bulb or star brings it to the center in one pan and leaves it unmarked. The wallpaper and preview move together. The location dot is hidden while following. Click **Change…** to pick another object. Closing the settings panel keeps the selected object centered.

After a short animation stall, the camera and surrounding traffic continue from their last visible positions and gradually catch up. If the selected object briefly disappears and returns nearby, the camera closes the gap while other traffic keeps moving. Reduce Motion skips these pans.

If the object disappears, its report expires, its layer is switched off or the Mac goes offline, the map holds its last position. Following resumes if the same identifier becomes available again. Click **Stop** to return to the previous location setting, or select another location.

Each independent display has its own selection. In **Span**, the target stays on the center display. Turning off the wallpaper or quitting clears the selections. Following leaves your [Watchlist](#watchlist) and saved location unchanged.

## Multiple displays

**Displays** appears below the preview when you extend your desktop across multiple screens. Mirrored screens share one map. Click a numbered screen in the diagram or choose its name from the menu.

- **Independent** opens with the screen under your pointer selected. Choose **Editing display** to change that screen’s location, **Range**, map style, **Show city names**, **Flights** or **Satellites**. Each display remembers its own settings.
- **Span** centers the region on the **Center display**. **Range** sets the distance along that screen’s longer edge. SkyAbove uses the physical dimensions of each panel to keep the map at the same scale across different resolutions and macOS scaling settings. Aircraft, satellites and ground tracks can cross from one screen to the next.

If the scale looks off, open **Display sizes → Calibrate…** in Span. Measure the visible width and height of each screen in millimeters, excluding the bezel. Enter the corrected dimensions and click **Apply**. **Use Automatic** restores the system dimensions for that display.

Switching modes preserves both sets of maps. All screens share the theme, units, hover labels, Watchlist entries and Watchlist switch. If the center display disconnects, SkyAbove temporarily uses the primary display and restores your choice when it reconnects. See [display layout](Documentation/Map.md#display-layout) for details.

## Software updates

SkyAbove uses [Sparkle](https://sparkle-project.org/) to check for updates in the background each time the app starts, including when **Launch at login** starts it. It continues to check about once a day while running. Checks are on by default. SkyAbove keeps your existing update preferences, including a choice to turn off automatic checks.

When a routine update is ready for review, the menu bar airplane shows a dot and an **Update to …** button appears beside **Save**. Click it to review the release notes and installation options. If the app is up to date or the feed is unavailable, the button stays hidden. Critical updates may open Sparkle’s alert directly.

Right-click the **SkyAbove** title in the map preview to see the installed version, check manually or change automatic checks and installation. Automatic installation is off by default.

The packaged app reads a signed feed from the latest stable [GitHub Release](https://github.com/SteveGan/SkyAbove/releases). The feed becomes available when the first release includes both `appcast.xml` and the signed app ZIP. Users of older builds without Sparkle need to install an update-enabled build once. Maintainers can follow the [release guide](Documentation/Releases.md) to prepare, upload and verify an update.

## Watchlist

Click **Manage Watchlist**. The **Aircraft** and **Satellites** tabs each have their own list and count under **Saved on this Mac**. Enter a call sign or satellite name, then click **Add** or press Return. You can add an entry before the object appears on the map.

The **Watchlist** switch is on by default. Turning it off hides Watchlist highlights and name labels on all displays. Ordinary traffic icons and hover details still work as usual. You can keep editing the list while it’s off. Turning it back on restores highlights according to each entry’s visibility setting.

- Click the **eye** to hide a rule’s highlight and name label. The ordinary traffic icon remains on the map. Click the crossed-out eye to restore the highlight. SkyAbove remembers this choice on this Mac.
- To delete a rule, click **Edit** above the list, then the red **−** beside the rule. Click **Done** to return to the eye buttons. Switching tabs also ends editing.

SkyAbove uses exact matching by default. Check **Regex** to enter a regular expression that also applies to new objects as they appear.

- **[Flights](Documentation/Flights.md#watchlist)** use the ICAO call sign shown on the map, such as `ASA123`. A new entry for `AS123` only matches `AS123`. With **Regex** on, `^ASA\d+$` matches transmitted call signs consisting of `ASA` followed by digits.
- **[Satellites](Documentation/Satellites.md#watchlist)** use the full name shown on hover, such as `ISS`. Exact matching ignores case and extra spaces. With **Regex** on, `^STARLINK-` matches every satellite whose display name begins with `STARLINK-`.

Patterns ignore case and can match part of a value. Use `^` for the start and `$` for the end. SkyAbove flags invalid patterns and disables **Add** until you correct them. To keep the desktop responsive, SkyAbove stops unusually slow matches at the first regex progress check after 1 ms per field.

SkyAbove saves each rule once. If several rules match the same object, it keeps one highlight as long as at least one matching rule is visible.

On **Christmas**, a thin ring marks each Watchlist match. Its name appears only on hover. Following a target hides its ring and leaves the others visible.

On **Explore** and **Satellite**, each highlighted aircraft or satellite appears as a contrasting symbol on a disc in its usual color. A light gray rim stays fixed while a translucent halo expands and fades in sync with the blue location dot every 2.5 seconds. Reduce Motion keeps the halo still.

On desktop maps, a rounded label shows the satellite name or the aircraft’s call sign. An exact match takes priority over a pattern and shows the saved call sign. The label’s background matches the disc and its text matches the symbol. Hovering temporarily replaces the label with the usual flight card or satellite name.

Satellite [ground tracks](Documentation/Satellites.md#hover-track) appear only on hover, including for satellites on your Watchlist. Turning off **Hover labels** hides tracks and keeps Watchlist names visible on maps. The preview shows icons only.

Watchlist highlights follow the usual fades, feed coverage, connectivity and layer switches. Saving and highlighting entries makes no extra network requests.

Click **Follow** beside an entry to locate it, even if highlights are hidden. An exact entry with one match starts following immediately. Multiple matches and regular expressions open a list of specific targets. Aircraft patterns search only loaded flights. Exact aircraft queries use adsb.fi, and satellite rules search the shared catalog.

## Hover labels

**Hover labels** is on by default and uses your previous **Call signs** preference. Rest the pointer over an icon on the desktop for 300 milliseconds. A quick pass or an icon crossing under a stationary pointer won’t reveal a label. The small preview stays icon-only.

- **Aircraft** show a two-line card with the call sign, aircraft type when available, barometric altitude and ground speed. Metric uses meters and km/h. Imperial uses feet and mph. The card starts fading as soon as the pointer or plane moves away.
- **Satellites** show their name and [ground track](Documentation/Satellites.md#hover-track). A solid line traces the path from the map edge to the satellite. A dashed line shows its predicted path to the other edge. Keep the pointer on the icon or either line to hold the hover details open. They fade out one second after you leave both.

Aircraft cards and satellite names appear above all traffic icons. If there’s no clear space for a satellite name, a shaded background keeps it readable. Satellite tracks stay behind the icons.

Fades take 200 milliseconds in either direction. Move back before a label disappears to keep reading without another wait. Resting on another icon switches to its details after the same 300 milliseconds.

The two map styles use three [aircraft silhouettes](Documentation/Flights.md#aircraft-silhouettes). Large planes have swept wings, small planes have straight wings and a propeller, and helicopters have a long tail and a spinning main rotor. The blades keep turning while a helicopter hovers and stop when Reduce Motion is on. Unidentified aircraft keep the original swept-wing icon.

You can also tell [satellites](Documentation/Satellites.md#satellite-icons) apart by shape. The International Space Station has four pairs of solar panels. The compact Starlink icon shows two slim solar wings at an angle. Other satellites keep the dish and two side panels. All three icons share the same satellite color and hover area.

## Data and privacy

| Layer | Source | Updates and limitations |
| --- | --- | --- |
| Explore, Satellite | [Apple Maps via MapKit](https://developer.apple.com/documentation/mapkit/mkmapsnapshotter) | Apple Maps receives each display’s region, including a margin for movement while following an object. SkyAbove keeps the current image in memory and can retain the previous location for the return trip. MapKit manages its own cache. |
| Christmas | Local drawing | SkyAbove draws the artwork on this Mac. The traffic feeds below are shared with the maps. |
| City search and satellite labels | [Natural Earth](https://www.naturalearthdata.com/about/terms-of-use/) | Search runs locally using 7,342 bundled places. The list may omit small towns. |
| Aircraft | [adsb.fi](https://adsb.fi/) | Reports normally refresh every 15 seconds. Between observations, SkyAbove estimates positions from ground speed and track. Reports expire after 60 seconds. Coverage varies by region and can fall short of the edges of wide maps. |
| Satellites | [CelesTrak](https://celestrak.org/) | SkyAbove calculates ground positions using near-Earth SGP4. The active catalog is cached for six hours. Records expire 72 hours from their reference epochs. Objects can be over the mapped area even when they are invisible from the ground. |
| Software updates | GitHub Releases via Sparkle | GitHub receives update requests including the app version and connecting IP address. These requests are independent of wallpaper tracking and do not include your map location or Watchlist. |

The [adsb.fi API terms](https://github.com/adsbfi/opendata/blob/main/README.md) restrict the feed to personal, non-commercial use. Use this wallpaper for enjoyment only. It is unsuitable for navigation, airspace monitoring or safety decisions.

Apple Maps receives regions for displays using Explore or Satellite, including the initial Seattle preview. Christmas skips Apple Maps requests. With **Flights** on, SkyAbove sends **latitude and longitude rounded to whole degrees** and a search radius to adsb.fi for each active flight region. A single spanning map can use several regions. A worldwide aircraft search sends the selected identifier to adsb.fi. Following an exact aircraft Watchlist entry sends its call sign. If a followed aircraft disappears from regional reports, SkyAbove can query its address to recover the track. CelesTrak gets a worldwide catalog request without coordinates. Providers can see the connecting IP address.

SkyAbove requests this Mac’s location only after you opt in. With permission, it immediately uses the newest valid location from macOS or memory if it’s less than ten minutes old. It also requests a single update with a target accuracy of 100 meters. After that request finishes, tracking uses kilometer-level accuracy and asks for updates after roughly five kilometers of movement once a location is available.

If SkyAbove is still waiting after ten seconds, it shows guidance and keeps looking in the background. You can retry or switch to **Use a Fixed Location**. SkyAbove keeps automatic locations in memory only. The fixed center, display choices and preference for using this Mac’s location are saved locally. If access is revoked, SkyAbove returns to the fixed center. A temporary loss of signal preserves the last fix. To change access, open **System Settings → Privacy & Security → Location Services**. No analytics or advertising SDKs are included.

## How it works

An AppKit desktop window on each screen sits one level above the system wallpaper and below Finder. It ignores clicks and joins all Spaces. SkyAbove leaves the macOS wallpaper setting intact. The lock screen and login screen continue to use the system appearance.

With hover labels enabled and traffic in view, SkyAbove listens for mouse movement and dragging through AppKit, including movement outside its own windows. It uses the pointer position locally to check moving icons and the open satellite track. During motion or an active hover it samples at 40 ms intervals or sooner for a pending deadline. It stops polling once the pointer and hover are idle. A window-level check keeps labels from opening beneath other apps. Hovering sends no pointer data and makes no network requests.

macOS can show a still image of the wallpaper while switching Spaces, entering or leaving Mission Control, or showing the desktop. If you hold a swipe between Spaces, SkyAbove keeps the last positions while it detects the gesture. Finishing the swipe or sliding back resumes motion from those positions. Aircraft, satellites and the follow camera gradually catch up together. A ten-second hold takes about thirty seconds to catch up. Tracking and report expiry continue.

[Transition detection](Documentation/Performance.md#desktop-motion) checks window numbers, layers, bounds and owning processes locally while traffic is moving. It does not capture screen images or read window titles. Time spent in a detected swipe does not count toward the normal coverage timer.

After five continuous seconds of complete coverage, SkyAbove checks the display again before removing live animations. The map stays in memory. Once all displays have paused and the settings panel is hidden, flight polling, satellite searches, traffic updates and pointer tracking pause too.

When you wake or unlock your Mac, switch Spaces, leave full screen or uncover the desktop, SkyAbove reuses a valid map and retries a missing one without waiting for the next timer. If you’re offline, it waits for the connection to return. SkyAbove remembers the object you’re following. A wallpaper you turned off stays off.

When a paused desktop returns, SkyAbove places still-valid reports at current positions and fades the group in over 0.2 seconds while it moves. Expired aircraft wait for a fresh report. A visible settings panel can still show the live preview while the selected display is covered.

The traffic layer uses Core Animation to move individual icons between one-second samples. On a fixed map, aircraft movements overlap by a quarter second to absorb small timing delays. While following an object, the camera and all traffic share the same animation interval.

On the desktop and in the preview, aircraft and satellites fly past the edge without fading. The edge clips each icon as it crosses. Icons still fade in over 0.4 seconds and fade out when a report disappears inside the map. If an object returns during a fade, it resumes from its current opacity.

SkyAbove uses the same animation and hover timing with Low Power Mode on or off. With Reduce Motion enabled, SkyAbove updates positions in three-second steps, skips fades and keeps halos and rotors still. The one-second hover delay before hiding satellite details still applies.

SkyAbove suspends tracking during sleep, display sleep and inactive user sessions. See the [basemap](Documentation/Map.md), [flight feed](Documentation/Flights.md) and [satellite calculations](Documentation/Satellites.md) for technical details.

## Build and test

Use the Swift 6.4 toolchain from Xcode 27.3 or a compatible newer release. Swift Package Manager downloads Sparkle 2.11.0 on the first build. The city list and icons are in the repository. You can open Package.swift in Xcode.

Run `swift Scripts/make-icon.swift` to regenerate the blue app icon and the menu bar outline from the same upright airplane path.

```sh
swift test
swift test -c release
Scripts/build-app.sh
open build/SkyAbove.app
```

The script builds SkyAbove and packages Sparkle for Apple silicon (arm64) only. Its default ad hoc signature works for local development. To use a consistent signing identity for macOS permissions, quit the app first and run the following with an existing Apple Development identity. This replaces the same bundle in your personal Applications folder.

```sh
APP_OUTPUT_DIR="$HOME/Applications" CODE_SIGN_IDENTITY="Apple Development" Scripts/build-app.sh
open "$HOME/Applications/SkyAbove.app"
```

Keep the signed app in a local Applications directory. File synchronization services can add Finder metadata to a bundle and interfere with signature verification. These are local builds without Developer ID notarization. Use the packaged app for Location Services, login integration and updates. The bare SwiftPM executable and snapshot mode skip the updater. See [release preparation and local update testing](Documentation/Releases.md).

The automated tests run offline. The `--snapshot` command exports a PNG using Satellite by default. Pass `--explore` for the street map or `--christmas` for bulbs and stars. The optional positional arguments after the output path are latitude, longitude, range in kilometers and palette. The default center is Seattle. Snapshots follow the Mac’s appearance and leave location permission and saved settings untouched.

```sh
build/SkyAbove.app/Contents/MacOS/SkyAbove --snapshot /tmp/Seattle.png 47.6062 -122.3321 640 Pacific
build/SkyAbove.app/Contents/MacOS/SkyAbove --snapshot /tmp/Explore.png --explore --map-only
build/SkyAbove.app/Contents/MacOS/SkyAbove --snapshot /tmp/Christmas.png --christmas
```

The first two examples request an Apple map. The Christmas example exports the artwork without captions. Use `--map-only` to skip both live feeds. With `--christmas --map-only`, only the evergreen background remains. Only use coordinates you intend to query. SkyAbove reads the existing `~/Library/Caches/SkyAbove/active.csv` until a successful refresh replaces it with `active.csv.lz4`.

See [Resource use and benchmarking](Documentation/Performance.md) for the Release comparison and instructions to repeat it with `Scripts/benchmark.sh`.
