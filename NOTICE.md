# SkyAbove — personal use only

SkyAbove is intended for personal, non-commercial use only. This applies to the
project and the packaged app. Publication on GitHub does not grant permission
to sell SkyAbove or to use it in a commercial product or service.

SkyAbove is a decorative wallpaper. Positions are estimates and may be missing,
delayed or incorrect. Never rely on it for navigation, flight planning, airspace
monitoring, collision avoidance or other safety decisions.

## Data sources

- **Aircraft** — [adsb.fi](https://adsb.fi/) supplies aircraft reports and
  worldwide lookups. Its [open data terms](https://github.com/adsbfi/opendata/blob/main/README.md#terms)
  limit use to personal, non-commercial purposes and require credit and a link
  to adsb.fi. The app estimates motion between observations.
- **Satellites** — [CelesTrak](https://celestrak.org/) provides
  [general perturbations orbital elements](https://celestrak.org/NORAD/documentation/gp-data-formats.php)
  from U.S. Space Command (USSPACECOM) via [Space-Track.org](https://www.space-track.org/documentation).
  This credit also applies to the sample elements in the satellite tests.
  SkyAbove calculates positions and ground tracks on the Mac. See the
  [CelesTrak usage policy](https://celestrak.org/usage-policy.php).
- **Maps and imagery** — Apple Maps supplies the Explore and Satellite
  backgrounds through MapKit. See [Apple Maps credits and legal notices](https://gspe21-ssl.ls.apple.com/html/attribution.html).
- **Offline place names** — SkyAbove bundles a city index derived from
  the public domain populated places dataset from
  [Natural Earth](https://www.naturalearthdata.com/about/terms-of-use/).
- **Airline codes** — SkyAbove uses a local lookup table to interpret older
  Watchlist entries. The code pairs were checked against
  [flightfog](https://flightfog.com/airlines/) and the
  [FAA carrier list](https://www.aspm.faa.gov/aspmhelp/index/ASQP___Carrier_Codes_And_Names.html).

These providers retain their own terms. SkyAbove does not grant rights to
third-party data or services. The app uses [Sparkle](https://sparkle-project.org/)
for updates from GitHub Releases. Its license and third-party notices ship
with the app in `Sparkle-LICENSE.txt`.
