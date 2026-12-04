import AppKit
import SpeakerCore
import SwiftUI

/// The card that covers part of the lock screen while a session is active: artwork, title,
/// artist, sender, and progress on a dark card, with no controls.
struct LockScreenView: View {
    let model: AppModel

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    /// The last picture, kept for `placeholderDelay` after the model clears it, so a track change
    /// does not flash the placeholder between the old and new artwork.
    @State private var heldArtwork: NSImage?

    private static let cardSize = CGSize(width: 360, height: 420)
    private static let artworkSize: CGFloat = 240
    private static let placeholderDelay: Duration = .milliseconds(600)

    private var display: NowPlaying.DisplayState { model.nowPlaying.display }

    private var displayedArtwork: NSImage? { model.artworkImage ?? heldArtwork }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 28, style: .continuous)
    }

    var body: some View {
        card
            .frame(width: Self.cardSize.width, height: Self.cardSize.height)
            .clipShape(shape)
            .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // The card is always dark, so the artwork accent must resolve to its dark variant.
            .environment(\.colorScheme, .dark)
            .task(id: model.artworkImage.map(ObjectIdentifier.init)) {
                if let image = model.artworkImage {
                    heldArtwork = image
                    return
                }
                do { try await Task.sleep(for: Self.placeholderDelay) } catch { return }
                heldArtwork = nil
            }
    }

    private var card: some View {
        ZStack {
            background
            content
        }
    }

    // MARK: - Background

    /// The artwork heavily blurred under a dark scrim. No `Material`: behind-window blending has
    /// nothing to sample in the lock screen space. Reduce Transparency, and no artwork, use a
    /// flat dark fill. The flat fill also sits under the blurred artwork so the card stays
    /// opaque where the blur fades out at the edges.
    @ViewBuilder private var background: some View {
        ZStack {
            Color(white: 0.12)
            if !reduceTransparency, let image = displayedArtwork {
                // The fixed frame keeps the fill image from sizing the stack past the card.
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: Self.cardSize.width, height: Self.cardSize.height)
                    .clipped()
                    .blur(radius: 60)
                // 60%, not lighter: a pale cover blurs to a light grey, and the secondary
                // lines need the darker base to stay readable.
                Color.black.opacity(0.6)
            }
        }
    }

    // MARK: - Content

    private var content: some View {
        // Centered vertically, so the top and bottom gaps match whichever rows are present.
        VStack(spacing: 0) {
            Spacer(minLength: 24)

            artwork

            Text(verbatim: title)
                .font(.title2)
                .fontWeight(.semibold)
                .foregroundStyle(.white)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .padding(.top, 16)

            if let artist = display.artist, !artist.isEmpty {
                Text(verbatim: artist)
                    .font(.body)
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1)
                    .multilineTextAlignment(.center)
                    .padding(.top, 4)
            }

            if let device = display.deviceName, !device.isEmpty {
                Text("from \(device)")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
                    .multilineTextAlignment(.center)
                    .padding(.top, 2)
            }

            if let progress = display.progress, progress.duration > 0 {
                ProgressRow(model: model, progress: progress, accent: model.accent ?? .accentColor)
                    .padding(.top, 14)
            }

            Spacer(minLength: 24)
        }
        .padding(.horizontal, 30)
    }

    private var artwork: some View {
        ZStack {
            if let image = displayedArtwork {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Color.white.opacity(0.08)
                Image(systemName: "music.note")
                    .font(.system(size: 64))
                    .foregroundStyle(.white.opacity(0.5))
            }
        }
        .frame(width: Self.artworkSize, height: Self.artworkSize)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityHidden(true)
    }

    private var title: String {
        if let title = display.title, !title.isEmpty {
            return title
        }
        return String(localized: "Playing")
    }
}
