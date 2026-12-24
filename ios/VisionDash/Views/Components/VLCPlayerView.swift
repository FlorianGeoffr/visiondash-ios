import Foundation
import SwiftUI
import UIKit

#if canImport(MobileVLCKit)
import MobileVLCKit
#endif

@MainActor
final class VLCPlayerController: NSObject, ObservableObject {
    @Published var isPlaying: Bool = false
    @Published var isBuffering: Bool = true
    @Published var errorMessage: String?
    @Published var activeTransportLabel: String = "UDP"

    private var desiredMuted: Bool = false
    private var currentURL: URL?
    private var currentUseTCP: Bool = false
    private weak var attachedView: UIView?
    private var pendingRequest: (url: URL, useTCP: Bool, muted: Bool)?
    private var watchdogTask: Task<Void, Never>?
    private var didAttemptFallback: Bool = false
    private var playbackGeneration: UInt64 = 0

    #if canImport(MobileVLCKit)
    private var lastLoggedState: VLCMediaPlayerState?

    private lazy var mediaPlayer: VLCMediaPlayer = {
        let player = VLCMediaPlayer()
        player.delegate = self
        return player
    }()

    func attachDrawable(_ view: UIView) {
        attachedView = view
        if (mediaPlayer.drawable as? UIView) !== view {
            mediaPlayer.drawable = view
        }
        if let pending = pendingRequest {
            pendingRequest = nil
            let generation = playbackGeneration
            DispatchQueue.main.async { [weak self] in
                guard let self, self.playbackGeneration == generation else { return }
                self.startPlayback(url: pending.url, useTCP: pending.useTCP, muted: pending.muted)
            }
        }
    }

    func play(url: URL, useTCP: Bool, muted: Bool) {
        desiredMuted = muted

        if attachedView != nil,
           currentURL == url,
           currentUseTCP == useTCP,
           (isPlaying || isBuffering),
           errorMessage == nil {
            setMuted(muted)
            return
        }

        didAttemptFallback = false

        guard attachedView != nil else {
            pendingRequest = (url, useTCP, muted)
            currentURL = url
            currentUseTCP = useTCP
            activeTransportLabel = useTCP ? "TCP" : "UDP"
            isPlaying = false
            isBuffering = true
            errorMessage = nil
            AppLogStore.record(
                "En attente du drawable avant lecture RTSP (\(activeTransportLabel)) : \(url.absoluteString)",
                category: "VLC"
            )
            return
        }

        pendingRequest = nil
        startPlayback(url: url, useTCP: useTCP, muted: muted)
    }

    func forceReconnect(url: URL, useTCP: Bool, muted: Bool) {
        didAttemptFallback = false
        currentURL = nil
        pendingRequest = nil
        play(url: url, useTCP: useTCP, muted: muted)
    }

    func setMuted(_ muted: Bool) {
        desiredMuted = muted
        mediaPlayer.audio?.isMuted = muted
    }

    func stop() {
        watchdogTask?.cancel()
        watchdogTask = nil
        pendingRequest = nil
        didAttemptFallback = false
        playbackGeneration &+= 1
        lastLoggedState = nil

        mediaPlayer.stop()
        mediaPlayer.media = nil
        currentURL = nil
        isPlaying = false
        isBuffering = false
    }

