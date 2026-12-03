import Darwin
import Foundation

/// The files the app owns under Application Support. The names come from the design spec's
/// "Process model" section.
struct AppPaths: Sendable {
    /// `~/Library/Application Support/cubi-speaker/`
    static let live = AppPaths(directory: FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appending(path: "cubi-speaker", directoryHint: .isDirectory))

    let directory: URL
    let config: URL
    let metadataPipe: URL
    let pidFile: URL

    init(directory: URL) {
        self.directory = directory
        self.config = directory.appending(path: "shairport-sync.conf")
        self.metadataPipe = directory.appending(path: "metadata.pipe")
        self.pidFile = directory.appending(path: "child.pid")
    }

    /// Creates the directory and makes sure the metadata path is a FIFO. A leftover file,
    /// for example from an older build, is replaced.
    func prepare() throws {
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        // The config holds the speaker password, and its atomic write briefly makes a
        // temporary file with default permissions in this directory.
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)

        var info = Darwin.stat()
        if lstat(metadataPipe.path, &info) == 0 {
            if !Self.isFIFO(info.st_mode) {
                try manager.removeItem(at: metadataPipe)
            }
        } else if errno != ENOENT {
            throw Self.posixError(errno)
        }

        if lstat(metadataPipe.path, &info) != 0 {
            guard mkfifo(metadataPipe.path, 0o600) == 0 else {
                throw Self.posixError(errno)
            }
        }
        // mkfifo honors the umask, and a pipe left by an earlier run may be wider.
        try? manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: metadataPipe.path)
    }

    private static func isFIFO(_ mode: mode_t) -> Bool {
        (mode & mode_t(0o170000)) == mode_t(0o010000)
    }

    private static func posixError(_ code: Int32) -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    }
}
