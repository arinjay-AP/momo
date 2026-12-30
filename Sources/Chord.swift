/// Works out when \ and backspace are held together. Kept apart from the keyboard code so it can be tested.
/// \ is held back for a moment, then typed normally if backspace doesn't follow.
struct Chord {
    enum Action: Equatable { case pass, swallow, start, stop, typeSlash, typeSlashThenPass }
    private enum State: Equatable { case idle, waiting, talking, finishing(Int64) }

    static let slash: Int64 = 42
    static let backspace: Int64 = 51
    private var state = State.idle

    mutating func down(_ key: Int64, plain: Bool, isRepeat: Bool) -> Action {
        switch state {
        case .idle:
            guard key == Self.slash, plain, !isRepeat else { return .pass }
            state = .waiting
            return .swallow
        case .waiting:
            if key == Self.slash { return .swallow }
            if key == Self.backspace {
                state = .talking
                return .start
            }
            state = .idle
            return .typeSlashThenPass
        case .talking: return key == Self.slash || key == Self.backspace ? .swallow : .pass
        case .finishing(let last): return key == last ? .swallow : .pass
        }
    }

    mutating func up(_ key: Int64) -> Action {
        switch state {
        case .waiting where key == Self.slash:
            state = .idle
            return .typeSlash
        case .talking where key == Self.slash || key == Self.backspace:
            state = .finishing(key == Self.slash ? Self.backspace : Self.slash)
            return .stop
        case .finishing(let last) where key == last:
            state = .idle
            return .swallow
        default: return .pass
        }
    }

    /// Forgets everything. Returns true if you were talking.
    mutating func reset() -> Bool {
        let wasTalking = state == .talking
        state = .idle
        return wasTalking
    }
}