    private func startPlayback(url: URL, useTCP: Bool, muted: Bool) {
        watchdogTask?.cancel()
        watchdogTask = nil
        playbackGeneration &+= 1
        let generation = playbackGeneration
        lastLoggedState = nil

        if let view = attachedView, (mediaPlayer.drawable as? UIView) !== view {
            mediaPlayer.drawable = view
        }

        mediaPlayer.stop()
        currentURL = url
        currentUseTCP = useTCP
        desiredMuted = muted
        activeTransportLabel = useTCP ? "TCP" : "UDP"
        isPlaying = false
        isBuffering = true
        errorMessage = nil

        AppLogStore.record(
            "Démarrage flux RTSP (\(activeTransportLabel)) : \(url.absoluteString)",
            category: "VLC"
        )

        let media = VLCMedia(url: url)
        media.addOption(":network-caching=300")
        media.addOption(":live-caching=300")
        media.addOption(":clock-jitter=0")
        media.addOption(":rtsp-frame-buffer-size=500000")
        media.addOption(":avcodec-hw=any")
        if useTCP {
            media.addOption(":rtsp-tcp")
        }

        mediaPlayer.media = media
        mediaPlayer.audio?.isMuted = muted
        mediaPlayer.play()

        watchdogTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled, let self else { return }
            guard self.playbackGeneration == generation,
                  !self.isPlaying,
                  self.currentURL == url else {
                return
            }
            self.attemptTransportFallback(reason: "Délai de 5 s dépassé sans lecture")
        }
    }

    private func attemptTransportFallback(reason: String) {
        guard !didAttemptFallback, let url = currentURL else { return }
        didAttemptFallback = true
        let fallbackTCP = !currentUseTCP
        let fromLabel = currentUseTCP ? "TCP" : "UDP"
        let toLabel = fallbackTCP ? "TCP" : "UDP"
        AppLogStore.record(
            "\(reason) en \(fromLabel) — bascule automatique vers \(toLabel)",
            level: "WARN",
            category: "VLC"
        )
        startPlayback(url: url, useTCP: fallbackTCP, muted: desiredMuted)
    }
    #else
    func attachDrawable(_ view: UIView) {
        attachedView = view
    }

    func play(url: URL, useTCP: Bool, muted: Bool) {
        currentURL = url
        currentUseTCP = useTCP
        desiredMuted = muted
        activeTransportLabel = useTCP ? "TCP" : "UDP"
        isPlaying = false
        isBuffering = false
        errorMessage = "MobileVLCKit indisponible dans cette compilation."
    }

    func forceReconnect(url: URL, useTCP: Bool, muted: Bool) {
        didAttemptFallback = false
        play(url: url, useTCP: useTCP, muted: muted)
    }

    func setMuted(_ muted: Bool) {
        desiredMuted = muted
    }

    func stop() {
        watchdogTask?.cancel()
        watchdogTask = nil
        pendingRequest = nil
        didAttemptFallback = false
        currentURL = nil
        isPlaying = false
        isBuffering = false
    }
    #endif
}

#if canImport(MobileVLCKit)
extension VLCPlayerController: VLCMediaPlayerDelegate {
    nonisolated func mediaPlayerStateChanged(_ aNotification: Notification) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard self.currentURL != nil else { return }

            let state = self.mediaPlayer.state
            let shouldLog = (state != self.lastLoggedState)
            self.lastLoggedState = state

            switch state {
            case .opening:
                if shouldLog {
                    AppLogStore.record("État VLC : opening (\(self.activeTransportLabel))", category: "VLC")
                }
                self.isBuffering = true
                self.errorMessage = nil
            case .buffering:
                if shouldLog {
                    AppLogStore.record("État VLC : buffering (\(self.activeTransportLabel))", category: "VLC")
                }
                self.isBuffering = true
                self.errorMessage = nil
            case .playing:
                self.watchdogTask?.cancel()
                self.watchdogTask = nil
                if shouldLog {
                    AppLogStore.record("État VLC : playing (\(self.activeTransportLabel))", category: "VLC")
                }
                self.isPlaying = true
                self.isBuffering = false
                self.errorMessage = nil
                self.mediaPlayer.audio?.isMuted = self.desiredMuted
            case .paused:
                if shouldLog {
                    AppLogStore.record("État VLC : paused (\(self.activeTransportLabel))", category: "VLC")
                }
                self.isPlaying = false
                self.isBuffering = false
            case .stopped, .ended:
                if shouldLog {
                    AppLogStore.record("État VLC : stopped (\(self.activeTransportLabel))", category: "VLC")
                }
                self.isPlaying = false
                self.isBuffering = false
            case .error:
                self.watchdogTask?.cancel()
                self.watchdogTask = nil
                if shouldLog {
                    AppLogStore.record("État VLC : error (\(self.activeTransportLabel))", level: "ERROR", category: "VLC")
                }
                if !self.didAttemptFallback, self.currentURL != nil {
                    self.attemptTransportFallback(reason: "Erreur RTSP")
                } else {
                    self.isPlaying = false
                    self.isBuffering = false
                    self.errorMessage = "Flux RTSP interrompu ou inaccessible."
                }
            @unknown default:
                break
            }
        }
    }
}
#endif

struct VLCPlayerView: UIViewRepresentable {
    @ObservedObject var controller: VLCPlayerController

    func makeUIView(context: Context) -> UIView {
        let container = UIView(frame: .zero)
        container.backgroundColor = .black
        container.clipsToBounds = true
        container.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        controller.attachDrawable(container)
        return container
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        uiView.backgroundColor = .black
        uiView.clipsToBounds = true
        controller.attachDrawable(uiView)
    }
}
