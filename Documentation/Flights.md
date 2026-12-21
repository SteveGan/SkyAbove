# Aircraft on SkyAbove

Live aircraft reports come from [adsb.fi](https://adsb.fi/). Their [open data terms](https://github.com/adsbfi/opendata/blob/main/README.md) allow personal, non-commercial use and require credit with a link to their homepage. The public point query needs no account or API key. SkyAbove ships no aircraft reports.

## Location and network use

For each regional query, SkyAbove rounds both latitude and longitude to whole degrees before making a request to `opendata.adsb.fi` over HTTPS. The service can see the requested region, search radius, and connecting IP address. The app uses an ephemeral network session. The search radius includes room for the rounding error and aircraft movement, up to the API limit of 250 nautical miles (463 km) from the rounded center. A wide map can extend beyond that area.

Each active display with **Flights** enabled contributes a search region, including each section of a [spanning map](Map.md#display-layout). Regions with the same rounded center share one request at the largest required radius. For overlapping results, SkyAbove keeps the newest observation for each aircraft address.

The usual refresh interval is 15 seconds per region. SkyAbove keeps parsed reports in memory and disables the URL response cache. Restarting tracking can reuse an unexpired result for the same rounded center and radius without changing its next refresh time. Observations expire after 60 seconds.

When the camera follows a moving object, a fresh query can leave aircraft outside its search circle while they are still on screen. Follow keeps projecting those aircraft from their last valid reports until they leave the view, receive a newer report or reach the original 60-second expiry. This uses no additional requests. Newly discovered aircraft fade in when their first report arrives.

SkyAbove spaces regional requests and individual aircraft lookups by at least 1.1 seconds. If one region fails, successful results remain available. Server retry delays apply across all regions, with a minimum wait of five minutes after an HTTP 4xx error.

Turning off **Flights** on every display or turning off the wallpaper cancels pending requests and stops polling. Changing **Satellites** leaves the flight schedule intact.

## Worldwide Follow search

Typing filters loaded reports locally. When you submit a worldwide search, SkyAbove sends the selected identifier to the [adsb.fi lookup service](https://github.com/adsbfi/opendata/blob/main/README.md). It queries one of `v2/callsign`, `v2/hex` or `v2/registration`. Searches share the regional feed’s request spacing, cache lifetime and server cooldowns. Empty results can mean that the aircraft is on the ground, outside receiver coverage or missing required position data.

Selecting a match seeds the camera with its most recent observation and moves the regional query to the new map. If a later region omits the aircraft, SkyAbove requests its address and keeps the last usable position report for up to 60 seconds from observation. After expiry the camera holds until the same address returns.

## Aircraft silhouettes

The desktop and preview use swept wings for large aircraft, shorter straight wings and a propeller for small aircraft, and a rotor and tail boom for helicopters. These are broad visual classes. The symbols do not represent an aircraft's exact dimensions or engine type.

Each helicopter has a separate four-blade rotor. Core Animation turns it once every 0.9 seconds, even when the helicopter holds position. The fuselage follows the reported track, and position updates leave the rotation uninterrupted. The speed is illustrative. The blades stay still in snapshots and when Reduce Motion is on.

SkyAbove checks the report's [ICAO type code](https://www.adsbexchange.com/version-2-api/) (`t`) against a local list of common models first. This lets it recognize a Bell 407 even when the transmitter reports a light airplane. For unfamiliar or missing codes it uses the [ADS-B emitter category](https://support.adsbexchange.com/hc/en-us/articles/44705224053517-Emitter-Category-ADS-B-DO-260B-2-2-3-2-5-2).

| Category | Symbol |
| --- | --- |
| A1, A2 | Small airplane |
| A3, A4, A5 | Large airplane |
| A7 | Helicopter, including other rotorcraft |
| Other or missing | Original swept-wing symbol |

Missing or malformed classification fields do not hide a usable track. A later identification updates the symbol in place. No extra network requests are needed.

## Watchlist

Choose **Manage Watchlist → Aircraft**, enter the ICAO call sign shown on the map and press Return or click **Add**. The Watchlist matches the call sign even if the airline changes aircraft. Aircraft without a call sign cannot match a rule, even when their address appears on the map.

Exact matching keeps the airline prefix as entered. For example, enter `ASA123` to highlight that call sign. Entering the ticket number `AS123` creates a separate entry. Matching ignores case, spaces and hyphens. For known three-letter airline codes followed by digits, it also ignores leading zeros, so `ASA123` matches `ASA0123`.

On upgrade, SkyAbove converts previously saved exact ticket numbers to the call signs they tracked. For example, a saved `AS123` becomes `ASA123`. This one-time change leaves flight regular expressions intact.

Check **Regex** to match part or all of the transmitted call sign, ignoring case. Patterns use the actual airline code and preserve leading zeros. For example, `^UAL\d+$` matches both `UAL123` and `UAL0123`. The pattern `^UA\d+$` matches neither. Each saved pattern also applies to future reports.

Choosing **Follow** for a saved exact call sign runs a worldwide call sign lookup and includes current local matches. For a regular expression SkyAbove lists only loaded flights with matching call signs. The expression stays on the Mac.

With **Watchlist** on, the desktop and preview show highlighted aircraft on a [colored disc with a pulsing halo](../README.md#watchlist). The aircraft turns inside the disc. On the desktop, a rounded label shows the transmitted call sign for a pattern match. An exact match takes priority and shows the saved call sign. A confirmed hover replaces the label with the usual flight card, which uses the transmitted call sign. The label returns when the card disappears.

## Desktop hover details

A hover uses the latest report already on the Mac. The first line shows the transmitted call sign (`flight`) and the ICAO aircraft type (`t`) when available. A missing call sign falls back to the uppercase aircraft identifier (`hex`). A call sign can differ from the flight number on a ticket.

The second line shows barometric altitude (`alt_baro`) and ground speed (`gs`), rounded to whole units. **Metric** displays meters and km/h. **Imperial** displays feet and mph. SkyAbove formats a card only when you hover over an aircraft. Changing **Units** updates an open card immediately using the same report. Position calculations always use the original speed in knots.

SkyAbove checks the pointer against the displayed animation, including position corrections. Moving the pointer onto a plane or satellite starts a 300 ms delay. Small movements over the same icon keep the timer running. Leaving before the delay ends cancels the reveal. The desktop stays transparent to clicks and dragging. SkyAbove sends no pointer coordinates or additional flight queries.

After a confirmed hover, the flight card fades in over 200 ms. As soon as the pointer or aircraft moves away, the card begins a 200 ms fade out. Returning during the fade restores the card from its current opacity. Only [satellite names and paths](Satellites.md#hover-track) have a one-second hold.

## Interpreting the map

Each aircraft carries its last reported ground track and speed. SkyAbove derives the observation time from the server's snapshot timestamp and the age of each position. It projects the point along a great circle until another report arrives. The map shows the aircraft without a trail.

The wallpaper and preview sample aircraft about once a second. On a fixed map each move looks up to 1.25 seconds ahead so the plane keeps moving if the next update arrives slightly late. While [following an object](Map.md#following-a-flight-or-satellite), the map and icons share a one-second move. Core Animation starts each move where the previous move would be at that instant. The plane rotates through the shorter angle while the label stays upright.

After a new report, SkyAbove keeps the plane moving along its new track and closes about a third of the remaining position error each second. A correction from behind can slow the plane to half its reported speed. The displayed position can therefore lag the latest estimate. After a long pause or a discrepancy of 180 display points or more, the plane starts fresh at the current estimate. With Reduce Motion enabled, SkyAbove skips interpolation and updates positions every three seconds.

Only airborne reports with usable position, track, speed and a numeric barometric altitude qualify. A zero ground speed is accepted only for helicopters. While hovering, the icon keeps the reported track because its position alone gives no direction. The app discards positions older than 60 seconds. Coverage varies with local receiver availability. The display is intended for enjoyment and is unsuitable for navigation.
