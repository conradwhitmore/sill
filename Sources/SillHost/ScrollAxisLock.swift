import CoreGraphics
import Foundation

/// Locks predominantly horizontal trackpad scroll gestures to the X axis (zeroing vertical thumb
/// jitter) and applies a modest horizontal gain so short portrait-phone swipes reliably cross
/// macOS horizontal swipe-navigation thresholds (such as Chromium/Electron HistorySwiper in
/// ChatGPT) without letting vertical page scrolling steal the gesture.
///
/// Vertical scrolls, diagonal pans, and non-phased wheel ticks pass through unchanged.
struct ScrollAxisLock {
    static let decisionThreshold: Double = 6
    static let horizontalRatio: Double = 1.5
    static let horizontalGain: Double = 2.5

    enum Phase: Equatable {
        case free
        case undecided(x: Double, y: Double)
        case horizontal
        case afterGesture(horizontal: Bool)
        case momentumHorizontal
    }

    private(set) var phase: Phase = .free

    mutating func beginGesture() {
        phase = .undecided(x: 0, y: 0)
    }

    /// Filter a live gesture delta (`dx`, `dy` in Mac points). Returns `nil` while waiting for
    /// enough initial travel (`decisionThreshold`) to tell horizontal from vertical.
    mutating func filterGesture(dx: Double, dy: Double) -> (dx: Double, dy: Double)? {
        switch phase {
        case .undecided(let ax, let ay):
            let x = ax + dx
            let y = ay + dy
            guard hypot(x, y) >= Self.decisionThreshold else {
                phase = .undecided(x: x, y: y)
                return nil
            }
            if abs(x) >= abs(y) * Self.horizontalRatio {
                phase = .horizontal
                return (x * Self.horizontalGain, 0)
            } else {
                phase = .free
                return (x, y)
            }
        case .horizontal:
            return (dx * Self.horizontalGain, 0)
        case .free, .afterGesture, .momentumHorizontal:
            return (dx, dy)
        }
    }

    /// Ends the active gesture. If a tiny gesture ended before reaching `decisionThreshold`,
    /// returns its buffered delta so micro-scrolls are not dropped.
    mutating func endGesture() -> (dx: Double, dy: Double)? {
        switch phase {
        case .undecided(let x, let y):
            let horizontal = abs(x) > 0 && abs(x) >= abs(y) * Self.horizontalRatio
            phase = .afterGesture(horizontal: horizontal)
            guard x != 0 || y != 0 else { return nil }
            return horizontal ? (x * Self.horizontalGain, 0) : (x, y)
        case .horizontal:
            phase = .afterGesture(horizontal: true)
            return nil
        case .free, .afterGesture, .momentumHorizontal:
            phase = .afterGesture(horizontal: false)
            return nil
        }
    }

    mutating func beginMomentum() {
        if case .afterGesture(horizontal: true) = phase {
            phase = .momentumHorizontal
        } else {
            phase = .free
        }
    }

    mutating func filterMomentum(dx: Double, dy: Double) -> (dx: Double, dy: Double) {
        if phase == .momentumHorizontal {
            return (dx, 0)
        }
        return (dx, dy)
    }

    mutating func reset() {
        phase = .free
    }
}
