import AppKit
import SwiftUI

/// What lies under the library window's pages, its sidebar and its glass: what is behind the
/// window, blurred, with the page's colour over it as solid as `Appearance` says. The glass
/// above shows what is below it, so this is what makes it look like glass.
/// Nothing at all for a solid page, which then has the system's own background.
struct WindowBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reducesTransparency
    let appearance: Appearance

    var body: some View {
        let isDark = colorScheme == .dark
        let opacity = appearance.pageOpacity(dark: isDark, reducesTransparency: reducesTransparency)
        if opacity < 1 {
            ZStack {
                BehindWindow()
                (appearance.background(dark: isDark) ?? Color(nsColor: .textBackgroundColor)).opacity(opacity)
            }
            .ignoresSafeArea()
            .accessibilityHidden(true)
        }
    }
}

/// The desktop and the windows behind this one, blurred. SwiftUI's materials blur only what is
/// in the window itself.
private struct BehindWindow: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        // Of the system's materials this one lets the most through that text can still be read on.
        view.material = .fullScreenUI
        // As it was chosen also while another app is in front, as Sonic mostly is when it plays.
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}
