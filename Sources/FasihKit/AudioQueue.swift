import FasihEngine
import Foundation

/// The speech of one request between the engine (writing on the speech queue) and the
/// audio unit's render block (reading on the system's audio thread): float samples, the
/// bookmarks with the frame each one is reached at, and whether the request has ended.
///
/// The lock is only ever held for a copy, never while computing or allocating on the
/// reading side, so the render block does not wait on the engine.
public final class AudioQueue: SpeechSink, @unchecked Sendable {
    private var lock = os_unfair_lock()
    private var samples: [Float] = []
    private var readIndex = 0
    private var framesRead = 0
    private var framesWritten = 0
    private var marks: [(frame: Int, name: String)] = []
    private var finished = false
    public let id: UInt64

    public init(id: UInt64) {
        self.id = id
        samples.reserveCapacity(24000 * 4)
    }

    // MARK: SpeechSink (engine side)

    public func write(_ pcm: [Int16]) {
        var f = [Float](repeating: 0, count: pcm.count)
        for i in pcm.indices { f[i] = Float(pcm[i]) / 32768 }
        os_unfair_lock_lock(&lock)
        // drop what has been read, now and then, so the array does not grow forever
        if readIndex > 48000 && readIndex > samples.count / 2 {
            samples.removeFirst(readIndex)
            readIndex = 0
        }
        samples.append(contentsOf: f)
        framesWritten += pcm.count
        os_unfair_lock_unlock(&lock)
    }

    public func mark(_ name: String) {
        os_unfair_lock_lock(&lock)
        marks.append((framesWritten, name))
        os_unfair_lock_unlock(&lock)
    }

    /// No more speech will come.
    public func finish() {
        os_unfair_lock_lock(&lock)
        finished = true
        os_unfair_lock_unlock(&lock)
    }

    // MARK: render side

    /// Copies up to `count` frames; returns how many, and whether the request is complete
    /// (finished and everything read).
    public func read(into out: UnsafeMutablePointer<Float>, count: Int) -> (frames: Int, complete: Bool) {
        os_unfair_lock_lock(&lock)
        let n = min(count, samples.count - readIndex)
        if n > 0 {
            samples.withUnsafeBufferPointer { b in
                out.update(from: b.baseAddress! + readIndex, count: n)
            }
            readIndex += n
            framesRead += n
        }
        let complete = finished && readIndex >= samples.count
        os_unfair_lock_unlock(&lock)
        return (n, complete)
    }

    /// Bookmarks whose frame has been written (they are reported before their audio plays,
    /// with their position, as the system expects).
    public func takeMarks() -> [(frame: Int, name: String)] {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        if marks.isEmpty { return [] }
        let m = marks
        marks = []
        return m
    }

    public var isFinished: Bool {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        return finished
    }
}
