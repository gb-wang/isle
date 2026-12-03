import SwiftUI

struct ArtworkView: View {
    var image: NSImage?
    var size: CGFloat
    var cornerRadius: CGFloat

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
            } else {
                LinearGradient(
                    colors: [Color(white: 0.26), Color(white: 0.14)],
                    startPoint: .top, endPoint: .bottom
                )
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.42, weight: .medium))
                    .foregroundStyle(.white.opacity(0.45))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

/// Four bars that move while music plays and rest when it's paused.
///
/// The motion is a set of repeating Core Animation keyframes, which the window
/// server plays on its own. Driving it from SwiftUI redrew the panel at the
/// display's refresh rate the whole time music played.
struct AudioBars: NSViewRepresentable {
    var isPlaying: Bool
    var color: Color
    /// Narrower than usual when the front app's menus crowd the notch.
    var width = AudioBarsView.size.width

    func makeNSView(context: Context) -> AudioBarsView {
        AudioBarsView()
    }

    func updateNSView(_ view: AudioBarsView, context: Context) {
        view.update(isPlaying: isPlaying, color: NSColor(color))
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: AudioBarsView, context: Context) -> CGSize? {
        CGSize(width: width, height: AudioBarsView.size.height)
    }
}

final class AudioBarsView: NSView {
    static let size = CGSize(width: 20, height: 16)
    private static let barWidth: CGFloat = 3
    private static let restingHeight: CGFloat = 3
    /// Heights each bar cycles through, and how long a cycle takes.
    private static let patterns: [(heights: [CGFloat], duration: CFTimeInterval)] = [
        ([5, 14, 7, 11, 4, 9, 5], 1.3),
        ([12, 6, 16, 8, 13, 7, 12], 1.1),
        ([7, 15, 5, 12, 9, 16, 7], 1.45),
        ([10, 4, 12, 6, 15, 5, 10], 1.2),
    ]

    private var bars: [CALayer] = []
    private var isAnimating = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for _ in Self.patterns {
            let bar = CALayer()
            bar.cornerRadius = Self.barWidth / 2
            bar.bounds = CGRect(x: 0, y: 0, width: Self.barWidth, height: Self.restingHeight)
            layer?.addSublayer(bar)
            bars.append(bar)
        }
        layoutBars()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override var intrinsicContentSize: NSSize { Self.size }

    override func layout() {
        super.layout()
        layoutBars()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutBars()
    }

    private func layoutBars() {
        let width = bounds.width > 0 ? bounds.width : Self.size.width
        let height = bounds.height > 0 ? bounds.height : Self.size.height
        let spacing = (width - Self.barWidth * CGFloat(bars.count)) / CGFloat(max(1, bars.count - 1))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, bar) in bars.enumerated() {
            bar.position = CGPoint(
                x: CGFloat(index) * (Self.barWidth + spacing) + Self.barWidth / 2,
                y: height / 2
            )
        }
        CATransaction.commit()
    }

    func update(isPlaying: Bool, color: NSColor) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for bar in bars {
            bar.backgroundColor = color.cgColor
        }
        CATransaction.commit()

        guard isPlaying != isAnimating else { return }
        isAnimating = isPlaying
        let now = CACurrentMediaTime()
        for (index, bar) in bars.enumerated() {
            if isPlaying {
                let pattern = Self.patterns[index]
                let animation = CAKeyframeAnimation(keyPath: "bounds.size.height")
                animation.values = pattern.heights
                animation.duration = pattern.duration
                animation.calculationMode = .cubic
                animation.repeatCount = .infinity
                animation.beginTime = now - Double(index) * 0.21
                bar.bounds.size.height = pattern.heights[0]
                bar.add(animation, forKey: "level")
            } else {
                bar.removeAnimation(forKey: "level")
                bar.bounds.size = CGSize(width: Self.barWidth, height: Self.restingHeight)
            }
        }
    }
}

/// A capsule that fills with a value from 0 to 1.
struct LevelBar: View {
    var value: Double
    var tint: Color

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.2))
                Capsule()
                    .fill(tint)
                    .frame(width: geometry.size.width * min(1, max(0, value)))
            }
        }
    }
}

/// A slim bar you can click or drag to set a value; it thickens under the pointer.
struct ScrubBar: View {
    var value: Double
    var tint: Color
    var onChange: (Double) -> Void
    var onCommit: (Double) -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var isDragging = false
    @State private var isHovering = false

    var body: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width)
            let thick = isDragging || isHovering
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.18))
                Capsule()
                    .fill(tint.opacity(isEnabled ? 1 : 0.4))
                    .frame(width: width * min(1, max(0, value)))
            }
            .frame(height: thick ? 7 : 5)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        isDragging = true
                        onChange(min(1, max(0, drag.location.x / width)))
                    }
                    .onEnded { drag in
                        isDragging = false
                        onCommit(min(1, max(0, drag.location.x / width)))
                    }
            )
            .onHover { isHovering = $0 && isEnabled }
            .animation(Motion.standard, value: thick)
        }
        .frame(height: 16)
    }
}

