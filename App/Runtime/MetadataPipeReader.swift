import Darwin
import Foundation
import SpeakerCore

/// Reads the metadata FIFO and hands decoded events to the main actor. The descriptor is opened
/// `O_RDWR` because kqueue `EV_EOF` does not fire on a named FIFO: our own write end keeps the
/// reader from seeing end of file when the child goes away.
final class MetadataPipeReader: @unchecked Sendable {
    private let path: String
    private let onEvents: @MainActor ([MetadataEvent]) -> Void
    private let queue = DispatchQueue(label: "dev.cubi.speaker.metadata-pipe", qos: .utility)
    private let lock = NSLock()
    private var source: DispatchSourceRead?
    /// Bumped by `cancel()`. A `start()` that sees it move between `open` and storing its source
    /// drops that source. A `start()` after a `cancel()` reads the new value and runs normally.
    private var cancels = 0
    private var parser = MetadataStreamParser()

    init(path: String, onEvents: @escaping @MainActor ([MetadataEvent]) -> Void) {
        self.path = path
        self.onEvents = onEvents
    }

    deinit {
        cancel()
    }

    func start() throws {
        lock.lock()
        let alreadyStarted = source != nil
        let cancelsAtStart = cancels
        lock.unlock()
        guard !alreadyStarted else { return }

        let descriptor = open(path, O_RDWR | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }

        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        source.setEventHandler { [weak self] in
            self?.readAvailable(descriptor: descriptor)
        }
        source.setCancelHandler {
            close(descriptor)
        }

        lock.lock()
        let raced = self.source != nil || cancels != cancelsAtStart
        if !raced { self.source = source }
        lock.unlock()

        // A cancelled source that never resumed would not run its cancel handler, so resume
        // before cancelling in the (unlikely) case another start or a cancel won the race.
        source.resume()
        if raced { source.cancel() }
    }

    func cancel() {
        lock.lock()
        let source = self.source
        self.source = nil
        cancels += 1
        lock.unlock()
        source?.cancel()
    }

    private func readAvailable(descriptor: Int32) {
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        let count = buffer.withUnsafeMutableBytes { bytes in
            read(descriptor, bytes.baseAddress, bytes.count)
        }
        guard count > 0 else { return }

        let items = parser.feed(Data(buffer[0..<count]))
        let events = items.compactMap(MetadataEventDecoder.decode)
        guard !events.isEmpty else { return }

        // The main queue is FIFO; separate Tasks are not guaranteed to run in order, and the
        // reducer needs pbeg, the track batch, and pend in the order they arrived.
        let onEvents = self.onEvents
        DispatchQueue.main.async {
            MainActor.assumeIsolated { onEvents(events) }
        }
    }
}
