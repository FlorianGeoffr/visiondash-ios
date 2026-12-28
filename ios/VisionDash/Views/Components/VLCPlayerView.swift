import SwiftUI
import UIKit

#if canImport(MobileVLCKit)
import MobileVLCKit
#endif

@MainActor
final class VLCPlayerController: NSObject, ObservableObject {
    @Published var isPlaying: Bool = false
    @Published var isBuffering: Bool = false
    @Published var errorMessage: String?
    @Published var activeTransportLabel: String = "TCP"

    private var currentURL: URL?
    private var currentUseTCP: Bool = true
    private var currentMuted: Bool = false
    private weak var attachedView: UIView?
    private var pendingRequest: (url: URL, useTCP: Bool, muted: Bool)?
    private var videoOutPollTask: Task<Void, Never>?
    private var didLogFirstFrame: Bool = false
    private var playbackGeneration: UInt64 = 0
    private var vlcLogFileHandle: FileHandle?

    #if canImport(MobileVLCKit)
    private var mediaPlayer: VLCMediaPlayer?
    #endif

    nonisolated static var vlcLogFileURL: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent("vlc-live.log")
    }

    nonisolated static func readRecentVLCLogs(maxLines: Int = 80) -> [String] {
        guard let data = try? Data(contentsOf: vlcLogFileURL), !data.isEmpty else {
            return []
        }
        let text = String(decoding: data, as: UTF8.self)
        let lines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if lines.count <= maxLines {
            return lines
        }
        return Array(lines.suffix(maxLines))
    }

    deinit {
        videoOutPollTask?.cancel()
        #if canImport(MobileVLCKit)
        mediaPlayer?.delegate = nil
        mediaPlayer?.drawable = nil
        mediaPlayer?.stop()
        mediaPlayer?.libraryInstance.loggers = []
        #endif
        try? vlcLogFileHandle?.close()
    }

    func attachDrawable(_ view: UIView) {
        attachedView = view
        #if canImport(MobileVLCKit)
        if let player = mediaPlayer, (player.drawable as? UIView) !== view {
            player.drawable = view
        }
        #endif
        if let pending = pendingRequest {
            pendingRequest = nil
            startPlayback(url: pending.url, useTCP: pending.useTCP, muted: pending.muted)
        }
    }

    func play(url: URL, useTCP: Bool, muted: Bool) {
        if currentURL == url, currentUseTCP == useTCP, (isPlaying || isBuffering) {
            setMuted(muted)
            return
        }
        startPlayback(url: url, useTCP: useTCP, muted: muted)
    }

    func forceReconnect(url: URL, useTCP: Bool, muted: Bool) {
        currentURL = nil
        startPlayback(url: url, useTCP: useTCP, muted: muted)
    }

    func setMuted(_ muted: Bool) {
        currentMuted = muted
        #if canImport(MobileVLCKit)
        mediaPlayer?.audio?.isMuted = muted
        #endif
    }

    func stop() {
        playbackGeneration &+= 1
        videoOutPollTask?.cancel()
        videoOutPollTask = nil
        pendingRequest = nil
        currentURL = nil
        didLogFirstFrame = false

        #if canImport(MobileVLCKit)
        if let player = mediaPlayer {
            player.delegate = nil
            player.drawable = nil
            if player.isPlaying || player.state == .buffering || player.state == .opening {
                player.stop()
            }
            player.libraryInstance.loggers = []
            mediaPlayer = nil
        }
        #endif
        try? vlcLogFileHandle?.close()
        vlcLogFileHandle = nil

        isPlaying = false
        isBuffering = false
    }

    private func startPlayback(url: URL, useTCP: Bool, muted: Bool) {
        playbackGeneration &+= 1
        let expectedGeneration = playbackGeneration

        videoOutPollTask?.cancel()
        videoOutPollTask = nil

        currentURL = url
        currentUseTCP = useTCP
        currentMuted = muted
        activeTransportLabel = useTCP ? "TCP" : "UDP"
        errorMessage = nil
        isBuffering = true
        isPlaying = false
        didLogFirstFrame = false

        guard let view = attachedView else {
            pendingRequest = (url, useTCP, muted)
            return
        }

        #if canImport(MobileVLCKit)
        // Detach and tear down any prior VLCMediaPlayer before creating a fresh instance
        // so asynchronous `.stopped` events from the previous stream cannot clear new state.
        if let oldPlayer = mediaPlayer {
            oldPlayer.delegate = nil
            oldPlayer.drawable = nil
            oldPlayer.stop()
            oldPlayer.libraryInstance.loggers = []
            mediaPlayer = nil
        }
        try? vlcLogFileHandle?.close()
        vlcLogFileHandle = nil

        var playerOptions: [String] = [
            "--network-caching=500",
            "--live-caching=500",
            "--rtsp-frame-buffer-size=500000"
        ]
        if useTCP {
            playerOptions.append("--rtsp-tcp")
        }

        let player = VLCMediaPlayer(options: playerOptions)

        // Attach a single VLCFileLogger (avoid multiple simultaneous loggers in MobileVLCKit 3.6).
        let logURL = Self.vlcLogFileURL
        try? Data().write(to: logURL, options: .atomic)
        if let handle = try? FileHandle(forWritingTo: logURL) {
            self.vlcLogFileHandle = handle
            let fileLogger = VLCFileLogger(fileHandle: handle)
            fileLogger.level = .debug
            player.libraryInstance.loggers = [fileLogger]
        }

        player.delegate = self
        player.drawable = view
        player.audio?.isMuted = muted

        let media = VLCMedia(url: url)
        media.addOption(":network-caching=500")
        media.addOption(":live-caching=500")
        media.addOption(":rtsp-frame-buffer-size=500000")
        if useTCP {
            media.addOption(":rtsp-tcp")
        }
        player.media = media
        self.mediaPlayer = player

        let transport = activeTransportLabel
        AppLogStore.record("Démarrage flux RTSP (\(transport)) : \(url.absoluteString)", category: "VLC")
        player.play()

        videoOutPollTask = Task { [weak self] in
            for _ in 0..<30 {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled, let self else { return }
                guard self.playbackGeneration == expectedGeneration, self.mediaPlayer === player else {
                    return
                }
                if self.checkAndMarkVideoActive(generation: expectedGeneration) && self.didLogFirstFrame {
                    return
                }
            }
        }
        #else
        isBuffering = false
        isPlaying = false
        errorMessage = "MobileVLCKit indisponible dans cette compilation."
        #endif
    }

    @discardableResult
    private func checkAndMarkVideoActive(generation: UInt64) -> Bool {
        guard generation == playbackGeneration else { return false }
        #if canImport(MobileVLCKit)
        guard let player = mediaPlayer else { return false }
        let hasFrame = player.hasVideoOut || player.videoSize != .zero || player.isPlaying
        if hasFrame {
            isBuffering = false
            isPlaying = true
            errorMessage = nil
            if !didLogFirstFrame {
                didLogFirstFrame = true
                let size = player.videoSize
                AppLogStore.record(
                    "Première image RTSP reçue (\(activeTransportLabel)) \(Int(size.width))x\(Int(size.height)) hasVideoOut=\(player.hasVideoOut)",
                    category: "VLC"
                )
            }
            return true
        }
        #endif
        return false
    }
}

