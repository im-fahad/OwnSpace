import AppKit
import OwnSpaceCore
import SwiftUI

/// Liquid Glass on macOS 26 and later, a frosted material before that.
extension View {
    @ViewBuilder
    func glassCard(cornerRadius: CGFloat = 20, tint: Color? = nil, interactive: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(macOS 26, *) {
            let base = tint.map { Glass.regular.tint($0.opacity(0.18)) } ?? .regular
            glassEffect(interactive ? base.interactive() : base, in: shape)
        } else {
            background(.regularMaterial, in: shape)
                .overlay(shape.strokeBorder(.white.opacity(0.12)))
        }
    }

    /// For a list that fills a glass card. A scroll bar that always shows, as it does with a mouse, would
    /// poke out of the card's rounded corners.
    func scrollBarInsideCard() -> some View {
        contentMargins(.vertical, 14, for: .scrollIndicators)
    }

    @ViewBuilder
    func glassButton(prominent: Bool = false) -> some View {
        if #available(macOS 26, *) {
            if prominent { buttonStyle(.glassProminent) } else { buttonStyle(.glass) }
        } else {
            if prominent { buttonStyle(.borderedProminent) } else { buttonStyle(.bordered) }
        }
    }
}

extension JunkCategory {
    var tint: Color {
        switch self {
        case .userCaches: .blue
        case .logs: .purple
        case .xcode: .cyan
        case .simulators: .teal
        case .packageCaches: .orange
        case .trash: .pink
        }
    }
}

/// Each screen's two-stop gradient. `PaneBackground` deepens it behind text.
enum Palette {
    /// What cleaning gives back, on the disk bar.
    static let cleanable = Color(red: 0.46, green: 0.95, blue: 0.78)

    static let smartScan = [Color(red: 0.47, green: 0.36, blue: 0.86), Color(red: 0.20, green: 0.15, blue: 0.50)]
    static let uninstaller = [Color(red: 0.36, green: 0.40, blue: 0.95), Color(red: 0.16, green: 0.15, blue: 0.45)]
    static let duplicates = [Color(red: 0.88, green: 0.54, blue: 0.10), Color(red: 0.48, green: 0.25, blue: 0.04)]
    static let photos = [Color(red: 0.26, green: 0.68, blue: 0.44), Color(red: 0.08, green: 0.33, blue: 0.22)]
    static let people = [Color(red: 0.86, green: 0.36, blue: 0.66), Color(red: 0.42, green: 0.12, blue: 0.34)]
    static let fileTypes = [Color(red: 0.36, green: 0.54, blue: 0.80), Color(red: 0.13, green: 0.23, blue: 0.40)]
    static let sources = [Color(red: 0.54, green: 0.66, blue: 0.20), Color(red: 0.22, green: 0.31, blue: 0.07)]
    static let history = [Color(red: 0.47, green: 0.49, blue: 0.60), Color(red: 0.18, green: 0.19, blue: 0.27)]
}

extension JunkCategory {
    var gradient: [Color] {
        switch self {
        case .userCaches: [Color(red: 0.24, green: 0.48, blue: 0.96), Color(red: 0.10, green: 0.22, blue: 0.55)]
        case .logs: [Color(red: 0.62, green: 0.36, blue: 0.84), Color(red: 0.28, green: 0.15, blue: 0.48)]
        case .xcode: [Color(red: 0.16, green: 0.66, blue: 0.80), Color(red: 0.06, green: 0.32, blue: 0.42)]
        case .simulators: [Color(red: 0.18, green: 0.70, blue: 0.58), Color(red: 0.06, green: 0.34, blue: 0.30)]
        case .packageCaches: [Color(red: 0.94, green: 0.52, blue: 0.30), Color(red: 0.55, green: 0.20, blue: 0.16)]
        case .trash: [Color(red: 0.90, green: 0.34, blue: 0.47), Color(red: 0.50, green: 0.13, blue: 0.25)]
        }
    }
}

/// Text and symbols that step back from the main text. The system's own secondary color is too faint
/// on the colored backgrounds: about 3:1, where small text needs 4.5:1.
///
/// Main text is pure white: see `whiteText()`.
struct QuietStyle: ShapeStyle {
    let dark: Double
    let light: Double

    func resolve(in environment: EnvironmentValues) -> Color {
        environment.colorScheme == .dark ? .white.opacity(dark) : .black.opacity(light)
    }
}

