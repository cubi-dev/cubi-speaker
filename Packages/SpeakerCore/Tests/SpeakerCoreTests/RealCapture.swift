import Foundation

/// A real Shairport Sync metadata capture that stays on the owner's Mac.
///
/// The file holds the owner's listening history and cover art, so it is never committed
/// (`**/Fixtures/private/` in `.git/info/exclude`). It sits outside the test target folder and is
/// found through `#filePath`, so a fresh clone without it builds with no warning and the tests that
/// need it are skipped.
enum RealCapture {
    static let musicURL = URL(filePath: #filePath)
        .deletingLastPathComponent()                    // Tests/SpeakerCoreTests
        .appending(path: "../../Fixtures/private/music.bin")
        .standardizedFileURL

    static var isAvailable: Bool {
        FileManager.default.isReadableFile(atPath: musicURL.path)
    }
}
