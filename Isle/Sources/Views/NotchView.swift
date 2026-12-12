import SwiftUI

/// The black notch shape and whatever it currently shows. It sits at the top
/// center of a larger transparent panel and grows out of the physical notch.
struct NotchView: View {
    let model: NotchModel

    var body: some View {
        let presentation = model.presentation
        let metrics = model.metrics(for: presentation)
        let shape = NotchShape(topRadius: metrics.topRadius, bottomRadius: metrics.bottomRadius)

        ZStack(alignment: .top) {
            shape
                .fill(.black)
                .shadow(color: .black.opacity(presentation == .open ? 0.5 : 0), radius: 14, y: 6)

            ZStack(alignment: .top) {
                // Each presentation lays out at its own final size and is
                // revealed by the shape as it grows, instead of being squeezed.
                content(for: presentation)
                    .frame(width: metrics.size.width, height: metrics.size.height, alignment: .top)
                    // Lay out once at the new size; only the shape around it animates.
                    // (Animating this frame re-laid out the full calendar every frame.)
                    .animation(nil, value: metrics.size)
                    .id(presentation.key)
                    .transition(.notchContent)
            }
            .frame(width: metrics.size.width, height: metrics.size.height, alignment: .top)
            .clipShape(shape)
        }
        .frame(width: metrics.size.width, height: metrics.size.height)
        .contentShape(shape)
        .onTapGesture { model.open() }
        .contextMenu {
            Button("Settings…") { model.openSettings() }
            Divider()
            Button("Quit \(AppInfo.name)") { NSApp.terminate(nil) }
        }
        // Without a physical notch there's nothing to blend into, so hide when idle.
        .opacity(presentation == .idle && !model.geometry.hasNotch ? 0 : 1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // Also when only the size changes: the wings narrow and widen as the
        // front app's menus come and go.
        .animation(model.isOpen ? Motion.open : Motion.standard, value: ShapeState(key: presentation.key, metrics: metrics))
        .environment(\.colorScheme, .dark)
    }

    private struct ShapeState: Equatable {
        var key: String
        var metrics: NotchMetrics
    }

    @ViewBuilder
    private func content(for presentation: NotchPresentation) -> some View {
        switch presentation {
        case .idle:
            Color.clear
        case .live:
            LiveActivityView(model: model)
        case .downloading:
            DownloadLiveView(model: model)
        case .timing:
            TimerLiveView(model: model)
        case .peek(let activity):
            PeekView(activity: activity, model: model)
        case .open:
            OpenNotchView(model: model)
        }
    }
}

private struct NotchContentTransition: ViewModifier {
    var blur: CGFloat
    var opacity: Double
    var scale: CGFloat

    func body(content: Content) -> some View {
        content
            .blur(radius: blur)
            .opacity(opacity)
            .scaleEffect(scale, anchor: .top)
    }
}

extension AnyTransition {
    /// The notch's content comes in a beat behind its shape and leaves with it: it
    /// fades up from a slight blur and 96%, and fades back the same way, at one pace.
    static var notchContent: AnyTransition {
        let reduced = Motion.reduced
        return .asymmetric(
            insertion: .modifier(
                active: NotchContentTransition(blur: reduced ? 0 : 6, opacity: 0, scale: reduced ? 1 : 0.96),
                identity: NotchContentTransition(blur: 0, opacity: 1, scale: 1)
            ).animation(Motion.standard.delay(0.06)),
            removal: .modifier(
                active: NotchContentTransition(blur: reduced ? 0 : 6, opacity: 0, scale: reduced ? 1 : 0.98),
                identity: NotchContentTransition(blur: 0, opacity: 1, scale: 1)
            ).animation(Motion.standard)
        )
    }
}

/// Lays content out on either side of the physical notch.
struct WingsLayout<Leading: View, Trailing: View>: View {
    var notchWidth: CGFloat
    var inset: CGFloat
    var leading: Leading
    var trailing: Trailing

    init(
        notchWidth: CGFloat, inset: CGFloat = 16,
        @ViewBuilder leading: () -> Leading, @ViewBuilder trailing: () -> Trailing
    ) {
        self.notchWidth = notchWidth
        self.inset = inset
        self.leading = leading()
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 0) {
            leading.frame(maxWidth: .infinity, alignment: .leading)
            Color.clear.frame(width: notchWidth)
            trailing.frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, inset)
        .frame(maxHeight: .infinity)
    }
}
