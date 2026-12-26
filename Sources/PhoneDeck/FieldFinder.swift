import ApplicationServices

/// Asks macOS accessibility whether something on screen takes typed text. Calls another app and
/// may wait for it, so keep it off the main thread.
enum FieldFinder {
    private static let system: AXUIElement = {
        let e = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(e, 0.3)
        return e
    }()
    private static let fieldRoles: Set<String> = [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole]

    static func isField(at p: CGPoint) -> Bool {
        var found: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(p.x), Float(p.y), &found) == .success else { return false }
        // A tap can land on the text or an icon inside the field.
        var element = found
        for _ in 0..<4 {
            guard let e = element else { return false }
            if isField(e) { return true }
            element = child(e, kAXParentAttribute)
        }
        return false
    }

    static func focusIsField() -> Bool {
        child(system, kAXFocusedUIElementAttribute).map(isField) ?? false
    }

    private static func isField(_ e: AXUIElement) -> Bool {
        var role: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, kAXRoleAttribute as CFString, &role) == .success else { return false }
        return (role as? String).map(fieldRoles.contains) ?? false
    }

    private static func child(_ e: AXUIElement, _ name: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, name as CFString, &value) == .success, let value,
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }
}
