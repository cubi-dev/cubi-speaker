import Foundation
import SwiftUI

/// Six bars driven by the live audio level, centered on their row like the iPhone's Dynamic
/// Island.
///
/// The 30 Hz timeline runs only while the surface is visible, playing, and not paused. Paused or
/// stopped, the bars settle to their resting height with a short spring.
struct LevelBars: View {
    let model: AppModel
    let isLive: Bool
    var maxHeight: CGFloat = 16
    let accent: Color

    @State private var meter = LevelMeter()

    private static let barWidth: CGFloat = 2.5
    private static let spacing: CGFloat = 2
    private static var width: CGFloat {
        CGFloat(LevelMeter.barCount) * barWidth + CGFloat(LevelMeter.barCount - 1) * spacing
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isLive)) { context in
            bars(isLive ? meter.step(level: Double(model.audioLevel), at: context.date)
                        : meter.rest())
        }
        .frame(width: Self.width, height: maxHeight)
        // Pausing settles the bars instead of cutting them to the floor.
        .animation(.spring(response: 0.35, dampingFraction: 0.9), value: isLive)
        // A new artwork brings a new accent; the bars change color with the turn, not in a cut.
        .animation(.easeInOut(duration: 0.4), value: accent)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Audio level"))
    }

    private func bars(_ heights: [Double]) -> some View {
        HStack(alignment: .center, spacing: Self.spacing) {
            ForEach(heights.indices, id: \.self) { index in
                Capsule()
                    .fill(accent)
                    .frame(width: Self.barWidth, height: height(heights[index]))
            }
        }
        .frame(height: maxHeight)
    }

    private func height(_ fraction: Double) -> CGFloat {
        let minimum = max(Self.barWidth, maxHeight * 0.17)
        return minimum + (maxHeight - minimum) * CGFloat(min(1, max(0, fraction)))
    }
}

/// Turns the raw RMS of the last audio block into six bar heights from 0 to 1.
///
/// - Loudness is measured in decibels against a ceiling that jumps up to every new peak and
///   falls back about 4 dB per second, so quiet tracks and loud tracks both fill the bars. The
///   bars show the 24 dB below the ceiling.
/// - Each bar sways on its own slow wave (1.3 to 3.1 Hz) scaled by the loudness, so the six never
///   move in lockstep and silence still reads as silence.
/// - Heights rise fast (45 ms) and fall slower (140 ms), like a level meter.
///
/// It is a plain class, not observable: the timeline asks it for a frame 30 times a second, and
/// nothing else needs to see its state.
@MainActor final class LevelMeter {
    static let barCount = 6

    private static let frequencies: [Double] = [1.7, 2.9, 2.3, 3.1, 1.3, 2.6]
    private static let phases: [Double] = [0, 1.9, 4.1, 0.7, 2.8, 5.3]
    /// A gentle hump, taller in the middle, so the row reads as one shape.
    private static let weights: [Double] = [0.72, 0.92, 1.0, 0.96, 0.84, 0.66]
    private static let range = 24.0
    private static let lowestCeiling = -36.0
    private static let ceilingFallPerSecond = 4.0
    private static let attack = 0.045
    private static let release = 0.14

    private var ceiling = -18.0
    private var heights = Array(repeating: 0.0, count: LevelMeter.barCount)
    private var lastDate: Date?

    func step(level: Double, at date: Date) -> [Double] {
        let elapsed = lastDate.map { min(max(date.timeIntervalSince($0), 0), 0.1) } ?? 0
        lastDate = date

        let decibels = 20 * log10(max(level, 1e-6))
        if decibels > ceiling {
            ceiling = min(decibels, 0)
        } else {
            ceiling = max(Self.lowestCeiling, ceiling - Self.ceilingFallPerSecond * elapsed)
        }
        let normalized = min(1, max(0, (decibels - (ceiling - Self.range)) / Self.range))
        let loudness = pow(normalized, 1.6)

        let time = date.timeIntervalSinceReferenceDate
        for index in heights.indices {
            let wave = 0.5 + 0.5 * sin(2 * .pi * Self.frequencies[index] * time + Self.phases[index])
            let target = loudness * Self.weights[index] * (0.45 + 0.55 * wave)
            let constant = target > heights[index] ? Self.attack : Self.release
            let blend = elapsed > 0 ? 1 - exp(-elapsed / constant) : 0
            heights[index] += (target - heights[index]) * blend
        }
        return heights
    }

    /// Resting heights. The next `step` starts again from the floor.
    func rest() -> [Double] {
        lastDate = nil
        heights = Array(repeating: 0, count: Self.barCount)
        return heights
    }
}
