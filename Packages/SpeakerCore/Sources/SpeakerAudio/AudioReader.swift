import Darwin
import Dispatch
import Foundation
import os
import SpeakerCore

/// Reads Shairport Sync's stdout and feeds the ring buffer.
///
/// Everything runs on one private serial queue. It never waits on the main actor or on the audio
/// thread, because Shairport Sync writes stdout with blocking `write()` calls and a slow reader
/// would stall it. Callbacks are posted to the main queue and gated against `cancel()`.
public final class AudioReader: @unchecked Sendable {
    /// First bytes, or first bytes after 2 s of quiet.
    public var onInputStarted: (@MainActor () -> Void)? {
        get { shared.withLock { $0.onInputStarted } }
        set {
            let previous = shared.withLock { state -> (@MainActor () -> Void)? in
                let old = state.onInputStarted
                state.onInputStarted = state.cancelled ? nil : newValue
                return old
            }
            withExtendedLifetime(previous) {}
            withExtendedLifetime(newValue) {}
        }
    }
    /// 2 s with no bytes.
    public var onInputStopped: (@MainActor () -> Void)? {
        get { shared.withLock { $0.onInputStopped } }
        set {
            let previous = shared.withLock { state -> (@MainActor () -> Void)? in
                let old = state.onInputStopped
                state.onInputStopped = state.cancelled ? nil : newValue
                return old
            }
            withExtendedLifetime(previous) {}
            withExtendedLifetime(newValue) {}
        }
    }
    public var onEndOfFile: (@MainActor () -> Void)? {
        get { shared.withLock { $0.onEndOfFile } }
        set {
            let previous = shared.withLock { state -> (@MainActor () -> Void)? in
                let old = state.onEndOfFile
                state.onEndOfFile = state.cancelled ? nil : newValue
                return old
            }
            withExtendedLifetime(previous) {}
            withExtendedLifetime(newValue) {}
        }
    }

    private static let quietInterval: DispatchTimeInterval = .seconds(2)
    private static let bufferSize = 64 * 1024
    /// Cap reads per dispatch turn (512 KB) so continuously readable descriptors cannot starve
    /// `onInputStarted`, `quietTimer`, or `cancel()`. `DispatchSourceRead` re-fires immediately.
    private static let maxReadsPerTurn = 8

    private struct SharedState: Sendable {
        var cancelled = false
        var onInputStarted: (@MainActor () -> Void)?
        var onInputStopped: (@MainActor () -> Void)?
        var onEndOfFile: (@MainActor () -> Void)?
    }

    private let fileDescriptor: Int32
    private let ring: AudioRingBuffer
    private let queue = DispatchQueue(label: "dev.cubi.speaker.audio-reader", qos: .userInteractive)
    private let buffer = UnsafeMutableRawPointer.allocate(byteCount: AudioReader.bufferSize, alignment: 16)
    private let shared = OSAllocatedUnfairLock(initialState: SharedState())

    // Queue-confined state.
    private var source: DispatchSourceRead?
    private var quietTimer: DispatchSourceTimer?
    private var joiner = PCMFrameJoiner()
    private var inputActive = false
    private var started = false
    private var closed = false
    private var closeWaiters: [CheckedContinuation<Void, Never>] = []

    /// Takes ownership of `fileDescriptor`; it is closed in the read source's cancel handler.
    ///
    /// After `start()`, the owner must call `cancel()`: the read source's cancel handler keeps
    /// `self` alive until then, so a started reader that is never cancelled leaks with its
    /// descriptor.
    public init(fileDescriptor: Int32, ring: AudioRingBuffer) {
        precondition(fileDescriptor >= 0, "AudioReader requires a valid file descriptor")
        self.fileDescriptor = fileDescriptor
        self.ring = ring
    }

    deinit {
        if !closed { close(fileDescriptor) }
        buffer.deallocate()
    }

