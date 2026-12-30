import AppKit
import SwiftUI
@testable import PipePlayer
@testable import PipePlayerCore

/// Reads a window the way VoiceOver does: every element macOS would offer
/// it, with its name, value and actions.
@MainActor
struct AccessibilityTree {
    struct Element {
        let object: NSObject
        let role: String
        let label: String
        let value: String
        let actions: [String]
        let help: String
        let isIgnored: Bool
        /// Its container's role: a stepper's own arrows have no names.
        let parentRole: String

        var summary: String { "\(role) “\(label)” =\(value) \(actions) isElement=\(!isIgnored)" }

        @MainActor func increment() -> Bool { (object as AnyObject).accessibilityPerformIncrement?() ?? false }
        @MainActor func decrement() -> Bool { (object as AnyObject).accessibilityPerformDecrement?() ?? false }
        @MainActor func press() -> Bool { (object as AnyObject).accessibilityPerformPress?() ?? false }
        @MainActor func perform(_ name: String) -> Bool {
            let found: [NSAccessibilityCustomAction]? = (object as AnyObject).accessibilityCustomActions?() ?? nil
            let custom = found ?? []
            guard let action = custom.first(where: { $0.name == name }) else { return false }
            if let handler = action.handler { return handler() }
            guard let target = action.target, let selector = action.selector else { return false }
            _ = target.perform(selector, with: action)
            return true
        }
    }

    let elements: [Element]

    /// SwiftUI builds its accessibility tree only once an assistive app has
    /// asked for it; this is how VoiceOver asks.
    static func turnOn() {
        let app = NSApplication.shared
        let selector = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        if app.responds(to: selector) {
            _ = app.perform(selector, with: NSNumber(value: true), with: "AXEnhancedUserInterface")
        }
    }

    init(_ window: NSWindow) { self.init(under: window.contentView) }

    init(under root: NSView?) {
        var found: [Element] = []
        var seen = Set<ObjectIdentifier>()
        // Not as `String?`: SwiftUI's are sometimes attributed strings, and
        // bridging one crashes.
        func text(_ node: NSObject, _ name: String) -> String? {
            let selector = NSSelectorFromString(name)
            guard node.responds(to: selector), let found = node.perform(selector)?.takeUnretainedValue() else { return nil }
            return (found as? NSAttributedString)?.string ?? (found as? NSString).map { $0 as String }
        }
        // Looked up by selector: SwiftUI's own nodes answer these without
        // declaring NSAccessibilityProtocol.
        func visit(_ object: Any, depth: Int, parentRole: String) {
            guard depth < 60, let node = object as? NSObject, seen.insert(ObjectIdentifier(node)).inserted else { return }
            let ax = node as AnyObject
            let role: NSAccessibility.Role? = ax.accessibilityRole?() ?? nil
            let label = text(node, "accessibilityLabel")
            let title = text(node, "accessibilityTitle")
            let value: Any? = ax.accessibilityValue?() ?? nil
            let described = text(node, "accessibilityValueDescription")
            let custom: [NSAccessibilityCustomAction]? = ax.accessibilityCustomActions?() ?? nil
            let help = text(node, "accessibilityHelp")
            found.append(Element(
                object: node,
                role: role?.rawValue ?? "",
                label: [label, title].compactMap { $0 }.first { !$0.isEmpty } ?? "",
                value: described ?? value.map { ($0 as? NSAttributedString)?.string ?? "\($0)" } ?? "",
                actions: (custom ?? []).map(\.name),
                help: help ?? "",
                isIgnored: !(ax.isAccessibilityElement?() ?? false),
                parentRole: parentRole
            ))
            let children: [Any]? = ax.accessibilityChildren?() ?? nil
            for child in children ?? [] { visit(child, depth: depth + 1, parentRole: role?.rawValue ?? "") }
        }
        if let content = root { visit(content, depth: 0, parentRole: "") }
        elements = found
    }

    func first(_ role: NSAccessibility.Role? = nil, labelled label: String) -> Element? {
        elements.first { $0.label == label && (role == nil || $0.role == role?.rawValue) }
    }
}
