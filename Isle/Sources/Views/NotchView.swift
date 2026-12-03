import SwiftUI

extension Animation {
    static let notchOpen = Animation.spring(response: 0.42, dampingFraction: 0.8)
    static let notchClose = Animation.spring(response: 0.36, dampingFraction: 0.92)
}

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
        .animation(model.isOpen ? .notchOpen : .notchClose, value: ShapeState(key: presentation.key, metrics: metrics))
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
    static var notchContent: AnyTransition {
        .asymmetric(
            insertion: .modifier(
                active: NotchContentTransition(blur: 8, opacity: 0, scale: 0.94),
                identity: NotchContentTransition(blur: 0, opacity: 1, scale: 1)
            ).animation(.smooth(duration: 0.32).delay(0.05)),
            removal: .modifier(
                active: NotchContentTransition(blur: 6, opacity: 0, scale: 0.98),
                identity: NotchContentTransition(blur: 0, opacity: 1, scale: 1)
            ).animation(.smooth(duration: 0.14))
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