extension ShapeStyle where Self == QuietStyle {
    /// Captions, sizes and other supporting text. Use it in place of `.secondary`.
    static var quiet: QuietStyle { QuietStyle(dark: 0.9, light: 0.7) }
    /// Symbols for something that is off, such as an empty tick circle. Use it in place of `.tertiary`.
    static var faint: QuietStyle { QuietStyle(dark: 0.6, light: 0.45) }
}

extension View {
    /// Pure white for a screen's main text. The other two levels matter too: glass buttons use the
    /// second while their window is in the background. Not for a screen with dropdowns, where one that
    /// draws light would show white on white; only its heading is white.
    func whiteText() -> some View { foregroundStyle(.white, .quiet, .faint) }
}

/// The window-filling gradient behind every screen, over the see-through window so a little of
/// the desktop still shows. It blends to the next screen's colors when the selection changes.
struct PaneBackground: View {
    let colors: [Color]

    var body: some View {
        ZStack {
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                .opacity(0.88)
            RadialGradient(colors: [.white.opacity(0.08), .clear], center: .top, startRadius: 0, endRadius: 520)
            // Keeps text readable (about 4.5:1) on the light screens too, such as orange and green.
            Color.black.opacity(0.34)
        }
        .ignoresSafeArea()
        .animation(.smooth(duration: 0.5), value: colors)
    }
}

/// The big round button centered at the bottom of a screen, with an optional progress ring.
struct RoundActionButton: View {
    let title: String
    var busy = false
    var enabled = true
    let action: () -> Void
    @State private var spin = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 84, height: 84)
                .glassCard(cornerRadius: 42, interactive: true)
                .overlay {
                    Circle()
                        .strokeBorder(.white.opacity(0.35), lineWidth: 2)
                        .padding(-6)
                }
                .overlay {
                    if busy {
                        Circle()
                            .trim(from: 0, to: 0.28)
                            .stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .padding(-6)
                            .rotationEffect(.degrees(spin ? 360 : 0))
                            .onAppear {
                                withAnimation(.linear(duration: 1).repeatForever(autoreverses: false)) { spin = true }
                            }
                            .onDisappear { spin = false }
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled || busy)
        .opacity(enabled || busy ? 1 : 0.5)
        .padding(8)
    }
}

/// A round button for the toolbar. It brings its own glass, because the toolbar's would stretch over any
/// margin around it; see `withoutGlassPill()`.
struct ToolbarCircleButton: View {
    let title: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        let button = Button(action: action) {
            Label(title, systemImage: symbol)
                .labelStyle(.iconOnly)
                .font(.system(size: 16))
                // One width for every symbol, so the circles match.
                .frame(width: 16)
        }
        if #available(macOS 26, *) {
            button.buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.extraLarge)
        } else {
            button
        }
    }
}

/// A large glossy illustration: a gradient tile with a white symbol and a soft glow.
struct HeroArt: View {
    let symbol: String
    let colors: [Color]
    var size: CGFloat = 150

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                .fill(colors[0])
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                        .fill(LinearGradient(colors: [.white.opacity(0.3), .clear], startPoint: .top, endPoint: .bottom))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                        .strokeBorder(.white.opacity(0.35), lineWidth: 1)
                )
                .shadow(color: colors[1].opacity(0.6), radius: size * 0.16, y: size * 0.08)
            Image(systemName: symbol)
                .font(.system(size: size * 0.46, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
        }
        .frame(width: size, height: size)
    }
}

/// A rounded, colored tile holding an SF Symbol, like the ones in System Settings.
struct SymbolTile: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 22

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.55, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(tint.gradient, in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
    }
}

/// Makes the window see-through: the desktop and windows behind it show, blurred.
struct TranslucentWindow: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .underWindowBackground
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            window.isOpaque = false
            window.backgroundColor = .clear
        }
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

extension View {
    /// Keeps the window title for the Window menu but leaves it out of the toolbar (macOS 15 and later).
    @ViewBuilder
    func hidingToolbarTitle() -> some View {
        if #available(macOS 15, *) {
            toolbar(removing: .title)
        } else {
            self
        }
    }
}

extension ToolbarContent {
    /// Leaves out the glass pill that macOS 26 puts behind toolbar items.
    @ToolbarContentBuilder
    func withoutGlassPill() -> some ToolbarContent {
        if #available(macOS 26, *) {
            sharedBackgroundVisibility(.hidden)
        } else {
            self
        }
    }
}
