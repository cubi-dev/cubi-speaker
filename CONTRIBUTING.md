# Contributing to cubi speaker

Thanks for taking the time to help. cubi speaker is a small app with one job: it turns a Mac into an audio-only AirPlay speaker. This file explains what fits the project, how to set up a build, and what a pull request needs.

By taking part you agree to follow the [Code of Conduct](CODE_OF_CONDUCT.md).

## Before you start

- **Bugs.** Open an issue with the bug report form. It asks for the macOS version, the Shairport Sync version, and the app log, which are usually enough to find the cause.
- **Ideas.** Open an issue with the feature request form before you write code. A short discussion first saves you from building something the project will not merge.
- **Security problems.** Do not open a public issue. Follow [SECURITY.md](SECURITY.md).
- **Small fixes.** Typos, broken links, and clear one-line bugs can go straight to a pull request.

## What fits the project

cubi speaker plays AirPlay audio on the Mac and stays out of the way. These are out of scope, so requests for them will be closed:

- Video, photos, or screen mirroring.
- Bundling Shairport Sync, App Store distribution, or sandboxing.
- Other platforms than macOS.
- Making users edit config files or use Terminal beyond `brew install shairport-sync`.
- Turning the notch shape into a general "everything in the notch" app.

These are not planned for now but are open to discussion in an issue first: playback controls, AirPlay 2 and multi-room, lyrics, a real audio visualizer, keyboard shortcuts, and publishing to the system Now Playing.

## Set up a build

You need:

- macOS 14 Sonoma or later.
- Xcode 26 or later. The app icon uses the Icon Composer format, which older Xcode versions cannot build.
- [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`. The Xcode project is generated from `project.yml` and is not committed.
- [Shairport Sync](https://github.com/mikebrady/shairport-sync) 5.5.2 or later, to run the app: `brew install shairport-sync`.

Build and run:

```sh
xcodegen generate
xcodebuild -project CubiSpeaker.xcodeproj -scheme CubiSpeaker -configuration Debug -derivedDataPath build build
open build/Build/Products/Debug/CubiSpeaker.app
```

Run `xcodegen generate` again after you add, move, or delete a file in `App/`, or after you change `project.yml`.

The macOS AirPlay Receiver must be off while you test, because both receivers use the same network port. Turn it off in System Settings › General › AirDrop & Handoff.

## Project layout

| Path | What it holds |
|---|---|
| `App/` | The app: AppKit and SwiftUI views, the Shairport Sync process, audio output, the lock screen and notch windows. |
| `App/Resources/Localizable.xcstrings` | Every user-facing string, in English and Vietnamese. |
| `Packages/SpeakerCore/Sources/SpeakerCore` | Logic with no UI: the speaker state machine, preflight checks, the metadata parser, the config renderer, the ring buffer. |
| `Packages/SpeakerCore/Sources/SpeakerAudio` | Core Audio playback and output device lookup. |
| `Packages/SpeakerCore/Sources/SpeakerCoreAtomics` | Small C atomics for the audio render block, which may not take locks. |
| `Packages/SpeakerCore/Tests` | Unit tests for `SpeakerCore`. |
| `scripts/release.sh` | Builds the release dmg and zip. |
| `scripts/design/` | Scripts that draw the menu bar icons. |
| `spikes/` | Early experiments kept for reference. They are not part of the app build. |

## Tests

```sh
swift test --package-path Packages/SpeakerCore
```

Put logic that does not need AppKit, SwiftUI, or a running process in `SpeakerCore`, and add tests for it there. A bug fix in that package should come with a test that fails before the fix.

Some metadata tests read a real AirPlay capture from `Packages/SpeakerCore/Fixtures/private/`. That folder is never committed, so those tests are skipped on a fresh clone. Do not commit captures of your own: they contain your listening history and cover art.

CI runs the tests and a Debug build of the app on every pull request.

## Code style

- Swift 6 with strict concurrency. Fix new warnings instead of silencing them.
- Follow the style of the file you are editing. There is no formatter config yet.
- Comments explain why the code does something, not what it does.

## User-facing text

- Add every new string to `App/Resources/Localizable.xcstrings` with both an English and a Vietnamese translation. If you do not speak Vietnamese, say so in the pull request and the maintainer will add it.
- Write short, plain sentences. Tell the user what to do, not what went wrong inside the app.
- When something fails, show a card with the fix. The app should never go silent without an explanation.

## Private API

The lock screen card and the full-screen check for the notch shape use Apple's private SkyLight framework, through `App/Runtime/SkyLightBridge.swift`. Any new private API call must go through that file and must turn its feature off cleanly when the symbol is missing, so a macOS update cannot crash the app.

## Third-party code

The project is MIT licensed. Only add code you wrote yourself or code under a license compatible with MIT, and credit it in the README. Do not copy code from GPL projects. [DynamicNotch](https://github.com/jackson-storm/DynamicNotch), for example, is GPL-3.0 and is a design reference only.

## Commits and pull requests

1. Fork the repository and create a branch from `main`.
2. Keep each pull request to one change. Split unrelated fixes into separate pull requests.
3. Write commit messages in the [Conventional Commits](https://www.conventionalcommits.org/) style used in the history, with the area in parentheses: `feat(ui): ...`, `fix(audio): ...`, `fix(core): ...`. Areas in use: `app`, `ui`, `audio`, `core`, `release`, `docs`.
4. Run the tests and build the app before you push.
5. Open the pull request and fill in the template. For UI changes, add a screenshot or a short screen recording.
6. Add a line under "Unreleased" in [CHANGELOG.md](CHANGELOG.md) for any change a user would notice.

The maintainer reviews pull requests in their spare time, so a reply can take a few days.

## Debugging

The app logs under the subsystem `dev.cubi.speaker`. To read the last 30 minutes:

```sh
log show --predicate 'subsystem == "dev.cubi.speaker"' --last 30m
```

Include this output in bug reports.

## Releases

The maintainer makes releases:

1. Bump `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `project.yml`, and the matching `CFBundleShortVersionString` and `CFBundleVersion`.
2. Move the "Unreleased" entries in `CHANGELOG.md` under the new version.
3. Run `scripts/release.sh`. It writes `build/CubiSpeaker-<version>.dmg` and `build/CubiSpeaker-<version>.zip`.
4. Tag the commit `v<version>` and publish a GitHub release with both files and their SHA-256 checksums.

## License

By contributing, you agree that your contributions are licensed under the [MIT License](LICENSE).
