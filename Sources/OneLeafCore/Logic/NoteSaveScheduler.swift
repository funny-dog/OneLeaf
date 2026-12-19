import Foundation

/// Single-execution debounced save queue with monotonic generation guards.
/// Guarantees that:
/// 1. `flushAll()` cancels scheduled timers BEFORE committing each pending edit once.
/// 2. Cancelled or stale delayed callbacks NEVER execute or overwrite newer edits / cursor states.
/// 3. Failed commits are retained in `pendingByItem` so subsequent retries commit the latest content.
public final class NoteSaveScheduler {
    public struct PendingSave: Equatable {
        public let itemId: UUID
        public let text: String
        public let format: NoteFormatDocument?
        public let noteState: NoteEditorState
        public let generation: UInt64

        public init(
            itemId: UUID,
            text: String,
            format: NoteFormatDocument? = nil,
            noteState: NoteEditorState,
            generation: UInt64
        ) {
            self.itemId = itemId
            self.text = text
            self.format = format
            self.noteState = noteState
            self.generation = generation
        }
    }

    private var pendingByItem: [UUID: PendingSave] = [:]
    private var timersByItem: [UUID: DispatchWorkItem] = [:]
    private var generationCounter: UInt64 = 0
    private let delay: TimeInterval
    private let queue: DispatchQueue
    private let onCommit: (PendingSave) -> Bool

    public init(
        delay: TimeInterval = 0.18,
        queue: DispatchQueue = .main,
        onCommit: @escaping (PendingSave) -> Bool
    ) {
        self.delay = delay
        self.queue = queue
        self.onCommit = onCommit
    }

    public var hasPendingSaves: Bool { !pendingByItem.isEmpty }

    public func hasPendingSave(for itemId: UUID) -> Bool {
        pendingByItem[itemId] != nil
    }

    public func pendingSave(for itemId: UUID) -> PendingSave? {
        pendingByItem[itemId]
    }

    public func schedule(
        itemId: UUID,
        text: String,
        format: NoteFormatDocument? = nil,
        noteState: NoteEditorState
    ) {
        timersByItem[itemId]?.cancel()
        generationCounter &+= 1
        let gen = generationCounter
        let entry = PendingSave(itemId: itemId, text: text, format: format, noteState: noteState, generation: gen)
        pendingByItem[itemId] = entry

        let work = DispatchWorkItem { [weak self] in
            self?.commitIfCurrent(itemId: itemId, expectedGeneration: gen)
        }
        timersByItem[itemId] = work
        queue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Retains the latest unsaved content after an immediate save failure without arming a noisy retry timer.
    public func retainFailedSave(
        itemId: UUID,
        text: String,
        format: NoteFormatDocument? = nil,
        noteState: NoteEditorState
    ) {
        timersByItem[itemId]?.cancel()
        timersByItem.removeValue(forKey: itemId)
        generationCounter &+= 1
        let gen = generationCounter
        pendingByItem[itemId] = PendingSave(itemId: itemId, text: text, format: format, noteState: noteState, generation: gen)
    }

    /// Synchronously commits all pending saves strictly ONCE and cancels all pending timers.
    /// Returns `true` only if every pending save succeeded; failed entries remain pending for retry.
    @discardableResult
    public func flushAll(skipping skippedItemIds: Set<UUID> = []) -> Bool {
        let snapshot = Array(pendingByItem.values)
        for (_, timer) in timersByItem {
            timer.cancel()
        }
        timersByItem.removeAll()

        var allSucceeded = true
        for entry in snapshot {
            guard let current = pendingByItem[entry.itemId], current.generation == entry.generation else {
                continue
            }
            if skippedItemIds.contains(entry.itemId) {
                allSucceeded = false
                continue
            }
            let succeeded = onCommit(current)
            if succeeded {
                if pendingByItem[entry.itemId]?.generation == current.generation {
                    pendingByItem.removeValue(forKey: entry.itemId)
                }
            } else {
                allSucceeded = false
            }
        }
        return allSucceeded
    }

    /// Cancels all pending saves without committing (e.g., before restoring a backup).
    public func cancelAll() {
        for (_, timer) in timersByItem {
            timer.cancel()
        }
        timersByItem.removeAll()
        pendingByItem.removeAll()
    }

    public func cancel(itemId: UUID) {
        timersByItem[itemId]?.cancel()
        timersByItem.removeValue(forKey: itemId)
        pendingByItem.removeValue(forKey: itemId)
    }

    private func commitIfCurrent(itemId: UUID, expectedGeneration: UInt64) {
        guard let current = pendingByItem[itemId], current.generation == expectedGeneration else {
            return
        }
        timersByItem.removeValue(forKey: itemId)
        let succeeded = onCommit(current)
        if succeeded {
            if pendingByItem[itemId]?.generation == current.generation {
                pendingByItem.removeValue(forKey: itemId)
            }
        }
    }
}
