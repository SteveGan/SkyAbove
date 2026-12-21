# Satellite positions

SkyAbove displays the point on Earth under each tracked satellite. It calculates these coordinates from the Mac’s clock and recent orbital elements. A marker does not indicate that an object is visible to the naked eye or that the app receives telemetry. Maneuvers, atmospheric drag, clock error and aging orbital elements all affect predictions.

## Data and privacy

The catalog and the [sample orbital elements used in tests](../Tests/SkyAboveTests/SatelliteTests.swift) come from U.S. Space Command (USSPACECOM) via [Space-Track.org](https://www.space-track.org/documentation) and [CelesTrak](https://celestrak.org/). SkyAbove calculates the displayed positions locally. See the [personal-use notice and data credits](../NOTICE.md).

While the wallpaper and **Satellites** are both on, the app can download the [CelesTrak active satellite catalog](https://celestrak.org/NORAD/elements/gp.php?GROUP=active&FORMAT=csv). The request includes no coordinates, account or API key. CelesTrak receives a standard network request, including the IP address and the app’s user agent. See [CelesTrak GP formats](https://celestrak.org/NORAD/documentation/gp-data-formats.php) and the [usage policy](https://celestrak.org/usage-policy.php).

All displays share one catalog. Turning off **Satellites** on every display or turning off the wallpaper stops local orbit updates and cancels the catalog request when its last caller leaves. A cancelled download cannot populate the cache or block the next refresh. Changing **Flights** leaves the satellite schedule intact.

The service requests a compressed CSV, coalesces concurrent callers, and reuses a successful download for six hours across launches. SkyAbove saves the catalog with lossless Apple LZ4 compression at `~/Library/Caches/SkyAbove/active.csv.lz4` and can still read the previous `active.csv` until the next successful refresh replaces it. HTTP errors and invalid server responses pause further requests for the session. If a refresh fails while online, the app can continue propagating from a previously saved catalog. When the Mac [loses its connection](Map.md#location-and-connection), SkyAbove hides satellites even if the catalog is current. Each object expires 72 hours from its own reference epoch, regardless of the file’s age.

## Follow search

[Follow](../README.md#follow) searches the current catalog on this Mac by name or NORAD number, independently of the map range. Search text stays on the Mac. The shared catalog can refresh if needed. A failed refresh reuses its fallback catalog or error for 30 seconds during typing. The app calculates the selected satellite’s position before switching maps and keeps its NORAD number in subsequent regional scans.

Choosing **Follow** on a Watchlist entry matches the name or pattern against the same catalog. Multiple matches and patterns let you select the individual orbit by number. Hiding a highlight leaves this action available.

## Calculation

The implementation uses the near-Earth branch of SGP4, with WGS-72 gravity constants and the B* drag term. See [Spacetrack Report 3, section 6](https://celestrak.org/NORAD/documentation/spacetrk.pdf) and [Vallado et al., Revisiting Spacetrack Report 3](https://celestrak.org/publications/AIAA/2006-6753/). Deep-space orbits with a period of 225 minutes or longer and objects with an initial perigee at or below 80 km are excluded. The ground track uses Greenwich mean sidereal time, approximating UT1 with UTC, and a WGS-84 ellipsoid. The app does not apply polar motion corrections.

Every ten seconds SkyAbove searches the catalog at one sample time for all active displays with **Satellites** enabled. Each search extends 150 km beyond that display’s farthest map corner. Displays with the same center share the largest radius. SkyAbove combines overlapping results by NORAD number.

SkyAbove first checks whether each orbital plane can pass through a search region at the sample time. The check allows an extra 0.01 radians for short-period changes to the plane and the conversion to geodetic latitude. If the bound cannot be guaranteed, the orbit proceeds to the full calculation.

SkyAbove runs SGP4 and checks latitude and great-circle distance against the original search radius for the remaining candidates. Between searches, the renderer calculates positions only for nearby objects. The ISS and Tiangong each use a single marker for the station.

## Satellite icons

The desktop, preview and exported maps use the same three silhouettes. NORAD ID `25544` selects the ISS with a central truss and four pairs of solar panels. Catalog names beginning with `STARLINK-`, including those ending in `[DTC]`, share one compact icon showing a flat body and two segmented solar wings at an angle. All other satellites use the standard dish icon. The icons, labels and tracks share the satellite color for the current map and palette.

All satellite icons have the same circular hover area on the desktop. Its radius is 14 points from the moving center, independent of the size or orientation of the artwork.

## Watchlist

Choose **Manage Watchlist → Satellites**, enter the full name shown on hover, such as `ISS`, and press Return or click **Add**. Exact matching ignores case and extra spaces. Check **Regex** to match part or all of the current display name, ignoring case. For example, `^STARLINK-` matches names beginning with `STARLINK-`.

Both modes match only the display name. SkyAbove uses NORAD numbers internally to distinguish orbits. If several satellites share a name, one saved rule highlights each of them separately. A satellite that matches several rules still appears only once.

Older Watchlist entries keep their saved names. If an entry contains only a catalog number, SkyAbove converts it to a name the next time the catalog provides one. After a satellite changes names, an exact rule continues to match the saved name.

With **Watchlist** on, the desktop and preview show highlighted satellites on a [colored disc with a pulsing halo](../README.md#watchlist). The symbol is white on the blue disc in light Explore and dark on lighter discs. On the desktop, each highlighted satellite shows its name for the entire pass, even with **Hover labels** off. The preview shows icons only.

Hovering over a highlighted satellite reveals its ground track and temporarily replaces the rounded name badge with the hover label. The badge returns when the label and track disappear.

## Hover track

With **Hover labels** enabled, rest the pointer on any satellite for 300 ms. Its name and path fade in together. They stay visible while the pointer is on the icon or within six points of the path, including the gaps between dashes. You can leave the pointer still as the satellite passes. A crossing icon won’t interrupt the open track.

After the pointer leaves both the icon and the path, the name and path stay visible for one second, then fade out together. Each fade takes 200 ms. Returning to either during the hold or fade restores the display immediately. Resting on another icon away from the open track switches the details to that icon.

The dashes ahead stay fixed on the map. As the satellite passes, the gaps fill in to form a solid line behind the icon. Both sections are estimates from the same local orbital elements. In [Span](Map.md#display-layout), a track can continue across display edges.

SkyAbove samples the pass in both time directions at one-second intervals relative to the orbital epoch. It draws the path back from the predicted exit at the map edge, or from the last valid position if the orbital elements expire first. This keeps the first dash anchored while the dividing point follows the icon. SkyAbove calculates tracks locally only for satellites with an open or fading hover label.

## Verification

Run `swift test --filter Satellite` for offline checks of reference positions, filtering, expiry, cache reuse, simultaneous requests, HTTP failures, track projection and label timing.

With the 2026-12-17 16:07:44 UTC catalog sample (16,157 retained objects), the orbital-plane check reduced median CPU time per catalog search from 12.27 ms to 2.18 ms. This local benchmark used five runs per build with Swift 6.4.4 and whole-module optimization, each running 360 searches at ten-second intervals of simulated time over Seattle with a 525 km search radius. The ordered NORAD IDs matched the previous full scan for every sample and for 900 additional searches across five locations and a six-day window. These timings cover only the catalog search. Power consumption and display rendering were outside the benchmark.

An independent comparison used the [Python sgp4 package](https://pypi.org/project/sgp4/) version 2.27 for validation only. For the 2026-12-17 10:07:32 UTC CelesTrak sample, 16,158 retained objects were propagated to the same instant using Python’s WGS-72 model. The reference projection used the same UTC approximation and a ten-step WGS-84 latitude iteration. The largest ground-coordinate difference from the Swift implementation was under one millimeter. This measures agreement between implementations. Real prediction errors can be much larger. Four fixtures, including a high-drag orbit and a six-digit catalog number, remain in the offline tests with a one-meter tolerance.
