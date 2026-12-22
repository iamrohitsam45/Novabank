import Observation

/// Bumped after anything that changes balances. Screens reload with `.task(id: revision.value)`.
@MainActor
@Observable
final class DataRevision {
    private(set) var value = 0
    func bump() { value += 1 }
}
