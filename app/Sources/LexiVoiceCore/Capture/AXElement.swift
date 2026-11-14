import AppKit
import ApplicationServices
import Foundation

/// Thin wrapper over AXUIElement implementing `AXNodeLike`.
public struct AXElement: AXNodeLike {
    public let ref: AXUIElement

    public init(_ ref: AXUIElement) { self.ref = ref }

    public static func application(pid: pid_t) -> AXElement {
        let e = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(e, 0.6) // never hang on a busy app
        return AXElement(e)
    }

    public static var systemWide: AXElement { AXElement(AXUIElementCreateSystemWide()) }

    public func attribute(_ name: String) -> AnyObject? {
        var v: AnyObject?
        return AXUIElementCopyAttributeValue(ref, name as CFString, &v) == .success ? v : nil
    }

    @discardableResult
    public func set(_ name: String, _ value: AnyObject) -> AXError {
        AXUIElementSetAttributeValue(ref, name as CFString, value)
    }

    public var role: String { attribute(kAXRoleAttribute) as? String ?? "" }
    public var subrole: String { attribute(kAXSubroleAttribute) as? String ?? "" }
    public var title: String { attribute(kAXTitleAttribute) as? String ?? "" }
    public var axDescription: String { attribute(kAXDescriptionAttribute) as? String ?? "" }
    public var classList: [String] { attribute("AXDOMClassList") as? [String] ?? [] }
    public var domIdentifier: String { attribute("AXDOMIdentifier") as? String ?? "" }

    public var stringValue: String {
        if let s = attribute(kAXValueAttribute) as? String { return s }
        return ""
    }

    public var url: String {
        if let u = attribute(kAXURLAttribute) as? URL { return u.absoluteString }
        if let u = attribute(kAXURLAttribute) as? NSURL { return u.absoluteString ?? "" }
        if let s = attribute(kAXURLAttribute) as? String { return s }
        return ""
    }

    public var frame: CGRect? {
        guard let posV = attribute(kAXPositionAttribute), let sizeV = attribute(kAXSizeAttribute) else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        guard CFGetTypeID(posV) == AXValueGetTypeID(), CFGetTypeID(sizeV) == AXValueGetTypeID() else { return nil }
        AXValueGetValue(posV as! AXValue, .cgPoint, &p)
        AXValueGetValue(sizeV as! AXValue, .cgSize, &s)
        return CGRect(origin: p, size: s)
    }

    public var children: [AXElement] {
        (attribute(kAXChildrenAttribute) as? [AXUIElement] ?? []).map(AXElement.init)
    }

    public var focusedWindow: AXElement? {
        if let w = attribute(kAXFocusedWindowAttribute) { return AXElement(w as! AXUIElement) }
        if let w = attribute(kAXMainWindowAttribute) { return AXElement(w as! AXUIElement) }
        return nil
    }

    public var focusedElement: AXElement? {
        attribute(kAXFocusedUIElementAttribute).map { AXElement($0 as! AXUIElement) }
    }

    public var selectedText: String { attribute(kAXSelectedTextAttribute) as? String ?? "" }

    /// Selection in web content (WebKit and Chromium): AXSelectedTextMarkerRange → AXStringForTextMarkerRange.
    public var selectedWebText: String {
        guard let range = attribute("AXSelectedTextMarkerRange") else { return "" }
        var out: AnyObject?
        guard AXUIElementCopyParameterizedAttributeValue(ref, "AXStringForTextMarkerRange" as CFString, range, &out) == .success else { return "" }
        if let s = out as? String { return s }
        if let a = out as? NSAttributedString { return a.string }
        return ""
    }

    public var parent: AXElement? { attribute(kAXParentAttribute).map { AXElement($0 as! AXUIElement) } }

    public var hashKey: Int { Int(CFHash(ref)) }
}

public enum AXPermission {
    public static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt that links to Privacy & Security › Accessibility. Never bypasses it.
    public static func request() {
        let opt = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opt)
    }

    public static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}
