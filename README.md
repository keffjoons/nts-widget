<div align="center">
  <img src="Assets/AppIcon-source.png" width="128" alt="NTS Radio icon">
  <h1>NTS Radio</h1>
  <p>A little radio for your Mac desktop, tuned to NTS.</p>
  <p><strong><a href="https://github.com/keffjoons/nts-widget/releases/latest">Download NTS Radio</a></strong></p>
  <p>macOS 14 or later · Apple Silicon and Intel</p>
</div>

## Screenshots

| Size | NTS 1 live | Infinite Mixtape |
| --- | --- | --- |
| Medium | ![Medium widget playing NTS 1](docs/screenshots/medium-nts1.png) | ![Medium widget playing Island Time](docs/screenshots/medium-mixtape.png) |
| Large | ![Large widget playing NTS 1](docs/screenshots/large-nts1.png) | ![Large widget playing Island Time](docs/screenshots/large-mixtape.png) |

## Features

- **NTS 1 and NTS 2 live.** See each channel’s current show, location, and when the show ends.
- **All 16 Infinite Mixtapes.** Choose a mixtape with the keys around the knurled jog wheel. The radial index shows your selection, and the center cap plays or pauses it.
- **Tactile sound effects.** Hear the clicks of the channel buttons, dial, and other controls.
- **Per-app AirPlay.** Choose where NTS Radio plays while leaving your Mac’s system output as it is.

## Install

1. Download the `.dmg` from [Releases](https://github.com/keffjoons/nts-widget/releases/latest), open it, and drag **NTS Radio** to **Applications**.
2. Open **NTS Radio** from Applications once. It stays running in the background with no Dock icon. If macOS blocks an ad-hoc build, see [Apple’s Open Anyway instructions](https://support.apple.com/en-us/102445).
3. Right-click your Desktop, choose **Edit Widgets…**, then search for **NTS** and add **Medium** or **Large**.

## Build from source

With Xcode installed, run from the repository root.

```sh
./scripts/build-install.sh
```

Build a universal disk image in `dist/` with the release packager.

```sh
./scripts/package-release.sh
```

## Credits

Based on [jigjigjig/nts-macos-widget](https://github.com/jigjigjig/nts-macos-widget), with visual inspiration from [joeparkerrees/nts](https://github.com/joeparkerrees/nts) and typography by [Departure Mono](https://departuremono.com/).

Released under the [MIT License](LICENSE). This is an unofficial fan project with no affiliation to NTS.
