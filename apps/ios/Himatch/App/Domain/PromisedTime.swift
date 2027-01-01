import Foundation

/// Time with a 参加OK is not free (invitation-hints Requirement 11). The registered slots stay as they are,
/// so the time is free again once the invitation is cancelled or the answer is taken back.
/// Mirrors `private.promised_times` on the backend, which does the same for what friends see.
extension AppSnapshot {
    /// What friends accepted in the user's own invitations, and what the user accepted in received ones.
    var promisedTimes: [TimeIntervalRange] {
        let hosted = hostings
            .filter { $0.isHostedByMe && $0.status == .recruiting }
            .flatMap { $0.participants.flatMap(\.approvedIntervals) }
        return hosted + acceptedInvitations.flatMap { $0.myInvitation?.intervals ?? [] }
    }

    /// Received invitations the user answered with 参加OK and that are still open.
    var acceptedInvitations: [Hosting] {
        invitations.filter { !$0.isHostedByMe && $0.status == .recruiting && $0.myInvitation?.status == .accepted }
    }

    /// The registered free time without the promised time.
    var freeAvailability: [AvailabilitySlot] { PromisedTimePolicy.free(availability, promised: promisedTimes) }
}

enum PromisedTimePolicy {
    /// A slot no promise touches is returned as it is. A cut slot keeps its ID on the first remaining piece.
    static func free(_ slots: [AvailabilitySlot], promised: [TimeIntervalRange]) -> [AvailabilitySlot] {
        slots.flatMap { slot -> [AvailabilitySlot] in
            guard promised.contains(where: { $0.overlaps(slot.interval) }) else { return [slot] }
            return subtract(promised, from: slot.interval).enumerated().map { index, piece in
                let id = index == 0 ? slot.id : pieceID(slot.id, start: piece.start)
                return AvailabilitySlot(
                    id: id,
                    interval: TimeIntervalRange(id: id, start: piece.start, end: piece.end),
                    category: slot.category,
                    visibility: slot.visibility
                )
            }
        }
    }

    /// What is left of `range`, earliest first.
    static func subtract(_ promised: [TimeIntervalRange], from range: TimeIntervalRange) -> [TimeIntervalRange] {
        var rest: [TimeIntervalRange] = []
        var start = range.start
        for promise in promised.sorted(by: { $0.start < $1.start }) where promise.overlaps(range) {
            if start < promise.start { rest.append(TimeIntervalRange(start: start, end: promise.start)) }
            start = max(start, promise.end)
        }
        if start < range.end { rest.append(TimeIntervalRange(start: start, end: range.end)) }
        return rest
    }

    /// The same piece gets the same ID every time, so lists and the open detail keep their place.
    private static func pieceID(_ id: UUID, start: Date) -> UUID {
        var bytes = id.uuid
        let seconds = UInt64(bitPattern: Int64(start.timeIntervalSince1970))
        withUnsafeMutableBytes(of: &bytes) { buffer in
            for index in 0..<8 { buffer[8 + index] ^= UInt8(truncatingIfNeeded: seconds >> (8 * UInt64(index))) }
        }
        return UUID(uuid: bytes)
    }
}
