import Foundation

/// A finite recovery budget; only a successful connection resets it.
public struct RetryPolicy: Sendable {
    public private(set) var attempts = 0
    public init() {}
    public mutating func nextDelay() -> Int? {
        let delays = [2, 5, 10]
        guard attempts < delays.count else { return nil }
        defer { attempts += 1 }
        return delays[attempts]
    }
    public mutating func reset() { attempts = 0 }
}
