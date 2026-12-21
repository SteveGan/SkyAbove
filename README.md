# SkyAbove

SkyAbove is a free, native macOS live wallpaper that shows aircraft and near-Earth satellites. No account, API key or paid service is required.

> **For personal, non-commercial use only.** SkyAbove is decorative. Positions can be delayed, incomplete or inaccurate. Never rely on them for navigation, flight planning, airspace monitoring or safety decisions. See the [personal-use notice and data credits](NOTICE.md).

Flight reports come from [adsb.fi](https://adsb.fi/) and satellite elements from [CelesTrak](https://celestrak.org/). [Apple Maps](https://gspe21-ssl.ls.apple.com/html/attribution.html) supplies map imagery, and [Natural Earth](https://www.naturalearthdata.com/) supplies the offline city list.

## Getting started

SkyAbove requires a Mac with Apple silicon running macOS 14 or later. [Build from source](Scripts/build-app.sh) or download the DMG from the [latest GitHub release](https://github.com/SteveGan/SkyAbove/releases/latest). Open the disk image and drag SkyAbove to Applications. The current build uses an ad hoc signature and has no Apple notarization. See the release notes for installation details.

Click the airplane in the menu bar to show or hide settings. Right-click it for the wallpaper switch and **Quit SkyAbove**. With settings active, **⌘W** closes the window and **⌘Q** quits the app. Quitting preserves the wallpaper setting for the next launch.

![Seattle in Explore with a satellite ground track visible on hover](Documentation/Screenshots/explore.webp)

![Seattle in Satellite with Watchlist flights and satellites highlighted](Documentation/Screenshots/satellite.webp)

![Seattle traffic as Christmas lights and stars](Documentation/Screenshots/christmas.webp)
