import SwiftUI

/// A small music player for whatever is playing, in any app.
struct MediaPlayerView: View {
    let model: NotchModel

    private var nowPlaying: NowPlaying { model.nowPlaying }

    var body: some View {
        if let info = nowPlaying.info {
            player(info)
        } else {
            NothingPlayingView(isAdapterAvailable: nowPlaying.isAdapterAvailable)
        }
    }

    private var tint: Color {
        model.prefs.tintFromArtwork ? nowPlaying.artworkColor : .white
    }

    private func player(_ info: NowPlayingInfo) -> some View {
        HStack(alignment: .center, spacing: 16) {
            Button {
                nowPlaying.openPlayerApp()
                model.close()
            } label: {
                ArtworkView(image: nowPlaying.artwork, size: 100, cornerRadius: 14)
                    .overlay(alignment: .bottomTrailing) {
                        if let icon = nowPlaying.appIcon {
                            Image(nsImage: icon)
                                .resizable()
                                .frame(width: 28, height: 28)
                                .shadow(color: .black.opacity(0.5), radius: 3, y: 1)
                                .offset(x: 6, y: 6)
                        }
                    }
                    .shadow(color: tint.opacity(0.25), radius: 12)
            }
            .buttonStyle(PressScaleStyle())
            .help("Open the player")

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(info.title)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(info.subtitle.isEmpty ? " " : info.subtitle)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.55))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if nowPlaying.canFavorite {
                        FavoriteButton(isFavorite: nowPlaying.isFavorite) { nowPlaying.toggleFavorite() }
                    }
                }
                .task(id: nowPlaying.trackKey) { await nowPlaying.refreshFavorite() }
                Spacer(minLength: 6)
                PlaybackProgress(nowPlaying: nowPlaying, tint: tint)
                Spacer(minLength: 4)
                controls(info)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    private func controls(_ info: NowPlayingInfo) -> some View {
        HStack(spacing: 4) {
            PlayerButton(symbol: "shuffle", size: 12, isActive: (info.shuffleMode ?? 1) != 1) {
                nowPlaying.toggleShuffle()
            }
            .opacity(info.shuffleMode == nil ? 0 : 1)
            .disabled(info.shuffleMode == nil)

            PlayerButton(symbol: "backward.fill", size: 16) { nowPlaying.previousTrack() }
                .disabled(!info.supports(.previousTrack))
            PlayerButton(symbol: info.isPlaying ? "pause.fill" : "play.fill", size: 22) {
                nowPlaying.togglePlayPause()
            }
            PlayerButton(symbol: "forward.fill", size: 16) { nowPlaying.nextTrack() }
                .disabled(!info.supports(.nextTrack))

            PlayerButton(
                symbol: info.repeatMode == 2 ? "repeat.1" : "repeat",
                size: 12,
                isActive: (info.repeatMode ?? 1) != 1
            ) {
                nowPlaying.cycleRepeat()
            }
            .opacity(info.repeatMode == nil ? 0 : 1)
            .disabled(info.repeatMode == nil)

            Spacer(minLength: 10)
            VolumeSlider(volume: model.volume)
                .frame(width: 104)
        }
    }
}

/// Elapsed and remaining time around a scrubber you can drag to seek.
struct PlaybackProgress: View {
    let nowPlaying: NowPlaying
    let tint: Color
    @State private var scrubFraction: Double?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let duration = nowPlaying.info?.duration ?? 0
            let elapsed = scrubFraction.map { $0 * duration } ?? nowPlaying.elapsed(at: context.date)
            HStack(spacing: 8) {
                Text(Self.format(elapsed))
                    .frame(width: 36, alignment: .leading)
                ScrubBar(
                    value: duration > 0 ? elapsed / duration : 0,
                    tint: tint,
                    onChange: { scrubFraction = $0 },
                    onCommit: { fraction in
                        nowPlaying.seek(to: fraction * duration)
                        scrubFraction = nil
                    }
                )
                .disabled(duration <= 0)
                Text("-" + Self.format(max(0, duration - elapsed)))
                    .frame(width: 40, alignment: .trailing)
            }
            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
            .foregroundStyle(.white.opacity(0.5))
        }
    }

    static func format(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite else { return "0:00" }
        let total = Int(seconds.rounded(.down))
        if total >= 3600 {
            return String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
        }
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

struct VolumeSlider: View {
    let volume: VolumeController

    var body: some View {
        let level = volume.isMuted ? 0 : Double(volume.volume)
        HStack(spacing: 7) {
            Button { volume.toggleMute() } label: {
                Group {
                    if volume.isMuted {
                        Image(systemName: "speaker.slash.fill")
                    } else {
                        Image(systemName: "speaker.wave.3.fill", variableValue: level)
                    }
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.7))
                .frame(width: 18)
            }
            .buttonStyle(.plain)
            .help(volume.isMuted ? "Unmute" : "Mute")

            ScrubBar(
                value: level,
                tint: .white,
                onChange: { volume.setVolume(Float($0)) },
                onCommit: { volume.setVolume(Float($0)) }
            )
            .disabled(!volume.canSetVolume)
        }
    }
}

struct NothingPlayingView: View {
    let isAdapterAvailable: Bool

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "music.note")
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(.white.opacity(0.3))
            Text(isAdapterAvailable ? "Nothing playing" : "Can't read what's playing")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
            Button("Open Music") {
                NSWorkspace.shared.openApplication(
                    at: URL(fileURLWithPath: "/System/Applications/Music.app"),
                    configuration: NSWorkspace.OpenConfiguration()
                )
            }
            .buttonStyle(PillButtonStyle())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Adds the playing song to, or removes it from, Favorites in Music.
struct FavoriteButton: View {
    var isFavorite: Bool?
    var action: () -> Void
    @State private var isHovering = false

    private static let musicRed = Color(red: 0.98, green: 0.24, blue: 0.35)

    var body: some View {
        let favorite = isFavorite == true
        Button(action: action) {
            Image(systemName: favorite ? "star.fill" : "star")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(favorite ? Self.musicRed : .white.opacity(isHovering ? 0.85 : 0.45))
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, value: favorite)
                .frame(width: 28, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .onHover { isHovering = $0 }
        .help(favorite ? "Remove from Favorites" : "Favorite")
    }
}