#if canImport(MobileVLCKit)
extension VLCPlayerController: VLCMediaPlayerDelegate {
    nonisolated func mediaPlayerStateChanged(_ aNotification: Notification) {
        let senderID = (aNotification.object as? VLCMediaPlayer).map(ObjectIdentifier.init)
        Task { @MainActor [weak self] in
            guard let self, let player = self.mediaPlayer else { return }
            if let senderID, senderID != ObjectIdentifier(player) {
                return
            }

            let transport = self.activeTransportLabel
            let expectedGeneration = self.playbackGeneration
            switch player.state {
            case .opening, .buffering:
                if !self.isPlaying {
                    self.isBuffering = true
                }
                self.errorMessage = nil

            case .playing:
                self.isPlaying = true
                self.isBuffering = false
                self.errorMessage = nil
                self.checkAndMarkVideoActive(generation: expectedGeneration)

            case .esAdded:
                self.checkAndMarkVideoActive(generation: expectedGeneration)

            case .ended:
                self.isPlaying = false
                self.isBuffering = false
                AppLogStore.record("Flux RTSP terminé (\(transport))", category: "VLC")

            case .stopped:
                self.isPlaying = false
                self.isBuffering = false
                AppLogStore.record("État VLC : stopped (\(transport))", category: "VLC")

            case .error:
                self.isPlaying = false
                self.isBuffering = false
                self.errorMessage = "Impossible de lire le flux RTSP (\(transport)). Vérifiez le Wi-Fi de la dashcam."
                AppLogStore.record("État VLC : error (\(transport))", level: "ERROR", category: "VLC")

            case .paused:
                self.isPlaying = false
                self.isBuffering = false

            @unknown default:
                break
            }
        }
    }

    nonisolated func mediaPlayerTimeChanged(_ aNotification: Notification) {
        let senderID = (aNotification.object as? VLCMediaPlayer).map(ObjectIdentifier.init)
        Task { @MainActor [weak self] in
            guard let self, let player = self.mediaPlayer else { return }
            if let senderID, senderID != ObjectIdentifier(player) {
                return
            }
            self.checkAndMarkVideoActive(generation: self.playbackGeneration)
        }
    }
}
#endif

struct VLCPlayerView: UIViewRepresentable {
    @ObservedObject var controller: VLCPlayerController

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .black
        view.clipsToBounds = true
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.contentMode = .scaleAspectFit
        controller.attachDrawable(view)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        controller.attachDrawable(uiView)
    }
}
