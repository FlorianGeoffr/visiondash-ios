import SwiftUI
import UIKit

private enum AlbumSource: String, CaseIterable, Identifiable {
    case camera = "Caméra"
    case local = "Mon iPhone"

    var id: String { rawValue }
}

private struct AlbumTripCluster: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let records: [VideoRecord]
}

private struct AlbumDayGroup: Identifiable {
    let id: String
    let title: String
    let records: [VideoRecord]
    let trips: [AlbumTripCluster]
}

struct AlbumView: View {
    @EnvironmentObject private var viewModel: DashboardViewModel
    @EnvironmentObject private var downloadManager: DownloadManager

    @State private var source: AlbumSource = .camera
    @State private var selectedRecord: VideoRecord?
    @State private var selectedLocalFile: LocalRecordingFile?
    @State private var trimTargetFile: LocalRecordingFile?

    @State private var isSelectionMode = false
    @State private var selectedRecordIDs: Set<String> = []
    @State private var recordsPendingDeletion: [VideoRecord] = []
    @State private var showDeleteConfirmation = false
    @State private var isDeletingEvents = false

    private static let dayHeaderFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.dateFormat = "EEEE d MMMM yyyy"
        return formatter
    }()

    private static let timeOnlyFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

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

    private var groupedCameraRecordings: [AlbumDayGroup] {
        let records = viewModel.filteredSortedRecordings
        var order: [String] = []
        var buckets: [String: [VideoRecord]] = [:]
        var titles: [String: String] = [:]

        let calendar = Calendar.current
        for record in records {
            let key: String
            let title: String
            if let ts = record.startTimestamp, ts > 0 {
                let date = Date(timeIntervalSince1970: ts)
                let dayStart = calendar.startOfDay(for: date)
                key = String(Int(dayStart.timeIntervalSince1970))
                if calendar.isDateInToday(date) {
                    title = "Aujourd'hui"
                } else if calendar.isDateInYesterday(date) {
                    title = "Hier"
                } else {
                    title = Self.dayHeaderFormatter.string(from: date).capitalized
                }
            } else {
                key = "unknown"
                title = "Date inconnue"
            }

            if buckets[key] == nil {
                order.append(key)
                titles[key] = title
                buckets[key] = [record]
            } else {
                buckets[key]?.append(record)
            }
        }

        return order.compactMap { key in
            guard let groupRecords = buckets[key], let title = titles[key] else { return nil }
            let trips = buildTripClusters(from: groupRecords)
            return AlbumDayGroup(id: key, title: title, records: groupRecords, trips: trips)
        }
    }

    private var shouldGroupNormalTrips: Bool {
        viewModel.selectedCategory == .normal
            && !isSelectionMode
            && viewModel.sortField == .date
            && viewModel.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func buildTripClusters(from records: [VideoRecord]) -> [AlbumTripCluster] {
        let chronological = records
            .filter { ($0.startTimestamp ?? 0) > 0 }
            .sorted { ($0.startTimestamp ?? 0) < ($1.startTimestamp ?? 0) }
        guard !chronological.isEmpty else { return [] }

        var rawClusters: [[VideoRecord]] = []
        for rec in chronological {
            let start = rec.startTimestamp ?? 0
            if var lastCluster = rawClusters.last, let prev = lastCluster.last {
                let prevEnd = prev.endTimestamp ?? ((prev.startTimestamp ?? 0) + 60)
                if start - prevEnd <= 90 {
                    lastCluster.append(rec)
                    rawClusters[rawClusters.count - 1] = lastCluster
                    continue
                }
            }
            rawClusters.append([rec])
        }

        let orderedClusters = viewModel.sortDirection == .descending ? Array(rawClusters.reversed()) : rawClusters
        return orderedClusters.compactMap { cluster in
            guard let first = cluster.first, let last = cluster.last,
                  let startTS = first.startTimestamp else { return nil }
            let endTS = last.endTimestamp ?? ((last.startTimestamp ?? startTS) + TimeInterval(last.durationSeconds ?? 60))
            let totalSec = max(1, Int((endTS - startTS).rounded()))
            let startStr = Self.tripHourFormatter.string(from: Date(timeIntervalSince1970: startTS))
            let endStr = Self.tripHourFormatter.string(from: Date(timeIntervalSince1970: endTS))
            let displayedRecords = viewModel.sortDirection == .descending ? Array(cluster.reversed()) : cluster
            return AlbumTripCluster(
                id: "trip-\(first.id)",
                title: "Trajet \(startStr) → \(endStr)",
                subtitle: "\(ByteFormatter.formatDuration(totalSec)) • \(cluster.count) séquence(s)",
                records: displayedRecords
            )
        }
    }

    private static let tripHourFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private var filteredLocalFiles: [LocalRecordingFile] {
        let query = viewModel.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return downloadManager.localFiles }
        return downloadManager.localFiles.filter {
            $0.filename.lowercased().contains(query)
        }
    }

    private var selectedRecords: [VideoRecord] {
        viewModel.filteredSortedRecordings.filter { selectedRecordIDs.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                sourceHeader

                if source == .camera {
                    cameraFilterHeader
                    if isSelectionMode {
                        selectionActionBar
                    }
                    cameraRecordingsList
                } else {
                    localFilesList
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Album")
            .searchable(
                text: $viewModel.searchQuery,
                prompt: source == .camera ? "Rechercher sur la caméra..." : "Rechercher sur l'iPhone..."
            )
            .refreshable {
                if source == .camera {
                    await viewModel.loadRecordings()
                } else {
                    downloadManager.refreshLocalFiles()
                }
            }
            .onChange(of: viewModel.selectedChannel) { _ in
                selectedRecordIDs.removeAll()
                Task {
                    await viewModel.loadRecordings()
                }
            }
            .onChange(of: viewModel.selectedCategory) { _ in
                selectedRecordIDs.removeAll()
                Task {
                    await viewModel.loadRecordings()
                }
            }
            .onChange(of: source) { newSource in
                if newSource == .local {
                    isSelectionMode = false
                    selectedRecordIDs.removeAll()
                    downloadManager.refreshLocalFiles()
                }
            }
            .task {
                if viewModel.recordings.isEmpty && !viewModel.isLoadingVideos {
                    await viewModel.loadRecordings()
                }
            }
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    if source == .camera {
                        sortMenu
                        batchActionsMenu
                    } else {
                        Button {
                            downloadManager.refreshLocalFiles()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .accessibilityLabel("Actualiser les fichiers locaux")
                    }
                }
            }
            .sheet(item: $selectedRecord) { record in
                VideoPlayerSheet(record: record)
            }
            .sheet(item: $selectedLocalFile) { file in
                VideoPlayerSheet(localFile: file)
            }
            .sheet(item: $trimTargetFile) { file in
                VideoTrimmerSheet(localURL: file.url)
            }
            .alert("Supprimer les enregistrements ?", isPresented: $showDeleteConfirmation) {
                Button("Annuler", role: .cancel) {
                    recordsPendingDeletion = []
                }
                Button("Supprimer (\(recordsPendingDeletion.count))", role: .destructive) {
                    let targets = recordsPendingDeletion
                    recordsPendingDeletion = []
                    Task {
                        await deleteSelectedRecords(targets)
                    }
                }
            } message: {
                Text("Cette action supprimera définitivement \(recordsPendingDeletion.count) fichier(s) de la caméra DDPAI.")
            }
        }
    }

    private var sourceHeader: some View {
        VStack(spacing: 8) {
            Picker("Source", selection: $source) {
                Text(AlbumSource.camera.rawValue).tag(AlbumSource.camera)
                Text(activeDownloadCount > 0 ? "\(AlbumSource.local.rawValue) (\(activeDownloadCount))" : AlbumSource.local.rawValue)
                    .tag(AlbumSource.local)
            }
            .pickerStyle(.segmented)
        }
        .padding(.horizontal)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .background(Color(.secondarySystemGroupedBackground))
    }

    private var cameraFilterHeader: some View {
        VStack(spacing: 10) {
            Picker("Caméra", selection: $viewModel.selectedChannel) {
                ForEach(CameraChannel.allCases) { channel in
                    Text(channel.shortLabel).tag(channel)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(RecordingCategory.allCases) { category in
                        let isSelected = viewModel.selectedCategory == category
                        Button {
                            viewModel.selectedCategory = category
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: iconName(for: category))
                                    .font(.caption.weight(.semibold))
                                Text(category.label)
                                    .font(.caption.weight(.semibold))
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(
                                isSelected ? Color.accentColor : Color(.tertiarySystemFill),
                                in: Capsule()
                            )
                            .foregroundStyle(isSelected ? Color.white : Color.primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)
            }
        }
        .padding(.bottom, 10)
        .background(Color(.secondarySystemGroupedBackground))
    }

    private var selectionActionBar: some View {
        HStack(spacing: 12) {
            let allIDs = Set(viewModel.filteredSortedRecordings.map(\.id))
            let allSelected = !allIDs.isEmpty && selectedRecordIDs.isSuperset(of: allIDs)

            Button {
                if allSelected {
                    selectedRecordIDs.removeAll()
                } else {
                    selectedRecordIDs = allIDs
                }
            } label: {
                Text(allSelected ? "Tout désélectionner" : "Tout sélectionner")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Spacer()

            Text("\(selectedRecordIDs.count) sélect.")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

            Button {
                let targets = selectedRecords
                isSelectionMode = false
                selectedRecordIDs.removeAll()
                Task {
                    await downloadManager.downloadBatch(targets, client: viewModel.client)
                }
            } label: {
                Label("Télécharger", systemImage: "arrow.down.circle")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(selectedRecordIDs.isEmpty)

            Button(role: .destructive) {
                recordsPendingDeletion = selectedRecords
                showDeleteConfirmation = !recordsPendingDeletion.isEmpty
            } label: {
                if isDeletingEvents {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Label("Supprimer", systemImage: "trash")
                        .font(.caption.weight(.semibold))
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(selectedRecordIDs.isEmpty || isDeletingEvents)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(Color(.tertiarySystemGroupedBackground))
    }

    @ViewBuilder
    private var cameraRecordingsList: some View {
        let groups = groupedCameraRecordings

        if viewModel.isLoadingVideos && groups.isEmpty {
            VStack(spacing: 12) {
                Spacer()
                ProgressView("Chargement des vidéos...")
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if groups.isEmpty {
            ScrollView {
                VStack(spacing: 12) {
                    Image(systemName: "film.stack")
                        .font(.system(size: 42))
                        .foregroundStyle(.secondary)
                    Text(viewModel.connectionStatus == .offline ? "Dashcam hors ligne" : "Aucune vidéo trouvée")
                        .font(.headline)
                    Text(
                        viewModel.errorMessage
                        ?? "Changez de catégorie ou tirez vers le bas pour actualiser la liste."
                    )
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                }
                .padding(.top, 72)
                .frame(maxWidth: .infinity)
            }
        } else {
            List {
                ForEach(groups) { group in
                    Section {
                        if shouldGroupNormalTrips && !group.trips.isEmpty {
                            ForEach(group.trips) { trip in
                                DisclosureGroup {
                                    ForEach(trip.records) { record in
                                        cameraRowView(for: record)
                                    }
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "road.lanes")
                                            .font(.body.weight(.semibold))
                                            .foregroundStyle(.cyan)
                                            .frame(width: 28, height: 28)
                                            .background(Color.cyan.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(trip.title)
                                                .font(.subheadline.weight(.semibold))
                                            Text(trip.subtitle)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }

                                        Spacer()

                                        if let first = trip.records.first {
                                            Button {
                                                selectedRecord = first
                                            } label: {
                                                Image(systemName: "play.circle.fill")
                                                    .font(.title3)
                                                    .foregroundStyle(.cyan)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                    .padding(.vertical, 2)
                                }
                            }
                        } else {
                            ForEach(group.records) { record in
                                cameraRowView(for: record)
                            }
                        }
                    } header: {
                        HStack {
                            Text(group.title)
                            Spacer()
                            Text(shouldGroupNormalTrips && !group.trips.isEmpty ? "\(group.trips.count) trajet(s)" : "\(group.records.count)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
        }
    }

    @ViewBuilder
    private func cameraRowView(for record: VideoRecord) -> some View {
        let localURL = downloadManager.localURL(for: record.filenameOnly)
        let remoteURL = record.directURL(ip: viewModel.dashcamIP) ?? viewModel.client.directFileURL(for: record.name)
        AlbumCameraRow(
            record: record,
            thumbnailURL: localURL ?? remoteURL,
            isRemoteThumbnail: localURL == nil,
            timeString: timeLabel(for: record),
            isDownloaded: localURL != nil,
            activeTask: activeTask(for: record),
            isSelectionMode: isSelectionMode,
            isSelected: selectedRecordIDs.contains(record.id),
            onToggleSelect: {
                toggleSelection(for: record)
            },
            onPlay: {
                selectedRecord = record
            },
            onDownload: {
                Task {
                    await downloadManager.download(record: record, client: viewModel.client)
                }
            },
            onCancel: { taskId in
                downloadManager.cancelDownload(id: taskId)
            }
        )
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                recordsPendingDeletion = [record]
                showDeleteConfirmation = true
            } label: {
                Label("Supprimer", systemImage: "trash")
            }
        }
    }

    private var localFilesList: some View {
        List {
            if !downloadManager.activeDownloads.isEmpty {
                Section("Téléchargements actifs") {
                    ForEach(downloadManager.activeDownloads) { task in
                        AlbumActiveDownloadRow(task: task) {
                            downloadManager.cancelDownload(id: task.id)
                        }
                    }
                }
            }

            Section {
                let files = filteredLocalFiles
                if files.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "arrow.down.doc")
                            .font(.system(size: 36))
                            .foregroundStyle(.secondary)
                        Text("Aucune vidéo sur cet iPhone")
                            .font(.headline)
                        Text("Les vidéos téléchargées sont enregistrées dans Documents/Recordings et accessibles depuis l'app Fichiers d'iOS.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
                } else {
                    ForEach(files) { file in
                        AlbumLocalFileRow(
                            file: file,
                            onPlay: {
                                selectedLocalFile = file
                            },
                            onTrim: {
                                trimTargetFile = file
                            },
                            onSaveToPhotos: {
                                Task {
                                    do {
                                        try await downloadManager.saveVideoToPhotos(url: file.url)
                                        viewModel.showToast("Vidéo enregistrée dans Photos")
                                    } catch {
                                        viewModel.showToast("Erreur Photos : \(error.localizedDescription)")
                                    }
                                }
                            },
                            onDelete: {
                                downloadManager.deleteLocalFile(file)
                                viewModel.showToast("Fichier supprimé")
                            }
                        )
                    }
                }
            } header: {
                Text("Fichiers locaux (\(filteredLocalFiles.count))")
            } footer: {
                if let status = downloadManager.statusMessage, !status.isEmpty {
                    Text(status)
                } else {
                    Text("Dossier local : Documents/Recordings (visible dans l'app Fichiers).")
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private var sortMenu: some View {
        Menu {
            ForEach(VideoSortField.allCases) { field in
                Button {
                    if viewModel.sortField == field {
                        viewModel.sortDirection = (viewModel.sortDirection == .descending) ? .ascending : .descending
                    } else {
                        viewModel.sortField = field
                    }
                } label: {
                    HStack {
                        Text(field.label)
                        if viewModel.sortField == field {
                            Image(systemName: viewModel.sortDirection == .descending ? "arrow.down" : "arrow.up")
                        }
                    }
                }
            }

            Divider()

            Button {
                viewModel.sortDirection = (viewModel.sortDirection == .descending) ? .ascending : .descending
            } label: {
                Label(
                    viewModel.sortDirection == .descending ? "Ordre décroissant" : "Ordre croissant",
                    systemImage: viewModel.sortDirection == .descending ? "arrow.down.circle" : "arrow.up.circle"
                )
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
        }
        .accessibilityLabel("Trier les vidéos")
    }

    private var batchActionsMenu: some View {
        Menu {
            Button {
                let latestFive = Array(viewModel.filteredSortedRecordings.prefix(5))
                Task {
                    await downloadManager.downloadBatch(latestFive, client: viewModel.client)
                }
            } label: {
                Label("Télécharger les 5 derniers", systemImage: "5.circle")
            }
            .disabled(viewModel.filteredSortedRecordings.isEmpty)

            Button {
                let allRecords = viewModel.filteredSortedRecordings
                Task {
                    await downloadManager.downloadBatch(allRecords, client: viewModel.client)
                }
            } label: {
                Label("Tout télécharger", systemImage: "arrow.down.to.line")
            }
            .disabled(viewModel.filteredSortedRecordings.isEmpty)

            Divider()

            Button {
                isSelectionMode.toggle()
                if !isSelectionMode {
                    selectedRecordIDs.removeAll()
                }
            } label: {
                Label(
                    isSelectionMode ? "Quitter le mode sélection" : "Mode sélection",
                    systemImage: isSelectionMode ? "checkmark.circle.fill" : "checklist"
                )
            }
            .disabled(viewModel.filteredSortedRecordings.isEmpty && !isSelectionMode)
        } label: {
            Image(systemName: isSelectionMode ? "checkmark.circle.fill" : "ellipsis.circle")
        }
        .accessibilityLabel("Actions par lot")
    }

    private func iconName(for category: RecordingCategory) -> String {
        switch category {
        case .normal: return "film"
        case .events: return "exclamationmark.triangle.fill"
        case .parking: return "parkingsign.circle"
        case .emmc: return "internaldrive"
        }
    }

    private func timeLabel(for record: VideoRecord) -> String {
        if let ts = record.startTimestamp, ts > 0 {
            return Self.timeOnlyFormatter.string(from: Date(timeIntervalSince1970: ts))
        }
        return record.formattedDate
    }

    private func activeTask(for record: VideoRecord) -> DownloadTaskItem? {
        downloadManager.activeDownloads.first { item in
            item.filenameOnly == record.filenameOnly || item.remoteName == record.name
        }
    }

    private func toggleSelection(for record: VideoRecord) {
        if selectedRecordIDs.contains(record.id) {
            selectedRecordIDs.remove(record.id)
        } else {
            selectedRecordIDs.insert(record.id)
        }
    }

    private func deleteSelectedRecords(_ targets: [VideoRecord]) async {
        guard !targets.isEmpty else { return }
        isDeletingEvents = true
        defer { isDeletingEvents = false }

        for record in targets {
            await viewModel.deleteEvent(record)
            selectedRecordIDs.remove(record.id)
        }
        if selectedRecordIDs.isEmpty {
            isSelectionMode = false
        }
    }
}

private struct AlbumCameraRow: View {
    let record: VideoRecord
    let thumbnailURL: URL?
    let isRemoteThumbnail: Bool
    let timeString: String
    let isDownloaded: Bool
    let activeTask: DownloadTaskItem?
    let isSelectionMode: Bool
    let isSelected: Bool
    let onToggleSelect: () -> Void
    let onPlay: () -> Void
    let onDownload: () -> Void
    let onCancel: (String) -> Void

    var body: some View {
        HStack(spacing: 12) {
            if isSelectionMode {
                Button(action: onToggleSelect) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.plain)
            }

            Button {
                if isSelectionMode {
                    onToggleSelect()
                } else {
                    onPlay()
                }
            } label: {
                ZStack {
                    VideoThumbnailView(
                        url: thumbnailURL,
                        cacheKey: record.filenameOnly,
                        isRemote: isRemoteThumbnail,
                        placeholderIcon: "film"
                    )
                    .frame(width: 74, height: 46)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                    if !isSelectionMode {
                        Image(systemName: "play.fill")
                            .font(.caption2)
                            .foregroundStyle(.white)
                            .padding(5)
                            .background(Color.black.opacity(0.55), in: Circle())
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Lire \(record.filenameOnly)")

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(record.filenameOnly)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if isDownloaded {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                }

                HStack(spacing: 8) {
                    Text(timeString)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)

                    Text(record.formattedDuration)
                        .font(.caption2.monospacedDigit().weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color(.tertiarySystemFill), in: Capsule())
                        .foregroundStyle(.secondary)

                    if let sizeStr = record.formattedFileSize {
                        Text(sizeStr)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                if isSelectionMode {
                    onToggleSelect()
                } else {
                    onPlay()
                }
            }

            Spacer(minLength: 8)

            if !isSelectionMode {
                trailingControl
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var trailingControl: some View {
        if let task = activeTask {
            switch task.state {
            case .queued:
                Button {
                    onCancel(task.id)
                } label: {
                    HStack(spacing: 4) {
                        ProgressView()
                            .controlSize(.small)
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
            case .downloading(let progress, _, _, _):
                Button {
                    onCancel(task.id)
                } label: {
                    HStack(spacing: 6) {
                        ProgressView(value: min(max(progress, 0), 1))
                            .frame(width: 42)
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
            case .completed:
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            case .failed, .cancelled:
                Button(action: onDownload) {
                    Image(systemName: "arrow.down.circle")
                        .font(.title3)
                        .foregroundStyle(.blue)
                }
                .buttonStyle(.plain)
            }
        } else if isDownloaded {
            Text("Local")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.green)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.green.opacity(0.14), in: Capsule())
        } else {
            Button(action: onDownload) {
                Image(systemName: "arrow.down.circle")
                    .font(.title3)
                    .foregroundStyle(.blue)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Télécharger \(record.filenameOnly)")
        }
    }
}

private struct AlbumActiveDownloadRow: View {
    let task: DownloadTaskItem
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(task.filenameOnly)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                switch task.state {
                case .queued, .downloading:
                    Button("Annuler", role: .cancel, action: onCancel)
                        .font(.caption.weight(.semibold))
                default:
                    EmptyView()
                }
            }

            switch task.state {
            case .queued:
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("En file d'attente...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            case .downloading(let progress, let bytesWritten, let totalBytes, let speedBytesPerSec):
                let clamped = min(max(progress, 0), 1)
                ProgressView(value: clamped)
                HStack {
                    let totalText = totalBytes > 0 ? ByteFormatter.formatBytes(totalBytes) : "—"
                    Text("\(ByteFormatter.formatBytes(bytesWritten)) / \(totalText)")
                    Spacer()
                    Text("\(ByteFormatter.formatBytes(Int64(max(0, speedBytesPerSec))))/s")
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            case .completed:
                Label("Téléchargement terminé", systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
            case .failed(let message):
                Label("Échec : \(message)", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
            case .cancelled:
                Label("Annulé", systemImage: "xmark.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct AlbumLocalFileRow: View {
    let file: LocalRecordingFile
    let onPlay: () -> Void
    let onTrim: () -> Void
    let onSaveToPhotos: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onPlay) {
                ZStack {
                    VideoThumbnailView(
                        url: file.url,
                        cacheKey: file.filename,
                        isRemote: false,
                        placeholderIcon: "film"
                    )
                    .frame(width: 74, height: 46)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                    Image(systemName: "play.fill")
                        .font(.caption2)
                        .foregroundStyle(.white)
                        .padding(5)
                        .background(Color.black.opacity(0.55), in: Circle())
                }
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 4) {
                Text(file.filename)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)

                Text("\(ByteFormatter.formatBytes(file.fileSize)) • \(file.modifiedDate.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: onPlay)

            Spacer(minLength: 8)

            Button(action: onTrim) {
                Image(systemName: "scissors")
                    .font(.subheadline)
                    .foregroundStyle(.blue)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Découper \(file.filename)")

            Menu {
                Button(action: onPlay) {
                    Label("Lire", systemImage: "play.fill")
                }
                Button(action: onTrim) {
                    Label("Découper", systemImage: "scissors")
                }
                Button(action: onSaveToPhotos) {
                    Label("Enregistrer dans Photos", systemImage: "photo.on.rectangle")
                }
                ShareLink(item: file.url) {
                    Label("Partager", systemImage: "square.and.arrow.up")
                }
                Divider()
                Button(role: .destructive, action: onDelete) {
                    Label("Supprimer", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .contextMenu {
            Button(action: onPlay) {
                Label("Lire", systemImage: "play.fill")
            }
            Button(action: onTrim) {
                Label("Découper", systemImage: "scissors")
            }
            Button(action: onSaveToPhotos) {
                Label("Enregistrer dans Photos", systemImage: "photo.on.rectangle")
            }
            ShareLink(item: file.url) {
                Label("Partager", systemImage: "square.and.arrow.up")
            }
            Divider()
            Button(role: .destructive, action: onDelete) {
                Label("Supprimer", systemImage: "trash")
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive, action: onDelete) {
                Label("Supprimer", systemImage: "trash")
            }
        }
    }
}
