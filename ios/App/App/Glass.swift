import SwiftUI

/* Apple's Liquid Glass where the system has it (iOS 26 and later), and the
   nearest blur material before that, so every control floats the same way
   on every iPad the app supports. Tints are the app's own blue and green. */

enum Theme {
    static let blue = MissionsPalette.hex(0x1f7ad0)
    static let green = MissionsPalette.hex(0x24935a)
}

/// How much of the bottom the floating tab bar covers; screens keep their last
/// rows and their own controls clear of it while drawing their content beneath.
private struct TabBarInsetKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }
extension EnvironmentValues {
    var tabBarInset: CGFloat {
        get { self[TabBarInsetKey.self] }
        set { self[TabBarInsetKey.self] = newValue }
    }
}

private struct ClearOfTabBar: ViewModifier {
    @Environment(\.tabBarInset) private var inset
    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: inset) }
    }
}

private struct AboveTabBar: ViewModifier {
    @Environment(\.tabBarInset) private var inset
    func body(content: Content) -> some View { content.padding(.bottom, inset) }
}

extension View {
    /// For a scroll view running under the tab bar: its content can scroll clear of it.
    func clearOfTabBar() -> some View { modifier(ClearOfTabBar()) }
    /// For controls pinned to the bottom: they sit above the tab bar.
    func aboveTabBar() -> some View { modifier(AboveTabBar()) }

    /// A glass surface behind the view, in `shape`, optionally tinted; interactive glass reacts to touch.
    @ViewBuilder
    func glass<S: Shape>(in shape: S, tint: Color? = nil, interactive: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(Self.glassStyle(tint: tint, interactive: interactive), in: shape)
        } else {
            self.background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    if let tint { shape.fill(tint.opacity(0.75)) }
                    shape.stroke(.white.opacity(0.18), lineWidth: 0.5)
                }
            }
        }
    }

    @available(iOS 26.0, *)
    private static func glassStyle(tint: Color?, interactive: Bool) -> Glass {
        var g = Glass.regular
        if let tint { g = g.tint(tint) }
        if interactive { g = g.interactive() }
        return g
    }

    /// Apple's own glass button, shaped for a square tile (iOS 26); before that, a bordered square.
    @ViewBuilder
    func glassTile(prominent: Bool = false, tint: Color? = nil) -> some View {
        if #available(iOS 26.0, *) {
            if prominent {
                self.buttonStyle(.glassProminent).buttonBorderShape(.roundedRectangle)
                    .tint(tint ?? Theme.blue)
            } else if let tint {
                self.buttonStyle(.glass).buttonBorderShape(.roundedRectangle).tint(tint)
            } else {
                self.buttonStyle(.glass).buttonBorderShape(.roundedRectangle)
            }
        } else {
            if prominent {
                self.buttonStyle(.borderedProminent).buttonBorderShape(.roundedRectangle)
                    .tint(tint ?? Theme.blue)
            } else {
                self.buttonStyle(.bordered).buttonBorderShape(.roundedRectangle)
                    .tint(tint ?? Theme.blue)
            }
        }
    }

    /// The app's buttons: clear glass, or glass tinted the app's blue for the main action of a screen.
    @ViewBuilder
    func glassButton(prominent: Bool = false, tint: Color = Theme.blue) -> some View {
        if #available(iOS 26.0, *) {
            if prominent { self.buttonStyle(.glassProminent).tint(tint) } else { self.buttonStyle(.glass).tint(tint) }
        } else {
            if prominent { self.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(tint) }
            else { self.buttonStyle(.bordered).buttonBorderShape(.capsule).tint(tint) }
        }
    }

    /// Groups glass shapes that sit close together so they blend as one (a no-op before iOS 26).
    @ViewBuilder
    func glassGroup(spacing: CGFloat = 12) -> some View {
        if #available(iOS 26.0, *) { GlassEffectContainer(spacing: spacing) { self } } else { self }
    }
}