    /// Starts reading. Set the callbacks before calling it. Calling it twice does nothing.
    public func start() {
        queue.async { [self] in
            guard !started, !closed, !isCancelled else { return }
            started = true

            let flags = fcntl(fileDescriptor, F_GETFL)
            if flags >= 0 { _ = fcntl(fileDescriptor, F_SETFL, flags | O_NONBLOCK) }

            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.setEventHandler { [weak self] in self?.quietTimerFired() }
            timer.schedule(deadline: .distantFuture)
            timer.resume()
            quietTimer = timer

            let read = DispatchSource.makeReadSource(fileDescriptor: fileDescriptor, queue: queue)
            read.setEventHandler { [weak self] in self?.readAvailable() }
            read.setCancelHandler { [self] in closeDescriptor() }   // keeps self alive until closed
            source = read
            read.resume()
        }
    }

    /// Stops reading, suppresses any pending callbacks, and returns once the descriptor is closed.
    /// Inherits caller isolation (SE-0420) so the cancel gate flips synchronously on `@MainActor`
    /// before any suspension point, preventing queued callbacks from firing mid-await.
    public func cancel(isolation: isolated (any Actor)? = #isolation) async {
        let cleared = shared.withLock { state -> SharedState in
            let old = state
            state.cancelled = true
            state.onInputStarted = nil
            state.onInputStopped = nil
            state.onEndOfFile = nil
            return old
        }
        withExtendedLifetime(cleared) {}
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                if closed { continuation.resume(); return }
                closeWaiters.append(continuation)
                if let source {
                    source.cancel()                 // the cancel handler closes and resumes
                } else {
                    closeDescriptor()               // never started
                }
            }
        }
    }

    // MARK: Queue-confined

    private var isCancelled: Bool { shared.withLock { $0.cancelled } }

    private func readAvailable() {
        guard !isCancelled, !closed else { return }
        var gotBytes = false
        var reads = 0
        while reads < Self.maxReadsPerTurn && !isCancelled {
            reads += 1
            let n = Darwin.read(fileDescriptor, buffer, Self.bufferSize)
            if n > 0 {
                gotBytes = true
                let chunk = Data(bytesNoCopy: buffer, count: n, deallocator: .none)
                let samples = joiner.samples(from: chunk)
                samples.withUnsafeBufferPointer { _ = ring.write($0) }
                continue
            }
            if n == 0 {
                endOfFile()
                return
            }
            let error = errno
            if error == EINTR { continue }
            if error == EAGAIN || error == EWOULDBLOCK { break }
            NSLog("AudioReader: read failed: %s", strerror(error))
            endOfFile()
            return
        }
        guard gotBytes, !isCancelled else { return }
        quietTimer?.schedule(deadline: .now() + Self.quietInterval, leeway: .milliseconds(100))
        if !inputActive {
            inputActive = true
            post(shared.withLock { $0.cancelled ? nil : $0.onInputStarted })
        }
    }

    private func quietTimerFired() {
        quietTimer?.schedule(deadline: .distantFuture)
        guard !isCancelled, !closed, inputActive else { return }
        inputActive = false
        post(shared.withLock { $0.cancelled ? nil : $0.onInputStopped })
    }

    private func endOfFile() {
        quietTimer?.schedule(deadline: .distantFuture)
        inputActive = false
        let eofCallback = shared.withLock { $0.cancelled ? nil : $0.onEndOfFile }
        source?.cancel()
        post(eofCallback)
    }

    private func closeDescriptor() {
        guard !closed else { return }
        closed = true
        quietTimer?.cancel()
        quietTimer = nil
        source = nil                                // break the cancel-handler retain cycle
        let cleared = shared.withLock { state -> SharedState in
            let old = state
            state.onInputStarted = nil
            state.onInputStopped = nil
            state.onEndOfFile = nil
            return old
        }
        withExtendedLifetime(cleared) {}
        close(fileDescriptor)
        joiner.reset()
        let waiters = closeWaiters
        closeWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
    }

    private func post(_ callback: (@MainActor () -> Void)?) {
        guard let callback else { return }
        let gate = shared                           // capture only the lock, not self
        DispatchQueue.main.async {
            guard !gate.withLock({ $0.cancelled }) else { return }
            if Thread.isMainThread {
                MainActor.assumeIsolated { callback() }
            } else {
                Task { @MainActor in
                    guard !gate.withLock({ $0.cancelled }) else { return }
                    callback()
                }
            }
        }
    }
}