struct BatteryGlyph: View {
    var percent: Int
    var isCharging: Bool
    var isLowPowerMode = false

    var body: some View {
        let fraction = CGFloat(min(max(percent, 0), 100)) / 100
        HStack(spacing: 1.5) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                    .strokeBorder(.white.opacity(0.4), lineWidth: 1)
                RoundedRectangle(cornerRadius: 1.8, style: .continuous)
                    .fill(fill)
                    .frame(width: max(2, 20 * fraction), height: 8)
                    .padding(.leading, 2)
            }
            .frame(width: 24, height: 12)
            .overlay {
                if isCharging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 8, weight: .heavy))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.7), radius: 1)
                }
            }
            Capsule()
                .fill(.white.opacity(0.4))
                .frame(width: 1.5, height: 4)
        }
    }

    private var fill: Color {
        if isCharging { return .green }
        if isLowPowerMode { return .yellow }
        if percent <= 20 { return .red }
        return .white
    }
}

struct BatteryReadout: View {
    var percent: Int
    var isCharging: Bool
    var isLowPowerMode = false

    var body: some View {
        HStack(spacing: 5) {
            Text("\(percent)%")
                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.9))
                .contentTransition(.numericText(value: Double(percent)))
            BatteryGlyph(percent: percent, isCharging: isCharging, isLowPowerMode: isLowPowerMode)
        }
    }
}

/// A small button for the open notch's header: a symbol, or any label.
struct HeaderButton<Label: View>: View {
    var isSelected = false
    var help: String?
    var action: () -> Void
    var label: Label
    @State private var isHovering = false

    init(isSelected: Bool = false, help: String? = nil, action: @escaping () -> Void, @ViewBuilder label: () -> Label) {
        self.isSelected = isSelected
        self.help = help
        self.action = action
        self.label = label()
    }

    var body: some View {
        Button(action: action) {
            label
                .foregroundStyle(isSelected || isHovering ? .white : .white.opacity(0.5))
                .padding(.horizontal, 8)
                .frame(minWidth: 30, minHeight: 22)
                .background(Capsule().fill(.white.opacity(isSelected ? 0.16 : (isHovering ? 0.08 : 0))))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(help ?? "")
        .accessibilityLabel(help ?? "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

extension HeaderButton where Label == HeaderSymbol {
    init(symbol: String, isSelected: Bool = false, help: String? = nil, action: @escaping () -> Void) {
        self.init(isSelected: isSelected, help: help, action: action) { HeaderSymbol(name: symbol) }
    }
}

struct HeaderSymbol: View {
    var name: String

    var body: some View {
        Image(systemName: name)
            .font(.system(size: 12.5, weight: .semibold))
    }
}

/// The Bluetooth rune. SF Symbols has no Bluetooth logo, so it's drawn.
nonisolated struct BluetoothGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * y)
        }
        var path = Path()
        path.move(to: point(0.04, 0.27))
        path.addLine(to: point(0.96, 0.74))
        path.addLine(to: point(0.5, 1))
        path.addLine(to: point(0.5, 0))
        path.addLine(to: point(0.96, 0.26))
        path.addLine(to: point(0.04, 0.73))
        return path
    }
}

struct BluetoothIcon: View {
    var height: CGFloat = 13

    var body: some View {
        BluetoothGlyph()
            .stroke(style: StrokeStyle(lineWidth: height / 8, lineCap: .round, lineJoin: .round))
            .frame(width: height * 0.56, height: height)
    }
}

/// A ring that fills clockwise from the top.
struct ProgressRing: View {
    var progress: Double
    var tint: Color
    var lineWidth: CGFloat

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.16), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(1, max(0, progress)))
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(lineWidth / 2)
        .animation(Motion.standard, value: progress)
    }
}

extension Color {
    /// The download blue, like Safari's.
    static let downloadTint = Color(red: 0.25, green: 0.6, blue: 1)
}

struct PlayerButton: View {
    var symbol: String
    var size: CGFloat
    /// For toggles like shuffle: tinted when on. Nil for plain buttons.
    var isActive: Bool?
    var action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(foreground)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: size + 18, height: size + 14)
                .background(Circle().fill(.white.opacity(isHovering && isEnabled ? 0.1 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
        .onHover { isHovering = $0 }
    }

    private var foreground: Color {
        guard isEnabled else { return .white.opacity(0.25) }
        switch isActive {
        case .some(true): return .white
        case .some(false): return .white.opacity(0.4)
        case nil: return .white
        }
    }
}

struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

struct PillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Capsule().fill(.white.opacity(configuration.isPressed ? 0.22 : 0.13)))
    }
}
