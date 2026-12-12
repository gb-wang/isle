import SwiftUI

/// The script, scrolling up from just under the camera, so your eyes stay near the lens.
/// Drag it to move it; the buttons below change speed and size.
struct TeleprompterView: View {
    let model: NotchModel
    @State private var lastDrag: CGFloat?

    var body: some View {
        let teleprompter = model.teleprompter
        let prefs = model.prefs
        VStack(spacing: 6) {
            if prefs.teleprompterScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                VStack(spacing: 8) {
                    Text("No script yet")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.7))
                    Button("Write One") { model.openSettingsPane(.mirror) }
                        .buttonStyle(PillButtonStyle())
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { geometry in
                    TimelineView(.animation(minimumInterval: nil, paused: !teleprompter.isPlaying)) { context in
                        script(width: geometry.size.width)
                            .offset(y: 4 - teleprompter.offset(at: context.date))
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
                    .clipped()
                    // Sharpest near the camera, fading toward the bottom.
                    .mask(LinearGradient(stops: [
                        .init(color: .black.opacity(0.4), location: 0),
                        .init(color: .black, location: 0.08),
                        .init(color: .black, location: 0.55),
                        .init(color: .black.opacity(0.25), location: 1),
                    ], startPoint: .top, endPoint: .bottom))
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 2)
                            .onChanged { drag in
                                teleprompter.nudge(by: -(drag.translation.height - (lastDrag ?? 0)))
                                lastDrag = drag.translation.height
                            }
                            .onEnded { _ in lastDrag = nil }
                    )
                }
            }
            TeleprompterControls(model: model)
        }
    }

    private func script(width: CGFloat) -> some View {
        let size = CGFloat(model.prefs.teleprompterFontSize)
        return Text(model.prefs.teleprompterScript)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .lineSpacing(size * 0.25)
            .frame(width: width)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                model.teleprompter.contentChanged(height: height)
            }
            .scaleEffect(x: model.prefs.teleprompterFlip ? -1 : 1)
    }
}

private struct TeleprompterControls: View {
    let model: NotchModel

    var body: some View {
        let teleprompter = model.teleprompter
        let prefs = model.prefs
        HStack(spacing: 2) {
            PlayerButton(symbol: "backward.end.fill", size: 11) { teleprompter.restart() }
                .help("Back to the start")
                .accessibilityLabel("Back to the start")
            PlayerButton(symbol: teleprompter.isPlaying ? "pause.fill" : "play.fill", size: 15) { teleprompter.toggle() }
                .help(teleprompter.isPlaying ? "Pause" : "Play")
                .accessibilityLabel(teleprompter.isPlaying ? "Pause" : "Play")
                .accessibilityIdentifier("teleprompter.toggle")
                .disabled(prefs.teleprompterScript.isEmpty)

            Spacer(minLength: 8)

            PlayerButton(symbol: "tortoise.fill", size: 11) { teleprompter.changeSpeed(by: -1) }
                .help("Slower")
                .accessibilityLabel("Slower")
            Text("\(prefs.teleprompterSpeed)")
                .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(.white.opacity(0.6))
                .frame(minWidth: 22)
                .help("Speed, in points a second")
            PlayerButton(symbol: "hare.fill", size: 11) { teleprompter.changeSpeed(by: 1) }
                .help("Faster")
                .accessibilityLabel("Faster")

            Divider().frame(height: 14).overlay(.white.opacity(0.2)).padding(.horizontal, 4)

            PlayerButton(symbol: "textformat.size.smaller", size: 11) { teleprompter.changeFontSize(by: -1) }
                .help("Smaller text")
                .accessibilityLabel("Smaller text")
            PlayerButton(symbol: "textformat.size.larger", size: 11) { teleprompter.changeFontSize(by: 1) }
                .help("Larger text")
                .accessibilityLabel("Larger text")
            PlayerButton(symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right", size: 11,
                         isActive: prefs.teleprompterFlip) { prefs.teleprompterFlip.toggle() }
                .help("Mirror the text, for teleprompter glass")
                .accessibilityLabel("Mirror the text")
            PlayerButton(symbol: "pencil", size: 11) { model.openSettingsPane(.mirror) }
                .help("Edit the script")
                .accessibilityLabel("Edit the script")
        }
        .frame(height: 26)
    }
}
