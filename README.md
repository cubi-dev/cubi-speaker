# cubi speaker

[![CI](https://github.com/cubi-dev/cubi-speaker/actions/workflows/ci.yml/badge.svg)](https://github.com/cubi-dev/cubi-speaker/actions/workflows/ci.yml)
[![Latest release](https://img.shields.io/github/v/release/cubi-dev/cubi-speaker)](https://github.com/cubi-dev/cubi-speaker/releases/latest)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black)

<img src="App/Resources/AppIcon.icon/Assets/lion.png" width="128" alt="cubi speaker icon: a cream lion cub with an orange mane on navy">

An audio-only AirPlay speaker for your Mac. Play music from your iPhone to the MacBook speakers and keep using the Mac.

English · [Tiếng Việt](#tiếng-việt)

## Why

macOS has a built-in AirPlay Receiver, but it takes audio, video, and the screen together. Play a YouTube video from an iPhone and the video takes over the Mac's screen. Touch the Mac to do something else and the music stops.

[Shairport Sync](https://github.com/mikebrady/shairport-sync) is an AirPlay receiver that plays audio only. It runs from Terminal, though, and most people who just want music from the MacBook speakers do not use Terminal.

cubi speaker puts Shairport Sync behind a switch in the menu bar. Anyone at home can turn the Mac into a speaker with one click. The iPhone keeps playing from the apps you already use, with background play and recommendations as you set them up.

I built cubi speaker for my own home, so anyone there could play music on the MacBook without taking over its screen. If you have the same problem, I hope it helps you too.

## Features

- One switch in the menu bar. The icon shows whether the speaker is off, ready, playing, or needs attention.
- Now playing in the menu bar popover: title, artist, artwork, progress, and the sending device when the sender names it.
- While music plays, a black shape around the notch shows the artwork and level bars. Hover it for the full card. Macs without a notch get a floating Island instead.
- A card with the artwork and title on the lock screen.
- Output: follow the Mac's current output, so plugging in headphones moves the sound, or stay on one device such as the MacBook speakers.
- A card with the fix for every known problem: Shairport Sync missing, the macOS AirPlay Receiver still on, another Shairport Sync already running.
- English and Vietnamese.

## Requirements

- macOS 14 Sonoma or later.
- [Shairport Sync](https://github.com/mikebrady/shairport-sync) 5.5.2 or later, installed with Homebrew: `brew install shairport-sync`.
- The macOS AirPlay Receiver turned off, in System Settings › General › AirDrop & Handoff. Both receivers use the same network port.

## Install

1. Install Shairport Sync: `brew install shairport-sync`.
2. Download `CubiSpeaker-0.1.0.dmg` from [Releases](https://github.com/cubi-dev/cubi-speaker/releases), open it, and drag `CubiSpeaker.app` onto the Applications folder next to it. A `.zip` of the same app is there too if you prefer it.
3. Open it. The app is signed ad hoc and not notarized, so macOS blocks the first launch. Open System Settings › Privacy & Security, scroll down, and click "Open Anyway" next to CubiSpeaker.
4. Click the speaker icon in the menu bar and turn the speaker on.
5. On the iPhone, open Control Center, tap AirPlay, and pick "<your Mac's name> Speaker". You can rename it in Settings › Speaker.

## First run

The popover shows what the speaker needs before it can play:

| You see | What to do |
|---|---|
| Not installed | Copy the `brew install shairport-sync` command from the card and run it in Terminal. |
| macOS AirPlay Receiver is on | Click the button on the card, then turn AirPlay Receiver off. The speaker starts by itself. |
| macOS AirPlay Receiver still holds its port | macOS keeps the port for a while after you turn the receiver off. Copy `killall ControlCenter` from the card and run it. Control Center reopens by itself and the speaker starts within a few seconds. |
| Another Shairport Sync is running | A Homebrew service is already using the port. Copy `brew services stop shairport-sync` from the card and run it. |
| Ready, waiting for AirPlay | Pick the speaker on the iPhone. |
| Ready, but the iPhone does not list the speaker | Click "Not showing on your iPhone?" and turn on "shairport-sync" in Privacy & Security › Local Network. macOS asks for this permission once per Shairport Sync build, so check it again after `brew upgrade`. |

## Good to know

- **Delay.** AirPlay plays about 2 seconds behind the iPhone. Every classic AirPlay speaker has this delay; it is not a bug.
- **Output.** "Follow Mac output" plays wherever macOS sends sound, including headphones you plug in mid-song. Bluetooth and AirPlay outputs add their own delay, and the app does not correct for it.
- **Private API.** The lock screen card and the check that hides the notch shape during full-screen apps use Apple's private SkyLight framework. If a macOS update removes it, these two features turn themselves off and everything else keeps working.
- **No playback controls.** Pause, skip, and volume stay on the iPhone. The app shows what plays; it does not control it.

## Build from source

You need Xcode 26 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
xcodegen generate
xcodebuild -project CubiSpeaker.xcodeproj -scheme CubiSpeaker -configuration Debug -derivedDataPath build build
open build/Build/Products/Debug/CubiSpeaker.app
```

Tests for the core logic: `swift test --package-path Packages/SpeakerCore`.

To make the release files: `scripts/release.sh`. It writes `build/CubiSpeaker-<version>.dmg` and `build/CubiSpeaker-<version>.zip`.

## Contributing

Bug reports, fixes, and translations are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) for the setup, the project layout, and what fits the project. Everyone taking part follows the [Code of Conduct](CODE_OF_CONDUCT.md). Report security problems privately as [SECURITY.md](SECURITY.md) describes. Changes between releases are in [CHANGELOG.md](CHANGELOG.md).

## Credits

- [Shairport Sync](https://github.com/mikebrady/shairport-sync) by Mike Brady does all of the AirPlay work. cubi speaker only starts it, configures it, and plays its audio.
- [DynamicNotch](https://github.com/jackson-storm/DynamicNotch) was the design reference for the notch surface. No code was copied from it.
- The lion icon is a cub because the app is named after one, and because someone at home is a Leo.

## License

MIT. See [LICENSE](LICENSE).

---

## Tiếng Việt

Loa AirPlay chỉ có tiếng cho Mac. Phát nhạc từ iPhone ra loa MacBook mà vẫn dùng Mac bình thường.

**Vì sao có app này.** AirPlay Receiver có sẵn trong macOS nhận cả tiếng, hình và màn hình. Phát YouTube từ iPhone sang thì video chiếm luôn màn hình Mac, và đụng vào Mac để làm việc khác là mất nhạc. Shairport Sync chỉ nhận tiếng, nhưng phải chạy bằng Terminal. cubi speaker gói nó vào một công tắc trên thanh menu, để ai ở nhà cũng bật được loa Mac bằng một cú bấm. Mình làm cubi speaker cho chính nhà mình, để ai ở nhà cũng phát nhạc ra MacBook được mà không bị chiếm màn hình. Nếu bạn cũng gặp chuyện giống vậy, mong app giúp được bạn.

**Cài đặt.**

1. Chạy `brew install shairport-sync`.
2. Tải `CubiSpeaker-0.1.0.dmg` ở mục Releases, mở file, rồi kéo `CubiSpeaker.app` vào thư mục Applications nằm ngay cạnh.
3. Mở app. macOS sẽ chặn lần mở đầu vì app chưa được Apple công chứng. Vào Cài đặt hệ thống › Quyền riêng tư & Bảo mật, kéo xuống và bấm "Vẫn mở".
4. Tắt AirPlay Receiver của macOS trong Cài đặt hệ thống › Cài đặt chung › AirDrop & Handoff.
5. Bấm icon loa trên thanh menu và bật loa. Trên iPhone, mở Trung tâm điều khiển › AirPlay và chọn loa "<tên Mac> Speaker".

Nếu có trục trặc, popover sẽ hiện thẻ hướng dẫn cách sửa. Bảng "First run" ở trên liệt kê đủ các trường hợp.

**Đóng góp.** Báo lỗi và gửi pull request bằng tiếng Anh hoặc tiếng Việt đều được. Hướng dẫn chi tiết nằm trong [CONTRIBUTING.md](CONTRIBUTING.md).
