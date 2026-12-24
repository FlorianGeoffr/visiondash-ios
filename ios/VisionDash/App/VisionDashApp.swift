import SwiftUI

@main
struct VisionDashApp: App {
    @StateObject private var viewModel = DashboardViewModel()
    @StateObject private var downloadManager = DownloadManager()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(viewModel)
                .environmentObject(downloadManager)
                .preferredColorScheme(.dark)
                .task {
                    downloadManager.refreshLocalFiles()
                    await viewModel.autoDiscoverAndConnect()
                }
        }
    }
}
