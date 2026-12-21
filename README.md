# SkyAbove

SkyAbove is a free, native macOS live wallpaper that shows aircraft and near-Earth satellites. No account, API key or paid service is required.

> **For personal, non-commercial use only.** SkyAbove is decorative. Positions can be delayed, incomplete or inaccurate. Never rely on them for navigation, flight planning, airspace monitoring or safety decisions. See the [personal-use notice and data credits](NOTICE.md).

Flight reports come from [adsb.fi](https://adsb.fi/) and satellite elements from [CelesTrak](https://celestrak.org/). [Apple Maps](https://gspe21-ssl.ls.apple.com/html/attribution.html) supplies map imagery, and [Natural Earth](https://www.naturalearthdata.com/) supplies the offline city list.

## Wallpaper styles

**Explore** · Hover over a satellite to reveal its name and ground track.

![STARLINK-33902 off the French Riviera, with a solid line behind it and a dashed path ahead.](Documentation/Screenshots/explore.webp)

**Satellite** · The Watchlist highlights flights in amber and satellites in turquoise.

![Three flights and two satellites labeled over Vancouver Island and the Salish Sea.](Documentation/Screenshots/satellite.webp)

**Christmas** · Flights light up as bulbs and satellites leave trails of gold.

![Red, amber and ivory bulbs among evergreen branches, with five stars trailing golden sparks.](Documentation/Screenshots/christmas.webp)

## Getting started

SkyAbove requires a Mac with Apple silicon running macOS 14 or later. [Build from source](Scripts/build-app.sh) or, when available, download the signed `SkyAbove-<version>.zip` from [GitHub Releases](https://github.com/SteveGan/SkyAbove/releases). Unzip it and move SkyAbove.app to Applications.
