import Foundation

public struct CueLockFlags: OptionSet, Sendable, Codable, Hashable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    public static let text = Self(rawValue: 1 << 0)
    public static let startTime = Self(rawValue: 1 << 1)
    public static let endTime = Self(rawValue: 1 << 2)
    public static let timing: Self = [.startTime, .endTime]
    public static let all: Self = [.text, .startTime, .endTime]

    /// Check the final values, after snapping and minimum-duration clamps.
    public func permits(text: Bool = false, start: Bool = false, end: Bool = false,
                        structural: Bool = false) -> Bool {
        if structural { return isDisjoint(with: .all) }
        return (!text || canMutateText) && (!start || canMutateStart) && (!end || canMutateEnd)
    }

    public var canMutateText: Bool { !contains(.text) }
    public var canMutateStart: Bool { !contains(.startTime) }
    public var canMutateEnd: Bool { !contains(.endTime) }
    public var canMutateTiming: Bool { canMutateStart && canMutateEnd }

    public var isTextLocked: Bool { contains(.text) }
    public var isTimingLocked: Bool { contains(.startTime) || contains(.endTime) }

    /// Persisted `Int` bridge for SwiftData (`SubtitleCue.cueLocksRawValue`) and `SubCompareRow.cueLocksRawValue`.
    public var intRawValue: Int { Int(rawValue) }

    public init(intRawValue: Int) {
        let clamped = UInt8(clamping: max(0, intRawValue)) & Self.all.rawValue
        self.init(rawValue: clamped)
    }
}

public struct MutableCueRecord: Sendable, Equatable, Identifiable {
    public let id: UUID
    public var startMs: Int
    public var endMs: Int
    public var text: String
    public var secondaryText: String?
    public var speakerLabel: String?
    public var zone: ZoneKind
    public var isTypeset: Bool
    public var isNoise: Bool
    public var isVerified: Bool
    public var textApproved: Bool
    public var timingApproved: Bool
    public var locks: CueLockFlags

    public init(
        id: UUID = UUID(), startMs: Int, endMs: Int, text: String,
        secondaryText: String? = nil, speakerLabel: String? = nil, zone: ZoneKind = .bottom,
        isTypeset: Bool = false, isNoise: Bool = false, isVerified: Bool = false,
        textApproved: Bool = false, timingApproved: Bool = false, locks: CueLockFlags = []
    ) {
        self.id = id
        self.startMs = startMs
        self.endMs = endMs
        self.text = text
        self.secondaryText = secondaryText
        self.speakerLabel = speakerLabel
        self.zone = zone
        self.isTypeset = isTypeset
        self.isNoise = isNoise
        self.isVerified = isVerified
        self.textApproved = textApproved
        self.timingApproved = timingApproved
        self.locks = locks
    }
}

public enum CueMutationOperation: Sendable, Equatable {
    case replaceText(id: UUID, text: String)
    case updateTiming(id: UUID, startMs: Int? = nil, endMs: Int? = nil)
    case split(id: UUID, atMs: Int, firstText: String, secondText: String, secondID: UUID = UUID())
    case merge(firstID: UUID, secondID: UUID)
    case delete(id: UUID)
    case insert(MutableCueRecord, at: Int)
    case setSpeaker(id: UUID, label: String?)
    case setApproval(id: UUID, text: Bool? = nil, timing: Bool? = nil)
    case batch([CueMutationOperation])
}

public enum CueMutationError: Error, Equatable, Sendable {
    case invalidTiming(UUID)
    case duplicateID(UUID)
    case missingCue(UUID)
    case invalidIndex(Int)
    case nonAdjacentMerge
}

public struct CueMutationTransaction: Sendable, Equatable {
    public let beforeSnapshot: [MutableCueRecord]
    public let afterSnapshot: [MutableCueRecord]
    public let changedCueIDs: Set<UUID>
    public let skippedLockedCueIDs: Set<UUID>

    /// Undo and redo never re-run a split or re-evaluate a lock against a different state.
    public var inverse: Self {
        Self(beforeSnapshot: afterSnapshot, afterSnapshot: beforeSnapshot,
             changedCueIDs: changedCueIDs, skippedLockedCueIDs: skippedLockedCueIDs)
    }
}

