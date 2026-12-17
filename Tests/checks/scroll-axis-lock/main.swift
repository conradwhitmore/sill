import Foundation

var passed = 0
var failed = 0

func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }

func check(_ actual: (dx: Double, dy: Double)?, _ expected: (dx: Double, dy: Double)?, _ label: String, line: Int = #line) {
    let ok: Bool
    switch (actual, expected) {
    case (nil, nil): ok = true
    case (let a?, let e?): ok = near(a.dx, e.dx) && near(a.dy, e.dy)
    default: ok = false
    }
    if ok {
        passed += 1
    } else {
        failed += 1
        print("FAIL line \(line): \(label): got \(String(describing: actual)), expected \(String(describing: expected))")
    }
}

func checkPhase(_ actual: ScrollAxisLock.Phase, _ expected: ScrollAxisLock.Phase, _ label: String, line: Int = #line) {
    if actual == expected {
        passed += 1
    } else {
        failed += 1
        print("FAIL line \(line): \(label): got \(actual), expected \(expected)")
    }
}

// 1. Predominantly horizontal thumb arc locks to X, zeroes Y, applies 1.5x gain immediately when >= 6 pt.
do {
    var lock = ScrollAxisLock()
    lock.beginGesture()
    check(lock.filterGesture(dx: 12, dy: 4), (30, 0), "first horizontal delta >= 6pt locks immediately with 2.5x gain")
    checkPhase(lock.phase, .horizontal, "phase is horizontal")
    check(lock.filterGesture(dx: 10, dy: -6), (25, 0), "subsequent vertical jitter stays zeroed")
    check(lock.endGesture(), nil, "ending decided horizontal gesture flushes nothing")
    lock.beginMomentum()
    checkPhase(lock.phase, .momentumHorizontal, "momentum after horizontal gesture stays X-locked")
    check(lock.filterMomentum(dx: 8, dy: 3), (8, 0), "horizontal momentum zeroes Y without extra gain")
    lock.reset()
    checkPhase(lock.phase, .free, "reset returns to free")
}

// 2. Small initial deltas buffer until reaching 6 pt threshold, then lock horizontally.
do {
    var lock = ScrollAxisLock()
    lock.beginGesture()
    check(lock.filterGesture(dx: 3, dy: 1), nil, "sub-threshold delta buffers")
    check(lock.filterGesture(dx: 4, dy: 1), (17.5, 0), "accumulated (7, 2) resolves to horizontal")
    checkPhase(lock.phase, .horizontal, "buffered horizontal locks")
}

// 3. Vertical scroll passes through completely untouched (including momentum).
do {
    var lock = ScrollAxisLock()
    lock.beginGesture()
    check(lock.filterGesture(dx: 2, dy: 10), (2, 10), "vertical scroll passes through untouched")
    checkPhase(lock.phase, .free, "vertical scroll stays free")
    check(lock.filterGesture(dx: -3, dy: 14), (-3, 14), "subsequent vertical deltas untouched")
    check(lock.endGesture(), nil, "ending vertical gesture flushes nothing")
    lock.beginMomentum()
    check(lock.filterMomentum(dx: 1, dy: 9), (1, 9), "vertical momentum untouched")
}

// 4. Diagonal 45-degree pan (< 1.5x horizontal ratio) stays free.
do {
    var lock = ScrollAxisLock()
    lock.beginGesture()
    check(lock.filterGesture(dx: 10, dy: 9), (10, 9), "diagonal pan stays free")
    checkPhase(lock.phase, .free, "diagonal phase is free")
}

// 5. Micro-gesture that ends before reaching 6 pt flushes buffered delta on end.
do {
    var lock = ScrollAxisLock()
    lock.beginGesture()
    check(lock.filterGesture(dx: 4, dy: 1), nil, "small horizontal nudge buffers")
    check(lock.endGesture(), (10, 0), "micro horizontal nudge flushes on end")
    lock.beginGesture()
    check(lock.filterGesture(dx: 1, dy: 3), nil, "small vertical nudge buffers")
    check(lock.endGesture(), (1, 3), "micro vertical nudge flushes untouched on end")
}

// 6. Empty gesture that never moved flushes nothing.
do {
    var lock = ScrollAxisLock()
    lock.beginGesture()
    check(lock.endGesture(), nil, "empty gesture flushes nothing")
}

print("scroll-axis-lock: \(passed) passed, \(failed) failed")
if failed > 0 { exit(1) }
