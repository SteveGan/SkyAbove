# Maps and city names

The **Style** picker offers **Explore**, **Satellite** and **Christmas**. New installations start on Satellite. A saved road traffic map changes to Explore. Other discontinued styles revert to Satellite on each affected display or spanning layout. The fixed center, location preference, range, colors and tracking switches carry over.

The **Range** slider covers 180 to 1,000 km along the longer dimension of the display. SkyAbove stores whole kilometers and applies the new range when you release the slider. **Units** defaults to **Metric**. **Imperial** displays the same range in rounded miles (112 to 621 mi). Changing units updates the range readout and [aircraft details](Flights.md#desktop-hover-details) without reloading the map or restarting tracking.

## Christmas wallpaper

Christmas uses the same Mercator projection as the maps and skips MapKit snapshots. Each display generates a background locally and reuses it at the same size and scale, even when the range or location changes. The preview shares the desktop background. There is no center dot, city label or map attribution. Live traffic still requires the usual feeds. Offline, only the background remains.

Soft gold and green lights appear between the branches and the traffic. Each light stays at one screen position as it brightens, grows slightly and fades over 6–15 seconds. In Follow, the branches scroll beneath them. The preview shows the same lights as the selected desktop. Reduce Motion and still exports use a fixed arrangement.

The light inside each aircraft bulb and its halo brighten and dim together on an independent 3–7 second cycle. The glass, reflections and brass socket stay in place in front of the light. Each satellite is a golden star that rotates slowly in one direction. After 9–24 seconds of steady rotation it smoothly speeds up for one or two extra turns, then settles back to its usual speed. Flecks of light spread and fade where the star passed. A fresh view or a still export uses the recent heading to estimate the start of the trail. Subsequent flecks use the interpolated path, so a turn leaves the previous leg visible until it fades.

In Follow, the Christmas background scrolls with the camera. The desktop and preview repeat the same seamless image, moving the tiles together without redrawing the branches. Reduce Motion stops the scrolling, spins and light changes and updates positions in steps.

Animation timing and bulb colors stay consistent across displays. A fine ring marks each visible Watchlist entry. Follow hides the selected target’s ring on the desktop and in the preview. Other Watchlist rings stay visible. Hover over a satellite in any style to see its name and calculated ground track.

## Display layout

In **Independent**, SkyAbove saves the location, range, map style, Satellite city labels and traffic switches for each display. Displays following this Mac share the same location updates. Choosing a fixed city on one leaves the others alone. SkyAbove uses the display UUID when available so rearranging screens preserves their settings.

The first time you choose **Span**, SkyAbove starts with the selected display’s map and saves subsequent edits separately. The **Center display** sets the center and scale for the entire desktop. On map styles, only that display shows the blue dot and halo. Adding a screen extends the map at the same scale. If the center display disconnects, the primary display takes its place until the saved display returns or you choose another.

SkyAbove uses the arrangement in **System Settings → Displays** to identify neighboring edges, including vertical offsets and portrait layouts. Span converts each panel to its visible width and height in millimeters. Screens with aligned edges stay aligned. For staggered screens, SkyAbove matches the midpoint of the overlapping edge in the macOS arrangement. It assumes touching panels and leaves out the bezels. The **Displays** controls are hidden with a single desktop, including mirrored setups.

Span uses the [dimensions reported by macOS](https://developer.apple.com/documentation/coregraphics/cgdisplayscreensize(_:)). Some displays report an estimate. If dimensions are unavailable, SkyAbove estimates them from another screen or uses the desktop layout when all sizes are missing. For more precise results, open **Display sizes → Calibrate…** and enter the visible width and height in millimeters in the current orientation. Click **Apply** to update all screens together. Each display remembers its own measurements across reconnects and swaps the axes when rotated. **Use Automatic** followed by **Apply** clears that display’s correction.

The same projected distance occupies the same physical length on every calibrated screen. As on a single Mercator map, the ground distance corresponding to that length varies with latitude. **Range** refers to the center latitude.

SkyAbove chooses a shared MapKit zoom that covers the resolution required by both axes of every display. Each screen uses its own Retina scale. This keeps the map sharp on a dense laptop screen beside a larger monitor. A higher resolution request leaves the geographic bounds unchanged. See [multiple displays](Performance.md#multiple-displays) for image sizing and caching.

## Following a flight or satellite

Click a visible marker in the settings preview or select **Follow a Flight or Satellite** under **Map Center**. With no query the list shows objects in view. To follow an object outside the current map, search for a [flight](Flights.md#worldwide-follow-search) or [satellite](Satellites.md#follow-search), or choose an entry from your Watchlist. Every method identifies the target by aircraft address or NORAD number. SkyAbove checks position freshness and map coverage before changing the camera. The wallpaper stays click-through. Each display profile holds its selection in memory while SkyAbove is running. **Span** shares one selection and keeps the target in the center of the anchor display.

The selected aircraft stays centered even when another flight has the same call sign. On map styles, the blue location dot disappears while following. Its outward pulse highlights the selected icon and temporarily replaces any [Watchlist](Flights.md#watchlist) pulse. Reduce Motion keeps the glow steady and steps the map and icons together.

The map and icons share the same animation clock. After a short stall (less than eight seconds between draws), both resume from the last displayed positions and catch up together. Report expiry still uses real time. A revised flight report gradually corrects the map center and the surrounding aircraft. Headings and speed corrections use motion over the ground.

In Christmas, selecting another visible object pans the existing scene to the new target. A report arriving during the move continues from the current frame. Explore and Satellite can require a replacement snapshot when you select a different target. Changing the range resets the icons to the new scale.

When the same target returns within 20 seconds and the old center is still inside the new view, the camera closes the offset over several updates. Other traffic keeps advancing during this correction. Long absences and distant targets use the current position immediately. Reduce Motion skips the catch-up animation.

For Explore and Satellite, SkyAbove requests extra map area around each display. Core Animation moves the image and city labels under the traffic without calling MapKit for every sample. A new request starts as the available margin shrinks. During a refresh the current image stays visible. If the next image is late, traffic over an uncovered region waits for a matching image. Click **Stop** to return to the saved location. Choosing **Use My Location** or **Use a Fixed Location** also stops following the object. If a recent image matches that location, SkyAbove can restore it immediately.

Aircraft polls and satellite catalog scans read the latest visible region at their normal intervals. After a long pause, SkyAbove can recover a satellite from the catalog or look up a missing aircraft by its address. Missing or expired positions, a disabled layer or a network disconnect leave the map at its last position until the same object returns or you change the selection. SkyAbove keeps the saved city or Mac location setting throughout.

## Apple Maps

On screens using Explore or Satellite, SkyAbove uses [MKMapSnapshotter](https://developer.apple.com/documentation/mapkit/mkmapsnapshotter) to render a flat map for each display. [Apple Maps](https://www.apple.com/legal/privacy/data/en/apple-maps/) receives each display’s region even when both tracking layers are disabled. The settings preview shares the selected display’s image and links to **Apple Maps · Legal**. City search works locally. Selecting a result requests a map and can trigger separate [aircraft](Flights.md) requests.

**Turn Off Wallpaper** closes the desktop windows and cancels pending snapshots, retries and location updates. The panel keeps the same preview size and retains the selected display’s map in memory. Aircraft, satellites and the animated halo disappear. No setting, display change, network event or wake event restarts requests while the wallpaper is off.

**Turn On Wallpaper** reuses the saved map immediately, even offline, when the area, display size and scale still match. Changing the display, mode, center or range while the wallpaper is **off** discards the previous preview. Quitting the app releases the preview. Launching with the wallpaper off does not download a map.

- **Explore** uses the [standard map](https://developer.apple.com/documentation/mapkit/mkstandardmapconfiguration) with points of interest hidden. MapKit chooses road and place names.
- **Satellite** uses [satellite imagery](https://developer.apple.com/documentation/mapkit/mkimagerymapconfiguration). Only this style offers **Show city names**, which adds labels from the bundled city list. SkyAbove remembers both styles’ switches independently.

**Theme** controls the settings window, preview and wallpaper. Choose **Light** or **Dark** for a fixed appearance. The default, **System**, follows the Mac’s appearance even when the controls are closed. SkyAbove remembers the selection across launches.

In dark mode, SkyAbove adds a navy overlay at 20% opacity to the Satellite photo. City names, the center dot and live traffic stay above the overlay. Switching themes or toggling **Show city names** reuses the cached photo, including offline. Explore requests a matching Apple Maps snapshot for each display when the resolved appearance changes. If the Mac is asleep or offline, SkyAbove waits until it’s awake and connected.

Satellite uses the same overlay colors day and night as dark Explore. Light Explore draws yellow aircraft (`#FFD43B`) and blue satellites (`#345E9D`). At 30% outline strength, the black edge extends about 0.52 points beyond the aircraft fill and 0.47 points beyond the satellite fill. Both use about 55% opacity. The desktop and settings preview share the same sprites. Satellite tracks use the same blue with a thin black edge. A soft white halo separates blue satellite names from the map. The aircraft hover card uses a dark title on white.

## Loading and display

SkyAbove checks three locations on each returned snapshot against its Mercator projection. In **Span**, each screen shows a section of the same projection. Aircraft, satellites and ground tracks use the same physical coordinates as the map. Each window clips them to its bounds. MapKit places Explore labels separately for each snapshot, so names near a seam can repeat or be clipped. Views that cross the date line use the nearest copy of each marker. Each display’s farthest geographic corner determines its search radius for tracking.

Each display retries a failed request, an eight-second timeout or a mismatched image independently. While awake and online, SkyAbove waits 2 seconds after the first failure, then 5, 10 and finally 30 seconds between attempts. The first retry is silent. If that also fails, the settings panel shows **Retry** to request missing maps immediately. A successful load resets the delay. Sleep, loss of connectivity and turning off the wallpaper cancel pending retries.

On wake, unlock and Space changes, SkyAbove rechecks desktop visibility. Revealing a desktop or reopening its preview retries a failed map immediately, even during the five-second cover grace period. A running request can finish and a valid map stays in place. When following an object, SkyAbove resamples available positions before retrying a revealed map.

When the location, range or display layout changes, each screen keeps its last map. Aircraft, satellites and hover targets retire from the old region. They return on the matching map. The preview holds the last image you saw until the selected display is ready. A failed style change can restore the clear map for the same area. If the area changed, the old image stays frosted during retries.

Fast loads dissolve directly into the new map over 0.8 seconds. After a 0.2-second wait, the old map softens over 0.55 seconds. The glass takes its brightness from that image and stays still while the new map is placed underneath. Once the image is ready and the glass fully covers it, SkyAbove holds the glass for 0.1 seconds and fades it away over 0.8 seconds. Repeated location and range changes reuse the glass. Reduce Motion skips the fades. Follow mode keeps moving over the current image while it covers the viewport.

Switching Spaces keeps the same windows. During a display reconfiguration, unchanged screens keep their windows and requests. A replacement window for the same display crops its last image to fill the new size and continues any fade already in progress. A screen without a previous image shows the system wallpaper until its first map is ready. If an online request fails before that first image, a transparent window detects the next reveal. Tracking waits for at least one usable map.

If the viewport extends outside MapKit’s latitude limits, SkyAbove asks for another location or a smaller range. It skips map requests and retries for that unsupported view.

## Location and connection

On Explore and Satellite, the desktop and live preview share a 16-point blue center dot with a 2-point light gray border. Core Animation expands and fades the blue halo behind the dot over 2.5 seconds, even when both traffic layers are switched off. Reduce Motion keeps the online halo still. Static PNG exports show the dot alone.

SkyAbove uses the Mac’s default network path from `NWPathMonitor`. This adds no connectivity requests. A local network can still report an available path during an upstream outage or behind a captive portal. An individual provider failure leaves the other layers available.

When the path becomes unavailable, SkyAbove keeps the displayed map, removes the halo and all traffic immediately, and stops polling. The app leaves layer preferences and the satellite catalog intact. Once the path returns and tracking is active, it retries missing maps, fetches new flight reports and recalculates satellite positions for enabled layers.

## City data

[Public domain](https://www.naturalearthdata.com/about/terms-of-use/) populated places from [Natural Earth](https://www.naturalearthdata.com/downloads/10m-cultural-vectors/) supply 7,342 names, administrative areas, countries, coordinates and population estimates. The app uses the same list for search, a nearby place name for location fixes and label priority on Satellite. It stores the list in descending population order in `Sources/SkyAbove/Resources/cities.bin`.

The city list ships with the project. To regenerate it on a Mac with Python 3.10 and curl, run the following from the repository root.

```sh
work="$(mktemp -d)"
python3 -m venv "$work/venv"
"$work/venv/bin/python" -m pip install pyshp==3.2.0
"$work/venv/bin/python" Scripts/prepare-map.py "$work/downloads"
swift test --filter MapDataTests
```

The script verifies the archive’s SHA-256 before reading it. To compare generated data without overwriting the bundled resource, pass `--output "$work/cities.bin"`. The app has no Python dependency.
