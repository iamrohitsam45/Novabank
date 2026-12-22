import Foundation

/// What a screen can be showing. One value, so "loading" and "failed" cannot both be true.
enum Loadable<Value> {
    case loading
    case loaded(Value)
    case failed(String)

    var value: Value? { if case .loaded(let value) = self { value } else { nil } }
    var isLoading: Bool { if case .loading = self { true } else { false } }
    var errorMessage: String? { if case .failed(let message) = self { message } else { nil } }

    /// Reloads without blanking content that is already on screen.
    @MainActor
    mutating func finish(_ result: Result<Value, any Error>) {
        switch result {
        case .success(let value): self = .loaded(value)
        case .failure(let error) where error.isCancellation: break
        case .failure(let error): if value == nil { self = .failed(error.userMessage) }
        }
    }
}
extension Loadable: Sendable where Value: Sendable {}
extension Loadable: Equatable where Value: Equatable {}

@MainActor
func capture<Value: Sendable>(_ work: @MainActor () async throws -> Value) async -> Result<Value, any Error> {
    do { return .success(try await work()) } catch { return .failure(error) }
}
