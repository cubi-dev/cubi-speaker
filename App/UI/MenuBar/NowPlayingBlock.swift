import AppKit
import Foundation
import SpeakerCore
import SwiftUI

/// Artwork, title, artist, progress, and the sender's volume for the popover's playing state.
struct NowPlayingBlock: View {
    let model: AppModel
    let showsPaused: Bool

    private var accent: Color {
        model.accent ?? .accentColor
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            artwork

            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.headline)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                if let artist = model.nowPlaying.artist, !artist.isEmpty {
                    Text(artist)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                if let progress = model.nowPlaying.progress, progress.duration > 0 {
                    progressRow(progress)
                        .padding(.top, 2)
                }

                if let volume = model.nowPlaying.volume {
                    VolumeRow(volume: volume, accent: accent)
                        .padding(.top, 2)
                }
            }

            Spacer(minLength: 0)
        }
    }

    private var title: String {
        if let title = model.nowPlaying.title, !title.isEmpty {
            return title
        }
        return String(localized: "Playing")
    }

    private var artwork: some View {
        Group {
            if let image = model.artworkImage {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(.quaternary)
                    Image(systemName: "hifispeaker.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: 64, height: 64)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(.quaternary, lineWidth: 0.5)
        }
        .accessibilityHidden(true)
    }

    /// The clock ticks once a second only while playing and not paused.
    @ViewBuilder
    private func progressRow(_ progress: PlaybackProgress) -> some View {
        if model.machine.icon == .playing, !model.nowPlaying.isPaused {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                ProgressContent(elapsed: model.nowPlaying.elapsed(at: context.date) ?? 0,
                                duration: progress.duration,
                                accent: accent)
            }
        } else {
            ProgressContent(elapsed: model.nowPlaying.elapsed(at: Date()) ?? 0,
                            duration: progress.duration,
                            accent: accent)
        }
    }
}

private struct ProgressContent: View {
    let elapsed: TimeInterval
    let duration: TimeInterval
    let accent: Color

    var body: some View {
        VStack(spacing: 3) {
            ProgressView(value: min(max(0, elapsed), duration), total: duration)
                .progressViewStyle(.linear)
                .tint(accent)
                .accessibilityLabel(Text("Progress"))

            HStack(spacing: 0) {
                Text(Self.time(elapsed))
                Spacer(minLength: 8)
                Text(Self.time(duration))
            }
            .font(.caption2)
            .monospacedDigit()
            .foregroundStyle(.secondary)
        }
    }

    private static func time(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        if total >= 3_600 {
            return String(format: "%d:%02d:%02d", total / 3_600, (total % 3_600) / 60, total % 60)
        }
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// Five read-only bars for the sender's AirPlay volume.
private struct VolumeRow: View {
    let volume: SenderVolume
    let accent: Color

    private let barCount = 5

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: volume.isMuted ? "speaker.slash.fill" : "speaker.fill")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .frame(width: 14, alignment: .leading)

            HStack(alignment: .bottom, spacing: 2) {
                ForEach(0..<barCount, id: \.self) { index in
                    Capsule()
                        .fill(isOn(index) ? AnyShapeStyle(accent) : AnyShapeStyle(.tertiary))
                        .frame(width: 3, height: height(index))
                }
            }
        }
        .frame(height: 16, alignment: .bottom)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Volume"))
        .accessibilityValue(Text(verbatim: "\(Int(volume.fraction * 100))%"))
    }

    private func isOn(_ index: Int) -> Bool {
        let filled = Int((volume.fraction * Double(barCount)).rounded(.up))
        return index < filled
    }

    private func height(_ index: Int) -> CGFloat {
        5 + CGFloat(index) * 2.5
    }
}
