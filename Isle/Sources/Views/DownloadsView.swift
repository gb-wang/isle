import SwiftUI

/// Ardia's downloads in the open notch: running ones with progress, pause and
/// cancel, then the ones that just finished, which open with a click.
struct DownloadsView: View {
    let downloads: ArdiaDownloads

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 6) {
                ForEach(downloads.items) { item in
                    DownloadRow(item: item, downloads: downloads)
                }
            }
        }
        .animation(.smooth(duration: 0.25), value: downloads.items.map(\.id))
    }
}

struct DownloadRow: View {
    var item: ArdiaDownload
    let downloads: ArdiaDownloads
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 10) {
            Button { if item.isFinished { downloads.open(item) } } label: {
                HStack(spacing: 10) {
                    Image(nsImage: item.icon)
                        .resizable()
                        .frame(width: 30, height: 30)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.filename)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if item.isActive {
                            LevelBar(value: item.fraction ?? 0, tint: item.paused ? Color(white: 0.5) : .downloadTint)
                                .frame(height: 4)
                        }
                        Text(DownloadText.detail(item))
                            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.5))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(item.isFinished ? "Open \(item.filename)" : "")

            HStack(spacing: 2) {
                if item.isActive {
                    PlayerButton(symbol: item.paused ? "play.fill" : "pause.fill", size: 11) { downloads.pause(item) }
                        .help(item.paused ? "Resume" : "Pause")
                    PlayerButton(symbol: "xmark", size: 11) { downloads.cancel(item) }
                        .help("Cancel")
                } else {
                    PlayerButton(symbol: "magnifyingglass", size: 11) { downloads.reveal(item) }
                        .help("Show in Finder")
                    PlayerButton(symbol: "xmark", size: 11) { downloads.dismiss(item) }
                        .help("Remove from this list")
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(.white.opacity(isHovering && item.isFinished ? 0.11 : 0.07))
        )
        .onHover { isHovering = $0 }
    }
}

enum DownloadText {
    private static let bytes: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()

    static func size(_ value: Double) -> String { bytes.string(fromByteCount: Int64(value)) }

    static func detail(_ item: ArdiaDownload) -> String {
        if item.isFinished { return "\(size(item.total > 0 ? item.total : item.received)) · Downloaded" }
        if !item.isActive { return item.state.capitalized }
        let amount = item.total > 0 ? "\(size(item.received)) of \(size(item.total))" : size(item.received)
        if item.paused { return "Paused · \(amount)" }
        var parts = [amount]
        if item.speed > 0 { parts.append("\(size(item.speed))/s") }
        if let remaining = item.remaining { parts.append(timeLeft(remaining)) }
        return parts.joined(separator: " · ")
    }

    static func timeLeft(_ seconds: Double) -> String {
        if seconds < 60 { return "\(max(1, Int(seconds.rounded()))) s left" }
        if seconds < 3600 { return "\(Int((seconds / 60).rounded())) min left" }
        return String(format: "%.1f h left", seconds / 3600)
    }

    static func percent(_ fraction: Double?) -> String? {
        fraction.map { "\(Int(($0 * 100).rounded(.down)))%" }
    }
}

/// A download on the closed notch: the file's icon on the left, progress on the right.
struct DownloadLiveView: View {
    let model: NotchModel

    var body: some View {
        let downloads = model.downloads
        let running = downloads.active
        let height = model.geometry.notchSize.height
        let wing = model.downloadWing
        let fit = WingFit(wing: wing, height: height)
        // Short of the full width the menus are close: keep the ring, drop the number.
        let showsAmount = wing >= NotchModel.fullDownloadWing(height: height)
        WingsLayout(notchWidth: model.geometry.notchSize.width, inset: fit.inset) {
            if let first = running.first {
                Image(nsImage: first.icon)
                    .resizable()
                    .frame(width: fit.content, height: fit.content)
                    .overlay(alignment: .bottomTrailing) {
                        if running.count > 1 {
                            Text("\(running.count)")
                                .font(.system(size: 8, weight: .bold).monospacedDigit())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 3)
                                .background(Capsule().fill(Color.downloadTint))
                                .offset(x: 4, y: 3)
                        }
                    }
            }
        } trailing: {
            HStack(spacing: 6) {
                if showsAmount {
                    Text(DownloadText.percent(downloads.progress)
                         ?? DownloadText.size(running.reduce(0) { $0 + $1.received }))
                        .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.9))
                        .contentTransition(.numericText(value: downloads.progress ?? 0))
                }
                if let progress = downloads.progress {
                    let ring = min(16, fit.content)
                    ProgressRing(progress: progress, tint: running.allSatisfy(\.paused) ? Color(white: 0.5) : .downloadTint, lineWidth: 2.5)
                        .frame(width: ring, height: ring)
                } else {
                    Image(systemName: "arrow.down")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color.downloadTint)
                }
            }
            .animation(.smooth(duration: 0.3), value: downloads.progress)
        }
    }
}

struct DownloadPeek: View {
    let download: DownloadActivity
    let notchWidth: CGFloat

    var body: some View {
        WingsLayout(notchWidth: notchWidth) {
            HStack(spacing: 7) {
                Image(nsImage: ArdiaDownload(id: "", filename: download.filename, state: "finished", received: 0, total: 0).icon)
                    .resizable()
                    .frame(width: 18, height: 18)
                Text(download.filename)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        } trailing: {
            HStack(spacing: 5) {
                Image(systemName: "checkmark.circle.fill")
                Text("Downloaded")
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.green)
        }
    }
}
