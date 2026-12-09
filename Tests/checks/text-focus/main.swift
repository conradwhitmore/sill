import CoreGraphics
import Foundation

var passed = 0
var failed = 0

func check(_ actual: Bool?, _ expected: Bool?, _ label: String, line: Int = #line) {
    if actual == expected {
        passed += 1
    } else {
        failed += 1
        print("FAIL line \(line): \(label): got \(String(describing: actual)), expected \(String(describing: expected))")
    }
}

let composer = CGRect(x: 813, y: 1065, width: 442, height: 40)

// 1. Tap inside empty composer (placeholder AXStaticText overlay is non-editable, inside composer frame).
check(
    AppTextFocusReader.decide(
        point: CGPoint(x: 877, y: 1080),
        focused: .init(editable: true, frame: composer, unchanged: true),
        focusedNoValue: false,
        hit: .init(editable: false, interactive: false),
        wasFrontmost: true,
        isFinalAttempt: false
    ),
    true,
    "placeholder overlay inside focused composer shows keyboard"
)

// 2. Tap inside non-empty composer (hit itself is editable).
check(
    AppTextFocusReader.decide(
        point: CGPoint(x: 1013, y: 1089),
        focused: .init(editable: true, frame: composer, unchanged: true),
        focusedNoValue: false,
        hit: .init(editable: true, interactive: false),
        wasFrontmost: true,
        isFinalAttempt: false
    ),
    true,
    "editable hit inside composer shows keyboard"
)

// 3. Antigravity blank chat area tap: DOM focus stays in composer, tap is outside composer frame.
check(
    AppTextFocusReader.decide(
        point: CGPoint(x: 880, y: 793),
        focused: .init(editable: true, frame: composer, unchanged: true),
        focusedNoValue: false,
        hit: .init(editable: false, interactive: false),
        wasFrontmost: true,
        isFinalAttempt: false
    ),
    false,
    "non-blurring blank chat area hides keyboard"
)

// 4. Activating tap on blank chat area when app was not frontmost (restores stale composer focus).
check(
    AppTextFocusReader.decide(
        point: CGPoint(x: 880, y: 793),
        focused: .init(editable: true, frame: composer, unchanged: false),
        focusedNoValue: false,
        hit: .init(editable: false, interactive: false),
        wasFrontmost: false,
        isFinalAttempt: false
    ),
    false,
    "activating tap on blank area does not show keyboard"
)

// 5. Activating tap directly inside composer shows keyboard.
check(
    AppTextFocusReader.decide(
        point: CGPoint(x: 877, y: 1080),
        focused: .init(editable: true, frame: composer, unchanged: false),
        focusedNoValue: false,
        hit: .init(editable: false, interactive: false),
        wasFrontmost: false,
        isFinalAttempt: false
    ),
    true,
    "activating tap inside composer shows keyboard"
)

// 6. Clicking an interactive button (e.g. Copy) that takes focus hides keyboard.
check(
    AppTextFocusReader.decide(
        point: CGPoint(x: 826, y: 611),
        focused: .init(editable: false, frame: CGRect(x: 812, y: 599, width: 24, height: 24), unchanged: false),
        focusedNoValue: false,
        hit: .init(editable: false, interactive: true),
        wasFrontmost: true,
        isFinalAttempt: false
    ),
    false,
    "focused non-editor button hides keyboard"
)

// 7. Clicking an interactive button (e.g. Search / New Chat / Edit) in a frontmost app that moves focus to a new editor shows keyboard.
check(
    AppTextFocusReader.decide(
        point: CGPoint(x: 840, y: 160),
        focused: .init(editable: true, frame: composer, unchanged: false),
        focusedNoValue: false,
        hit: .init(editable: false, interactive: true),
        wasFrontmost: true,
        isFinalAttempt: false
    ),
    true,
    "interactive button moving focus to editor shows keyboard"
)

// 8. Clicking a toolbar button 2pt below composer that keeps focus unchanged in composer hides keyboard (zero slop for interactive hits).
check(
    AppTextFocusReader.decide(
        point: CGPoint(x: 850, y: 1107),
        focused: .init(editable: true, frame: composer, unchanged: true),
        focusedNoValue: false,
        hit: .init(editable: false, interactive: true),
        wasFrontmost: true,
        isFinalAttempt: false
    ),
    false,
    "non-blurring toolbar button just below composer hides keyboard"
)

// 9. Tapping 2pt on the non-interactive composer border keeps/shows keyboard.
check(
    AppTextFocusReader.decide(
        point: CGPoint(x: 850, y: 1063),
        focused: .init(editable: true, frame: composer, unchanged: true),
        focusedNoValue: false,
        hit: .init(editable: false, interactive: false),
        wasFrontmost: true,
        isFinalAttempt: false
    ),
    true,
    "small border slop around composer keeps keyboard"
)

// 10. Focused editor without AXFrame falls back to showing keyboard.
check(
    AppTextFocusReader.decide(
        point: CGPoint(x: 880, y: 793),
        focused: .init(editable: true, frame: nil, unchanged: true),
        focusedNoValue: false,
        hit: .init(editable: false, interactive: false),
        wasFrontmost: true,
        isFinalAttempt: false
    ),
    true,
    "missing focused frame falls back to showing keyboard"
)

// 11. No focused element (noValue) and non-editor hit: nil on initial attempt (retry), false on final attempt.
check(
    AppTextFocusReader.decide(
        point: CGPoint(x: 880, y: 793),
        focused: nil,
        focusedNoValue: true,
        hit: .init(editable: false, interactive: false),
        wasFrontmost: true,
        isFinalAttempt: false
    ),
    nil,
    "noValue on first attempt allows retry"
)
check(
    AppTextFocusReader.decide(
        point: CGPoint(x: 880, y: 793),
        focused: nil,
        focusedNoValue: true,
        hit: .init(editable: false, interactive: false),
        wasFrontmost: true,
        isFinalAttempt: true
    ),
    false,
    "noValue on final attempt with non-editor hit hides keyboard"
)

// 12. AX error (not noValue) on final attempt stays nil so keyboard is not disturbed.
check(
    AppTextFocusReader.decide(
        point: CGPoint(x: 880, y: 793),
        focused: nil,
        focusedNoValue: false,
        hit: .init(editable: false, interactive: false),
        wasFrontmost: true,
        isFinalAttempt: true
    ),
    nil,
    "AX failure stays unknown"
)

// 13. Cold renderer without focused element yet, but hit itself is an editor -> immediately true.
check(
    AppTextFocusReader.decide(
        point: CGPoint(x: 877, y: 1080),
        focused: nil,
        focusedNoValue: true,
        hit: .init(editable: true, interactive: false),
        wasFrontmost: true,
        isFinalAttempt: false
    ),
    true,
    "editable hit without focused element shows keyboard"
)

print("text-focus: \(passed) passed, \(failed) failed")
if failed > 0 { exit(1) }
