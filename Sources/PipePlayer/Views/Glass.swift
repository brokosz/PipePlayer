import SwiftUI
import PipePlayerCore

/// Liquid Glass on macOS 26 and later; the controls' earlier look before.
///
/// Fenced by compiler as well as OS: the glass APIs exist only in the
/// macOS 26 SDK (Xcode 26, Swift 6.2), and an older toolchain must still
/// build the app — it just gets the earlier look everywhere.
extension View {
    /// A glass button, or `fallback` before macOS 26.
    @ViewBuilder
    func glassButton<S: PrimitiveButtonStyle>(prominent: Bool = false, otherwise fallback: S) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            if prominent { buttonStyle(.glassProminent) } else { buttonStyle(.glass) }
        } else {
            buttonStyle(fallback)
        }
        #else
        buttonStyle(fallback)
        #endif
    }

    /// A glass button, or left as it is before macOS 26.
    @ViewBuilder
    func glassButton() -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) { buttonStyle(.glass) } else { self }
        #else
        self
        #endif
    }

    /// For a `.toggleStyle(.button)` toggle: tinted glass when on, clear
    /// glass when off, so on and off stay easy to tell apart. Left as it
    /// is before macOS 26.
    @ViewBuilder
    func glassToggle(isOn: Bool) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            if isOn { buttonStyle(.glassProminent) } else { buttonStyle(.glass) }
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// Groups glass controls so they render as one surface and blend where
    /// they sit close together.
    @ViewBuilder
    func glassGroup(spacing: CGFloat) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            GlassEffectContainer(spacing: spacing) { self }
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// A menu shown as a glass button, or left as it is before macOS 26.
    @ViewBuilder
    func glassMenu() -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) { menuStyle(.button).buttonStyle(.glass) } else { self }
        #else
        self
        #endif
    }
}
