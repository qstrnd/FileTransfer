/// Which devices connect without anyone tapping or accepting.
public nonisolated enum AutoConnect: String, CaseIterable, Sendable {
    /// Every device accepted before.
    case known
    /// Only devices whose code was compared on both screens.
    case trusted
    case off
}
