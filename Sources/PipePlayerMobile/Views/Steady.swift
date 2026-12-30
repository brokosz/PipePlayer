#if os(iOS)
import SwiftUI

/// Redraws only when `value` changes. The engine publishes its clock 30 times
/// a second, and an open menu, a swiped row or a drag redrawn that often
/// ignores the finger. `content` must draw from `value` alone.
struct Steady<Value: Equatable & Sendable, Content: View>: View {
    private let value: Value
    private let content: (Value) -> Content

    init(_ value: Value, @ViewBuilder content: @escaping (Value) -> Content) {
        self.value = value
        self.content = content
    }

    var body: some View { Held(value: value, content: content).equatable() }

    private struct Held: View, Equatable {
        let value: Value
        let content: (Value) -> Content

        var body: some View { content(value) }

        nonisolated static func == (a: Self, b: Self) -> Bool { a.value == b.value }
    }
}
#endif