public enum CueMutationEngine: Sendable {
    public static func apply(
        _ operation: CueMutationOperation, to cues: [MutableCueRecord], respectLocks: Bool = true
    ) throws -> CueMutationTransaction {
        var before: [UUID: MutableCueRecord] = [:]
        for cue in cues {
            try validate(cue)
            guard before.updateValue(cue, forKey: cue.id) == nil else { throw CueMutationError.duplicateID(cue.id) }
        }
        var edit = Edit(rows: cues, respectLocks: respectLocks)
        try edit.perform(operation)
        var changed = Set<UUID>()
        for cue in edit.rows where before.removeValue(forKey: cue.id) != cue { changed.insert(cue.id) }
        changed.formUnion(before.keys)
        return CueMutationTransaction(beforeSnapshot: cues, afterSnapshot: edit.rows,
                                      changedCueIDs: changed, skippedLockedCueIDs: edit.skipped)
    }

    private static func validate(_ cue: MutableCueRecord) throws {
        guard cue.startMs >= 0, cue.startMs < cue.endMs else { throw CueMutationError.invalidTiming(cue.id) }
    }

    private struct Edit {
        var rows: [MutableCueRecord]
        let respectLocks: Bool
        var skipped: Set<UUID> = []

        func index(_ id: UUID) throws -> Int {
            guard let index = rows.firstIndex(where: { $0.id == id }) else { throw CueMutationError.missingCue(id) }
            return index
        }

        mutating func blocked(_ index: Int, by fields: CueLockFlags) -> Bool {
            guard respectLocks, !rows[index].locks.isDisjoint(with: fields) else { return false }
            skipped.insert(rows[index].id)
            return true
        }

        mutating func perform(_ operation: CueMutationOperation) throws {
            switch operation {
            case let .batch(operations):
                for item in operations { try perform(item) }
            case let .insert(cue, at):
                guard (0...rows.count).contains(at) else { throw CueMutationError.invalidIndex(at) }
                guard !rows.contains(where: { $0.id == cue.id }) else { throw CueMutationError.duplicateID(cue.id) }
                try validate(cue)
                rows.insert(cue, at: at)
            case let .delete(id):
                let i = try index(id)
                if !blocked(i, by: .all) { rows.remove(at: i) }
            case let .replaceText(id, text):
                let i = try index(id)
                if !blocked(i, by: .text) { rows[i].text = text }
            case let .setSpeaker(id, label):
                let i = try index(id)
                if !blocked(i, by: .text) { rows[i].speakerLabel = label }
            case let .setApproval(id, text, timing):
                // Approving a locked field does not change the field itself.
                let i = try index(id)
                if let text { rows[i].textApproved = text }
                if let timing { rows[i].timingApproved = timing }
            case let .updateTiming(id, start, end):
                let i = try index(id)
                var updated = rows[i]
                var fields: CueLockFlags = []
                if let start, start != updated.startMs { fields.insert(.startTime); updated.startMs = start }
                if let end, end != updated.endMs { fields.insert(.endTime); updated.endMs = end }
                guard !blocked(i, by: fields) else { return }
                try validate(updated)
                rows[i] = updated
            case let .split(id, at, firstText, secondText, secondID):
                let i = try index(id)
                guard !blocked(i, by: [.text, .endTime]) else { return }
                let source = rows[i]
                guard source.startMs < at, at < source.endMs else { throw CueMutationError.invalidTiming(id) }
                let second = MutableCueRecord(
                    id: secondID, startMs: at, endMs: source.endMs, text: secondText,
                    secondaryText: source.secondaryText, speakerLabel: source.speakerLabel, zone: source.zone,
                    isTypeset: source.isTypeset, isNoise: source.isNoise, isVerified: source.isVerified,
                    textApproved: source.textApproved, timingApproved: source.timingApproved, locks: source.locks
                )
                try perform(.insert(second, at: i + 1))
                rows[i].endMs = at
                rows[i].text = firstText
            case let .merge(firstID, secondID):
                let i = try index(firstID)
                let j = try index(secondID)
                guard j == i + 1 else { throw CueMutationError.nonAdjacentMerge }
                let first = rows[i], second = rows[j]
                let start = min(first.startMs, second.startMs)
                let end = max(first.endMs, second.endMs)
                var fields: CueLockFlags = .text
                if start != first.startMs { fields.insert(.startTime) }
                if end != first.endMs { fields.insert(.endTime) }
                let firstBlocked = blocked(i, by: fields)
                guard !blocked(j, by: .all), !firstBlocked else { return }
                rows[i].startMs = start
                rows[i].endMs = end
                rows[i].text = [first.text, second.text].joined(separator: "\n")
                let secondary = [first.secondaryText, second.secondaryText].compactMap { $0 }
                rows[i].secondaryText = secondary.isEmpty ? nil : secondary.joined(separator: "\n")
                rows.remove(at: j)
            }
        }
    }
}
