import ApplicationServices

enum AppTextFocusReader {
    struct Focused: Equatable {
        let editable: Bool?
        let frame: CGRect?
        let unchanged: Bool
    }

    struct Hit: Equatable {
        let editable: Bool?
        let interactive: Bool
    }

    struct Inspection {
        let editable: Bool?
        let focusedElement: AXUIElement?
        let focusedNoValue: Bool
        let summary: String
    }

    private static let interactiveRoles: Set<String> = [
        kAXButtonRole,
        kAXPopUpButtonRole,
        kAXMenuButtonRole,
        kAXMenuItemRole,
        "AXLink",
        "AXTab",
        kAXCheckBoxRole,
        kAXRadioButtonRole,
        kAXDisclosureTriangleRole,
        kAXRowRole,
        kAXCellRole,
        "AXOutlineRow",
    ]

    private static let stopAncestorRoles: Set<String> = [
        "AXWebArea",
        kAXScrollAreaRole,
        kAXWindowRole,
        kAXApplicationRole,
    ]

    private static func application(_ pid: pid_t) -> AXUIElement {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        return app
    }

    /// Some apps publish their editor only after an accessibility client requests the full tree.
    /// A setter can time out while the app builds that tree, so the focus read is the confirmation.
    static func prepare(in pid: pid_t) {
        let app = application(pid)
        let key = "AXEnhancedUserInterface" as CFString
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, key, &value) == .success,
              let enabled = value as? Bool, !enabled else { return }
        AXUIElementSetAttributeValue(app, key, kCFBooleanTrue)
    }

    static func focusedElement(in pid: pid_t) -> AXUIElement? {
        let app = application(pid)
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &raw) == .success,
              let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return (raw as! AXUIElement)
    }

    static func inspect(
        in pid: pid_t,
        at point: CGPoint,
        previousFocused: AXUIElement? = nil,
        wasFrontmost: Bool = true,
        isFinalAttempt: Bool = false
    ) -> Inspection {
        let app = application(pid)
        var raw: CFTypeRef?
        let focusedErr = AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &raw)
        let focusedEl: AXUIElement?
        let focused: Focused?
        let focusedDesc: String
        if focusedErr == .success, let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() {
            let el = raw as! AXUIElement
            focusedEl = el
            let ed = isEditor(el)
            let rect = frame(of: el)
            let unchanged = previousFocused.map { CFEqual($0, el) } ?? false
            focused = Focused(editable: ed, frame: rect, unchanged: unchanged)
            focusedDesc = describe(el, editable: ed, frame: rect, unchanged: unchanged)
        } else {
            focusedEl = nil
            focused = nil
            focusedDesc = "err(\(focusedErr.rawValue))"
        }

        // Only pay for a hit-test when focus is missing or points to an editor whose tap location matters.
        var hit: Hit?
        var hitDesc = "skipped"
        if focused == nil || focused?.editable != false {
            var hitEl: AXUIElement?
            let hitErr = AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hitEl)
            if hitErr == .success, let hitEl {
                let inspected = inspectHit(hitEl)
                hit = inspected.hit
                hitDesc = inspected.summary
            } else {
                hitDesc = "err(\(hitErr.rawValue))"
            }
        }

        let noValue = focusedErr == .noValue
        let editable = decide(
            point: point,
            focused: focused,
            focusedNoValue: noValue,
            hit: hit,
            wasFrontmost: wasFrontmost,
            isFinalAttempt: isFinalAttempt
        )
        let summary = "focused=\(focusedDesc) hit=\(hitDesc) front=\(wasFrontmost) -> \(editable.map(String.init) ?? "nil")"
        return Inspection(editable: editable, focusedElement: focusedEl, focusedNoValue: noValue, summary: summary)
    }

    /// Pure decision rule combining the focused AX element and the tapped AX element.
    /// Apps such as Electron/Chromium chat panes can keep DOM focus inside their composer when
    /// clicking non-focusable whitespace; checking the focused editor's frame and hit element
    /// lets iOS dismiss the keyboard while preserving clicks inside the editor (including
    /// placeholder overlays) and interactive buttons that intentionally move focus to an editor.
    static func decide(
        point: CGPoint,
        focused: Focused?,
        focusedNoValue: Bool,
        hit: Hit?,
        wasFrontmost: Bool,
        isFinalAttempt: Bool
    ) -> Bool? {
        if let focused {
            guard let focusedEditable = focused.editable else {
                return hit?.editable == true ? true : nil
            }
            if !focusedEditable { return false }
            if hit?.editable == true { return true }
            guard let frame = focused.frame, frame.width > 0, frame.height > 0 else { return true }
            let slop: CGFloat = (hit?.interactive == true) ? 0 : 4
            if frame.insetBy(dx: -slop, dy: -slop).contains(point) { return true }
            return wasFrontmost && !focused.unchanged && (hit?.interactive == true)
        }
        if hit?.editable == true { return true }
        if isFinalAttempt && focusedNoValue && hit?.editable == false { return false }
        return nil
    }

    private static func inspectHit(_ element: AXUIElement) -> (hit: Hit, summary: String) {
        var cur: AXUIElement? = element
        var firstRole = "?"
        var firstEditable: Bool?
        var anyEditable = false
        var anyInteractive = false
        for depth in 0..<4 {
            guard let el = cur else { break }
            let r = role(of: el)
            if depth == 0 { firstRole = r ?? "nil" }
            if let r, depth > 0, stopAncestorRoles.contains(r) { break }
            let ed = isEditor(el)
            if depth == 0 { firstEditable = ed }
            if ed == true { anyEditable = true; break }
            if let r, interactiveRoles.contains(r) { anyInteractive = true }
            var parent: CFTypeRef?
            if AXUIElementCopyAttributeValue(el, kAXParentAttribute as CFString, &parent) == .success,
               let parent, CFGetTypeID(parent) == AXUIElementGetTypeID() {
                cur = (parent as! AXUIElement)
            } else {
                cur = nil
            }
        }
        let resolvedEditable: Bool? = anyEditable ? true : firstEditable
        let hit = Hit(editable: resolvedEditable, interactive: anyInteractive)
        let summary = "\(firstRole)(ed=\(resolvedEditable.map(String.init) ?? "nil"),int=\(anyInteractive))"
        return (hit, summary)
    }

    private static func role(of element: AXUIElement) -> String? {
        AXUIElementSetMessagingTimeout(element, 0.25)
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &raw) == .success else { return nil }
        return raw as? String
    }

    private static func frame(of element: AXUIElement) -> CGRect? {
        AXUIElementSetMessagingTimeout(element, 0.25)
        var raw: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, "AXFrame" as CFString, &raw) == .success,
           let raw, CFGetTypeID(raw) == AXValueGetTypeID() {
            var rect = CGRect.zero
            if AXValueGetValue(raw as! AXValue, .cgRect, &rect), rect.width > 0, rect.height > 0 {
                return rect
            }
        }
        var posRaw: CFTypeRef?
        var sizeRaw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRaw) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRaw) == .success,
              let posRaw, CFGetTypeID(posRaw) == AXValueGetTypeID(),
              let sizeRaw, CFGetTypeID(sizeRaw) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posRaw as! AXValue, .cgPoint, &origin),
              AXValueGetValue(sizeRaw as! AXValue, .cgSize, &size),
              size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin: origin, size: size)
    }

    private static func isEditor(_ element: AXUIElement) -> Bool? {
        AXUIElementSetMessagingTimeout(element, 0.25)
        var role: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role) == .success else { return nil }
        if let role = role as? String, [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role) { return true }
        // Web contenteditable controls may report AXGroup. Editable text selections support writes.
        var editable: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, "AXEditable" as CFString, &editable) == .success,
           let editable = editable as? Bool { return editable }
        var writable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, kAXSelectedTextRangeAttribute as CFString, &writable) == .success && writable.boolValue
    }

    private static func describe(_ element: AXUIElement, editable: Bool?, frame: CGRect?, unchanged: Bool) -> String {
        let r = role(of: element) ?? "nil"
        let f = frame.map { " @\(Int($0.minX)),\(Int($0.minY)),\(Int($0.width))×\(Int($0.height))" } ?? ""
        return "\(r)(ed=\(editable.map(String.init) ?? "nil"),same=\(unchanged)\(f))"
    }
}
