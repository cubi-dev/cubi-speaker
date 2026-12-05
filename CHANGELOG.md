# Changelog

All notable changes to cubi speaker are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## Unreleased

### Added

- Contributing guide, code of conduct, security policy, issue and pull request templates, and CI.

### Fixed

- The audio package failed to compile with Xcode 26, whose macOS 26 SDK does not mark `AVAudioEngine` as Sendable.

## [0.1.0] - 2026-12-05

First release.

### Added

- A switch in the menu bar that turns the Mac into an audio-only AirPlay speaker, using Shairport Sync.
- A lion menu bar icon that shows whether the speaker is off, ready, playing, or needs attention.
- Now playing in the popover: title, artist, artwork, progress, and the sending device.
- A black shape around the notch with the artwork and level bars while music plays, and a floating Island on Macs without a notch.
- A now playing card on the lock screen.
- Output choice: follow the Mac's current output, or stay on one device.
- A card with the fix for each known problem: Shairport Sync missing, the macOS AirPlay Receiver on or still holding its port, and another Shairport Sync running.
- Help for the Local Network permission when the iPhone does not list the speaker.
- Settings for the speaker name, password, starting volume, takeover, and output.
- English and Vietnamese.

[0.1.0]: https://github.com/cubi-dev/cubi-speaker/releases/tag/v0.1.0
