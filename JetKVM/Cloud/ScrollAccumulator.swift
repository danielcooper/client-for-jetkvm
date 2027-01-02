import Foundation

/// Converts continuous input into bounded HID detents without discarding sub-detent movement.
public struct ScrollAccumulator: Sendable {
    private var remainder: Double = 0
    public init() {}
    public mutating func reset() { remainder = 0 }

    public mutating func consume(_ delta: Double) -> Int8 {
        guard delta.isFinite else { reset(); return 0 }
        // A direction reversal must not first pay off leftover motion in the old direction.
        if delta * remainder < 0 { remainder = 0 }
        let total = remainder + delta
        let integral = total.rounded(.towardZero)
        remainder = total - integral
        // Drop excess bursts, rather than queueing delayed scroll after the gesture ends.
        return Int8(max(-4, min(4, integral)))
    }
}
