// Wake, display wake and session unlock can arrive independently or repeatedly.
// Resume only after every corresponding suspension reason has cleared.
struct SessionAvailability {
    enum Reason: Hashable { case sleep, displaySleep, inactiveSession, locked }
    private var reasons: Set<Reason> = []
    var available: Bool { reasons.isEmpty }
    mutating func set(_ reason: Reason, blocked: Bool) {
        if blocked { reasons.insert(reason) } else { reasons.remove(reason) }
    }
}
