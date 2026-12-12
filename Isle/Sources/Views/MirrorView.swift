import AVFoundation
import SwiftUI

/// The camera, to check how you look before a call, with an optional ring light: the
/// notch around the picture glows white to light your face.
struct MirrorView: View {
    let model: NotchModel

    var body: some View {
        let prefs = model.prefs
        let camera = model.camera
        let ring = prefs.ringLight
        ZStack {
            if ring {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(Self.ringColor(warmth: prefs.ringLightWarmth).opacity(0.2 + 0.8 * prefs.ringLightBrightness))
                    .transition(.opacity)
            }
            picture(camera)
                .clipShape(RoundedRectangle(cornerRadius: ring ? 14 : 18, style: .continuous))
                .padding(ring ? 22 : 0)
        }
        .overlay(alignment: .bottom) {
            MirrorControls(prefs: prefs)
                .padding(.bottom, ring ? 32 : 10)
        }
        .animation(Motion.standard, value: ring)
        .onAppear { camera.start() }
        .onDisappear { camera.stop() }
    }

    @ViewBuilder
    private func picture(_ camera: CameraMirror) -> some View {
        ZStack {
            Color(white: 0.07)
            switch camera.state {
            case .running:
                CameraPreview(layer: camera.preview, mirrored: model.prefs.mirrorFlip)
                    .transition(.opacity)
            case .idle, .starting:
                ProgressView().controlSize(.small)
            case .denied:
                VStack(spacing: 8) {
                    Image(systemName: "video.slash.fill")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(.white.opacity(0.5))
                    Text("\(AppInfo.name) can't use the camera")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                    Button("Open Privacy Settings") { camera.openPrivacySettings() }
                        .buttonStyle(PillButtonStyle())
                }
            case .failed:
                VStack(spacing: 8) {
                    Image(systemName: "video.badge.exclamationmark")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(.white.opacity(0.5))
                    Text("The camera didn't start")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                    Button("Try Again") { camera.retry() }
                        .buttonStyle(PillButtonStyle())
                }
            case .noCamera:
                Label("No camera found", systemImage: "video.slash.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
        .animation(Motion.standard, value: camera.state)
    }

    /// From cool daylight white to a warm, tungsten-like white.
    static func ringColor(warmth: Double) -> Color {
        let w = min(1, max(0, warmth))
        return Color(red: 1, green: 1 - 0.16 * w, blue: 1 - 0.36 * w)
    }
}

private struct MirrorControls: View {
    @Bindable var prefs: Preferences

    var body: some View {
        HStack(spacing: 2) {
            PlayerButton(symbol: prefs.ringLight ? "lightbulb.fill" : "lightbulb", size: 13, isActive: prefs.ringLight) {
                prefs.ringLight.toggle()
            }
            .help(prefs.ringLight ? "Turn off the ring light" : "Turn on the ring light")
            .accessibilityLabel("Ring light")
            if prefs.ringLight {
                Image(systemName: "sun.min.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
                    .padding(.leading, 4)
                ScrubBar(value: prefs.ringLightBrightness, tint: .white,
                         onChange: { prefs.ringLightBrightness = max(0.05, $0) },
                         onCommit: { prefs.ringLightBrightness = max(0.05, $0) })
                    .frame(width: 90)
                    .help("Brightness")
                Image(systemName: "sun.max.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
                    .padding(.trailing, 4)
                PlayerButton(symbol: "thermometer.medium", size: 12) {
                    prefs.ringLightWarmth = prefs.ringLightWarmth > 0.5 ? 0 : (prefs.ringLightWarmth > 0.1 ? 1 : 0.35)
                }
                .help("Cooler or warmer light")
                .accessibilityLabel("Light warmth")
            }
            PlayerButton(symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right", size: 12, isActive: prefs.mirrorFlip) {
                prefs.mirrorFlip.toggle()
            }
            .help(prefs.mirrorFlip ? "Show as others see you" : "Show as a mirror")
            .accessibilityLabel("Mirror the picture")
        }
        .padding(.horizontal, 6)
        .background(Capsule().fill(.black.opacity(0.6)))
        .environment(\.colorScheme, .dark)
        .animation(Motion.standard, value: prefs.ringLight)
    }
}

/// The capture session's own preview layer: the window server draws the frames, and
/// SwiftUI only lays it out. The layer lives with the camera, so it's attached to the
/// session before the session starts; the view only hosts it.
struct CameraPreview: NSViewRepresentable {
    let layer: AVCaptureVideoPreviewLayer
    var mirrored: Bool

    func makeNSView(context: Context) -> CameraPreviewView {
        CameraPreviewView(preview: layer)
    }

    func updateNSView(_ view: CameraPreviewView, context: Context) {
        view.mirrored = mirrored
    }
}

final class CameraPreviewView: NSView {
    private let preview: AVCaptureVideoPreviewLayer

    var mirrored = true {
        didSet { if mirrored != oldValue { needsLayout = true } }
    }

    init(preview: AVCaptureVideoPreviewLayer) {
        self.preview = preview
        super.init(frame: .zero)
        wantsLayer = true
        preview.removeFromSuperlayer()
        layer?.addSublayer(preview)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        preview.bounds = bounds
        preview.position = CGPoint(x: bounds.midX, y: bounds.midY)
        preview.setAffineTransform(mirrored ? CGAffineTransform(scaleX: -1, y: 1) : .identity)
        CATransaction.commit()
    }
}
