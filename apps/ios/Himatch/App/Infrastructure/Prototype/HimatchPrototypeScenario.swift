import Foundation

#if DEBUG
actor HimatchPrototypeScenario {
    private var state: AppSnapshot
    /// Demo friends' own free time (invitation-hints 9.1, 10.1).
    private var friendAvailability: [UUID: [TimeIntervalRange]] = [:]
    private var availabilityVisible = true
    private let clock: @Sendable () -> Date

    /// Demo starting states. `showcase` keeps the original fixture used by the integration tests and previews.
    enum Seed: Sendable {
        case showcase
        case noFriends
        case withFriends
    }

    init(now: Date = Date(), seed: Seed = .showcase, clock: @escaping @Sendable () -> Date = { Date() }) {
        self.clock = clock
        state = Self.seed(now: now, kind: seed)
        friendAvailability = Self.friendAvailability(now: now)
    }

    nonisolated func client() -> HimatchClient {
        HimatchClient(
            load: { await self.snapshot() },
            loadAvailability: { await self.snapshot().availability },
            saveProfile: { try await self.saveProfile(name: $0, icon: $1) },
            addAvailability: { try await self.addAvailability($0) },
            removeAvailability: { await self.removeAvailability($0) },
            subtractAvailability: { range, _ in await self.subtractAvailability(range) },
            loadHostings: { let value = await self.snapshot(); return (value.hostings, value.invitations) },
            createHosting: { try await self.createHosting($0) },
            respondInvitation: { id, status, intervals, _, _ in
                try await self.respondInvitation(id: id, status: status, intervals: intervals)
            },
            cancelHosting: { id, _, _ in try await self.cancelHosting(id: id) },
            confirmHosting: { try await self.confirmHosting(id: $0) },
            acceptRequest: { await self.acceptRequest(id: $0) },
            removeFriend: { await self.removeFriend(id: $0) },
            block: { await self.block(id: $0) },
            deleteAccount: { await self.deleteAccount() }
        )
    }

    func snapshot() -> AppSnapshot { state }

    func reset(now: Date? = nil, seed: Seed = .showcase) {
        let now = now ?? clock()
        state = Self.seed(now: now, kind: seed)
        friendAvailability = Self.friendAvailability(now: now)
        availabilityVisible = true
    }

    func setAvailabilityVisible(_ visible: Bool) { availabilityVisible = visible }

    /// Mirrors `public.invitation_hints()`: per friend, the earliest overlap of at least an hour with the
    /// user's free time in the next 14 days, cut at 24 hours, skipping times with a recruiting invitation
    /// between the two. Time with a 参加OK is free for neither side.
    func hintSnapshot() -> HintSnapshot {
        let now = clock()
        let windowStart = Date(timeIntervalSinceReferenceDate: (now.timeIntervalSinceReferenceDate / 900).rounded(.up) * 900)
        let windowEnd = now.addingTimeInterval(14 * 24 * 60 * 60)
        let hour: TimeInterval = 60 * 60
        let mineFree = state.freeAvailability
        let friendFree = Dictionary(uniqueKeysWithValues: state.friends.map { friend in
            let promised = promisedTimes(of: friend.id)
            return (friend.id, (friendAvailability[friend.id] ?? []).flatMap { PromisedTimePolicy.subtract(promised, from: $0) })
        })
        let hints = state.friends.compactMap { friend -> InvitationHint? in
            let busy = recruitingRanges(with: friend.id)
            let overlaps = mineFree.flatMap { mine in
                (friendFree[friend.id] ?? []).compactMap { theirs -> TimeIntervalRange? in
                    let lower = max(mine.interval.start, theirs.start, windowStart)
                    let upper = min(mine.interval.end, theirs.end, windowEnd)
                    guard upper.timeIntervalSince(lower) >= hour else { return nil }
                    return TimeIntervalRange(start: lower, end: min(upper, lower.addingTimeInterval(24 * hour)))
                }
            }
            guard let earliest = overlaps
                .filter({ range in !busy.contains { $0.overlaps(range) } })
                .min(by: { $0.start < $1.start }) else { return nil }
            return InvitationHint(friendID: friend.id, nickname: friend.displayName, iconKey: friend.icon, range: earliest)
        }
        return HintSnapshot(
            acknowledged: true, hints: hints.sorted { $0.range.start < $1.range.start },
            friendTimes: friendFree.filter { !$0.value.isEmpty }, visibleToFriends: availabilityVisible
        )
    }

    /// What the friend accepted in the user's invitations, and what the user accepted in the friend's.
    private func promisedTimes(of friendID: UUID) -> [TimeIntervalRange] {
        let hosted = state.hostings.filter { $0.status == .recruiting }
            .flatMap(\.participants).filter { $0.friend.id == friendID }.flatMap(\.approvedIntervals)
        return hosted + state.acceptedInvitations.filter { $0.host?.id == friendID }.flatMap { $0.myInvitation?.intervals ?? [] }
    }

    private func recruitingRanges(with friendID: UUID) -> [TimeIntervalRange] {
        let hosted = state.hostings.filter { $0.status == .recruiting && $0.friends.contains { $0.id == friendID } }
        let received = state.invitations.filter {
            $0.status == .recruiting && $0.host?.id == friendID && $0.myInvitation?.status != .declined
        }
        return (hosted + received).map(\.candidateRange)
    }

    private func saveProfile(name: String, icon: String) throws -> AppSnapshot {
        let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...20).contains(normalized.count) else { throw PrototypeError.invalidDisplayName }
        state.profileName = normalized
        state.profileIcon = icon
        return state
    }

    private func addAvailability(_ slot: AvailabilitySlot) throws -> AppSnapshot {
        var lower = slot.interval.start
        var upper = slot.interval.end
        var included = Set<UUID>()
        var changed = true
        while changed {
            changed = false
            for existing in state.availability where !included.contains(existing.id) {
                if existing.interval.start <= upper && lower <= existing.interval.end {
                    included.insert(existing.id)
                    lower = min(lower, existing.interval.start)
                    upper = max(upper, existing.interval.end)
                    changed = true
                }
            }
        }
        let remaining = state.availability.filter { !included.contains($0.id) }
        try AvailabilityPolicy.validate(slot, now: Date().addingTimeInterval(-60), existing: remaining)
        state.availability = remaining + [AvailabilitySlot(
            id: slot.id,
            interval: TimeIntervalRange(id: slot.id, start: lower, end: upper),
            category: slot.category,
            visibility: slot.visibility
        )]
        state.availability.sort { $0.interval.start < $1.interval.start }
        return state
    }

    private func removeAvailability(_ id: UUID) -> AppSnapshot {
        state.availability.removeAll { $0.id == id }
        return state
    }

    private func subtractAvailability(_ range: TimeIntervalRange) -> AppSnapshot {
        var result: [AvailabilitySlot] = []
        for slot in state.availability {
            guard slot.interval.overlaps(range) else { result.append(slot); continue }
            if slot.interval.start < range.start {
                result.append(AvailabilitySlot(interval: TimeIntervalRange(start: slot.interval.start, end: range.start), category: slot.category, visibility: slot.visibility))
            }
            if range.end < slot.interval.end {
                result.append(AvailabilitySlot(interval: TimeIntervalRange(start: range.end, end: slot.interval.end), category: slot.category, visibility: slot.visibility))
            }
        }
        state.availability = result.sorted { $0.interval.start < $1.interval.start }
        return state
    }

    private func createHosting(_ draft: HostingDraft) throws -> AppSnapshot {
        guard !draft.friends.isEmpty else { throw PrototypeError.friendRequired }
        if draft.mode == .offline, draft.area == nil { throw PrototypeError.areaRequired }
        let hosting = Hosting(
            id: UUID(),
            mode: draft.mode,
            area: draft.mode == .offline ? draft.area : nil,
            category: draft.category,
            candidateRange: TimeIntervalRange(start: draft.start, end: draft.start.addingTimeInterval(draft.duration)),
            requiredDuration: draft.duration,
            friends: draft.friends,
            participants: [],
            status: .recruiting,
            activity: draft.activity
        )
        state.hostings.insert(hosting, at: 0)
        mergeHostAvailability(hosting.candidateRange, metadata: draft.availabilityMetadata)
        return state
    }

    /// Mirrors the backend: the candidate range is OR-registered into the host's own availability (ios-hosting 1.4).
    private func mergeHostAvailability(_ range: TimeIntervalRange, metadata: HostingAvailabilityMetadata?) {
        var lower = range.start
        var upper = range.end
        var included = Set<UUID>()
        var changed = true
        while changed {
            changed = false
            for slot in state.availability where !included.contains(slot.id) && slot.interval.start <= upper && lower <= slot.interval.end {
                included.insert(slot.id)
                lower = min(lower, slot.interval.start)
                upper = max(upper, slot.interval.end)
                changed = true
            }
        }
        let id = UUID()
        state.availability = state.availability.filter { !included.contains($0.id) } + [AvailabilitySlot(
            id: id,
            interval: TimeIntervalRange(id: id, start: lower, end: upper),
            category: metadata?.category,
            visibility: metadata?.visibility ?? .privateUntilAccepted
        )]
        state.availability.sort { $0.interval.start < $1.interval.start }
    }

    private func acceptInvitation(id: UUID, interval: TimeIntervalRange) throws -> AppSnapshot {
        guard let index = state.invitations.firstIndex(where: { $0.id == id }) else {
            throw PrototypeError.notFound
        }
        let me = FriendProfile(id: PrototypeIDs.me, displayName: state.profileName, icon: state.profileIcon)
        state.invitations[index].participants = [Participation(id: UUID(), friend: me, approvedIntervals: [interval])]
        return state
    }

    private func respondInvitation(id: UUID, status: HostingInvitation.Status, intervals: [TimeIntervalRange]) throws -> AppSnapshot {
        guard let index = state.invitations.firstIndex(where: { $0.id == id }) else { throw PrototypeError.notFound }
        if status == .accepted, let interval = intervals.first {
            _ = try acceptInvitation(id: id, interval: interval)
        }
        state.invitations[index].myInvitation = HostingInvitation(status: status, version: (state.invitations[index].myInvitation?.version ?? 0) + 1, intervals: status == .accepted ? intervals : nil)
        state.invitations[index].isHostedByMe = false
        return state
    }

    private func cancelHosting(id: UUID) throws -> AppSnapshot {
        guard let index = state.hostings.firstIndex(where: { $0.id == id }) else { throw PrototypeError.notFound }
        state.hostings[index].status = .cancelled
        return state
    }

    private func confirmHosting(id: UUID) throws -> AppSnapshot {
        guard let index = state.hostings.firstIndex(where: { $0.id == id }) else { throw PrototypeError.notFound }
        guard let own = state.availability.first?.interval else { throw PrototypeError.noCommonTime }
        let hosting = state.hostings[index]
        guard !hosting.participants.isEmpty else { throw PrototypeError.noParticipantResponse }
        let responseIntervals = hosting.participants.map(\.approvedIntervals)
        let candidates = HostingPolicy.commonCandidates(
            host: [own],
            responses: responseIntervals,
            requiredDuration: hosting.requiredDuration
        )
        guard let interval = candidates.first else { throw PrototypeError.noCommonTime }
        state.hostings[index].status = .confirmed
        let participants = hosting.participants.isEmpty ? Array(hosting.friends.prefix(1)) : hosting.participants.map(\.friend)
        state.plans.append(
            ConfirmedPlan(
                id: UUID(),
                hostingID: id,
                interval: TimeIntervalRange(start: interval.start, end: interval.start.addingTimeInterval(hosting.requiredDuration)),
                category: hosting.category,
                mode: hosting.mode,
                participants: participants
            )
        )
        return state
    }

    private func acceptRequest(id: UUID) -> AppSnapshot {
        guard let request = state.requests.first(where: { $0.id == id }) else { return state }
        state.requests.removeAll { $0.id == id }
        if !state.friends.contains(where: { $0.id == request.person.id }) {
            state.friends.append(request.person)
        }
        return state
    }

    private func removeFriend(id: UUID) -> AppSnapshot {
        state.friends.removeAll { $0.id == id }
        return state
    }

    /// The demo's block list for the safety effects.
    func blockedPeople() -> [BlockedPerson] {
        state.blocked.map { BlockedPerson(id: $0.id, nickname: $0.displayName, iconKey: $0.icon) }
    }

    func unblock(id: UUID) {
        state.blocked.removeAll { $0.id == id }
    }

    func safetyBlock(id: UUID) {
        _ = block(id: id)
    }

    private func block(id: UUID) -> AppSnapshot {
        if let friend = state.friends.first(where: { $0.id == id }) {
            state.blocked.append(friend)
        }
        state.friends.removeAll { $0.id == id }
        state.requests.removeAll { $0.person.id == id }
        state.hostings = state.hostings.map { hosting in
            var copy = hosting
            copy.friends.removeAll { $0.id == id }
            copy.participants.removeAll { $0.friend.id == id }
            return copy
        }
        state.plans.removeAll { $0.participants.contains(where: { $0.id == id }) }
        return state
    }

    private func deleteAccount() -> AppSnapshot {
        state.availability = []
        state.friends = []
        state.requests = []
        state.hostings = []
        state.invitations = []
        state.plans = []
        state.deletionStatus = .accepted(reference: "DEL-\(Int(Date().timeIntervalSince1970))")
        return state
    }

    /// DEBUG demo: a friend sends a request with the shared invite code (only while there are no friends).
    func simulateFriendRequest() -> AppSnapshot {
        let riku = FriendProfile(id: PrototypeIDs.riku, displayName: "りく", icon: "figure.run")
        guard state.friends.isEmpty, !state.requests.contains(where: { $0.person.id == riku.id }) else { return state }
        state.requests.append(FriendRequest(id: UUID(), person: riku, direction: .incoming))
        return state
    }

    /// DEBUG demo: the next invited friend without an answer accepts part of the host's open invitation.
    func simulateAcceptance(hostingID: UUID) -> AppSnapshot {
        guard let index = state.hostings.firstIndex(where: { $0.id == hostingID && $0.status == .recruiting }) else { return state }
        let hosting = state.hostings[index]
        guard let friend = hosting.friends.first(where: { candidate in
            !hosting.participants.contains { $0.friend.id == candidate.id }
        }) else { return state }
        let range = hosting.candidateRange
        let answered = hosting.participants.count
        let interval = ReplyChoicePolicy.presets(for: range).dropFirst(answered).first?.range
            ?? TimeIntervalRange(start: range.start, end: range.end)
        state.hostings[index].participants.append(
            Participation(id: UUID(), friend: friend, approvedIntervals: [TimeIntervalRange(start: interval.start, end: interval.end)])
        )
        state.hostings[index].version += 1
        return state
    }

    static let demoFriends = [
        FriendProfile(id: PrototypeIDs.riku, displayName: "りく", icon: "figure.run"),
        FriendProfile(id: PrototypeIDs.sakura, displayName: "さくら", icon: "leaf.fill"),
        FriendProfile(id: PrototypeIDs.yui, displayName: "ゆい", icon: "gamecontroller.fill"),
    ]

    /// りく overlaps the invitation りく sent, so only さくら and ゆい become hints in the 友達あり demo.
    private static func friendAvailability(now: Date) -> [UUID: [TimeIntervalRange]] {
        let start = AvailabilityPolicy.nextQuarterHour(after: now).addingTimeInterval(24 * 60 * 60)
        let hour: TimeInterval = 60 * 60
        return [
            PrototypeIDs.riku: [TimeIntervalRange(start: start, end: start.addingTimeInterval(2 * hour))],
            PrototypeIDs.sakura: [TimeIntervalRange(start: start.addingTimeInterval(-hour), end: start.addingTimeInterval(3 * hour))],
            PrototypeIDs.yui: [TimeIntervalRange(start: start.addingTimeInterval(hour), end: start.addingTimeInterval(4 * hour))],
        ]
    }

    private static func seed(now: Date, kind: Seed) -> AppSnapshot {
        let showcase = showcaseSeed(now: now)
        switch kind {
        case .showcase:
            return showcase
        case .noFriends:
            var snapshot = showcase
            snapshot.availability = []
            snapshot.friends = []
            snapshot.requests = []
            snapshot.hostings = []
            snapshot.invitations = []
            return snapshot
        case .withFriends:
            var snapshot = showcase
            snapshot.friends = demoFriends
            snapshot.requests = []
            snapshot.hostings = []
            snapshot.invitations = snapshot.invitations.map { invitation in
                var copy = invitation
                copy.isHostedByMe = false
                copy.host = demoFriends[0]
                copy.myInvitation = HostingInvitation(status: .pending, version: 1, intervals: nil)
                return copy
            }
            return snapshot
        }
    }

    private static func showcaseSeed(now: Date) -> AppSnapshot {
        let start = AvailabilityPolicy.nextQuarterHour(after: now).addingTimeInterval(24 * 60 * 60)
        let riku = FriendProfile(id: PrototypeIDs.riku, displayName: "りく", icon: "figure.run")
        let sakura = FriendProfile(id: PrototypeIDs.sakura, displayName: "さくら", icon: "leaf.fill")
        let yui = FriendProfile(id: PrototypeIDs.yui, displayName: "ゆい", icon: "gamecontroller.fill")
        let invitation = Hosting(
            id: PrototypeIDs.invitation,
            mode: .online,
            area: nil,
            category: .game,
            candidateRange: TimeIntervalRange(start: start, end: start.addingTimeInterval(3 * 60 * 60)),
            requiredDuration: 60 * 60,
            friends: [],
            participants: [],
            status: .recruiting
        )
        let hostingWithResponse = Hosting(
            id: PrototypeIDs.hostingWithResponse,
            mode: .offline,
            area: .discussLater,
            category: .meal,
            candidateRange: TimeIntervalRange(start: start, end: start.addingTimeInterval(3 * 60 * 60)),
            requiredDuration: 60 * 60,
            friends: [riku],
            participants: [
                Participation(
                    id: PrototypeIDs.rikuParticipation,
                    friend: riku,
                    approvedIntervals: [
                        TimeIntervalRange(
                            start: start.addingTimeInterval(30 * 60),
                            end: start.addingTimeInterval(2 * 60 * 60)
                        )
                    ]
                )
            ],
            status: .recruiting
        )
        return AppSnapshot(
            profileName: "ひまり",
            profileIcon: "sun.max.fill",
            inviteCode: InviteCode(value: "HIMA-DEMA-FRND-CXDE-2742", expiresAt: now.addingTimeInterval(7 * 24 * 60 * 60)),
            availability: [
                AvailabilitySlot(
                    interval: TimeIntervalRange(start: start, end: start.addingTimeInterval(2 * 60 * 60)),
                    category: .game
                )
            ],
            friends: [riku, sakura],
            requests: [FriendRequest(id: UUID(), person: yui, direction: .incoming)],
            hostings: [hostingWithResponse],
            invitations: [invitation],
            plans: [],
            blocked: [],
            deletionStatus: .idle
        )
    }
}

enum PrototypeIDs {
    static let me = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    static let riku = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
    static let sakura = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!
    static let yui = UUID(uuidString: "00000000-0000-0000-0000-000000000004")!
    static let invitation = UUID(uuidString: "00000000-0000-0000-0000-000000000005")!
    static let hostingWithResponse = UUID(uuidString: "00000000-0000-0000-0000-000000000006")!
    static let rikuParticipation = UUID(uuidString: "00000000-0000-0000-0000-000000000007")!
}
#endif
