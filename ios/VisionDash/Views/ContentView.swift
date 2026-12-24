import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var viewModel: DashboardViewModel
    @EnvironmentObject private var downloadManager: DownloadManager

    private var activeDownloadCount: Int {
        downloadManager.activeDownloads.filter { item in
            switch item.state {
            case .queued, .downloading:
                return true
            case .completed, .failed, .cancelled:
                return false
            }
        }.count
    }

    var body: some View {
        ZStack(alignment: .top) {
            TabView {
                DashcamMainView()
                    .tabItem {
                        Label("Caméra", systemImage: "video.fill")
                    }

                AlbumView()
                    .tabItem {
                        Label("Album", systemImage: "photo.stack.fill")
                    }
                    .badge(activeDownloadCount)

                TripsTelemetryView()
                    .tabItem {
                        Label("GPS & Infos", systemImage: "map.fill")
                    }

                SettingsAndLabView()
                    .tabItem {
                        Label("Réglages", systemImage: "slider.horizontal.3")
                    }
            }

            if let toast = viewModel.toastMessage, !toast.isEmpty {
                ToastBanner(message: toast)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(10)
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: viewModel.toastMessage)
    }
}

private struct ToastBanner: View {
    let message: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(.blue)
            Text(message)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
        .allowsHitTesting(false)
    }
}
