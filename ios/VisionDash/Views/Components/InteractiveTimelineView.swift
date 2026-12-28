import Combine
import SwiftUI
import UIKit

struct InteractiveTimelineView: View {
    @EnvironmentObject private var viewModel: DashboardViewModel

    @State private var zoom: TimelineZoom = .hour1
    @State private var selectedDay: Date = Calendar.current.startOfDay(for: Date())
    @State private var centerDate: Date = Date()
    @State private var dragStartDate: Date?
    @State private var isDragging: Bool = false
    @State private var lastCrossedEventID: String?
    @State private var nowTick: Date = Date()

    private let impactFeedback = UIImpactFeedbackGenerator(style: .light)
    private let tickTimer = Timer.publish(every: 1.0, on: .main, in: .common).autoconnect()

    private static let timeWithSecondsFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    private static let rulerTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static let dayMenuFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.dateFormat = "EEE d MMM"
        return formatter
    }()

    private var availableDays: [Date] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        var daysSet: Set<Date> = [today]
        for segment in viewModel.timelineSegments {
            daysSet.insert(calendar.startOfDay(for: segment.startDate))
        }
        return daysSet.sorted(by: >)
    }

    private var segmentsForSelectedDay: [TimelineSegment] {
        let calendar = Calendar.current
        let dayStart = calendar.startOfDay(for: selectedDay)
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86_400)
        return viewModel.timelineSegments.filter { segment in
            segment.endDate >= dayStart && segment.startDate <= dayEnd
        }
    }

    private var isTodaySelected: Bool {
        Calendar.current.isDateInToday(selectedDay)
    }

    private var liveEdgeDate: Date {
        let latestEnd = segmentsForSelectedDay.map(\.endDate).max()
        if isTodaySelected {
            if let latestEnd {
                return max(nowTick, latestEnd)
            }
            return nowTick
        }
        return latestEnd ?? selectedDay.addingTimeInterval(12 * 3600)
    }

    private var playerSyncToken: String {
        switch viewModel.playerMode {
        case .live:
            return "live"
        case .playback(let record, let seekOffset):
            return "playback-\(record.id)-\(Int(seekOffset.rounded()))"
        }
    }

    private var displayedDate: Date {
        if isDragging {
            return centerDate
        }
        switch viewModel.playerMode {
        case .live:
            return isTodaySelected ? liveEdgeDate : centerDate
        case .playback:
            return centerDate
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            headerBar

            timelineScrubber

            legendRow
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 12)
        .background(
            Color(red: 0.09, green: 0.10, blue: 0.14),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
        .onAppear {
            impactFeedback.prepare()
            syncCenterWithPlayerMode()
        }
        .onReceive(tickTimer) { date in
            nowTick = date
            if !isDragging, case .live = viewModel.playerMode, isTodaySelected {
                centerDate = liveEdgeDate
            }
        }
        .onChange(of: playerSyncToken) { _ in
            if !isDragging {
                syncCenterWithPlayerMode()
            }
        }
        .onChange(of: viewModel.timelineSegments.count) { _ in
            if !isDragging, case .live = viewModel.playerMode {
                selectedDay = availableDays.first ?? Calendar.current.startOfDay(for: Date())
                centerDate = liveEdgeDate
            }
        }
        .onChange(of: viewModel.currentPlaybackDate) { newDate in
            guard !isDragging,
                  case .playback = viewModel.playerMode,
                  let playbackDate = newDate else {
                return
            }
            centerDate = playbackDate
            let day = Calendar.current.startOfDay(for: playbackDate)
            if !Calendar.current.isDate(day, inSameDayAs: selectedDay) {
                selectedDay = day
            }
        }
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(availableDays, id: \.self) { day in
                    Button {
                        selectDay(day)
                    } label: {
                        HStack {
                            Text(dayLabel(for: day))
                            if Calendar.current.isDate(day, inSameDayAs: selectedDay) {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "calendar")
                        .font(.caption2.weight(.semibold))
                    Text(dayLabel(for: selectedDay))
                        .font(.caption.weight(.semibold))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.09), in: Capsule())
            }

            Spacer()

            HStack(spacing: 6) {
                if case .live = viewModel.playerMode, isTodaySelected, !isDragging {
                    Circle()
                        .fill(Color.red)
                        .frame(width: 6, height: 6)
                }
                Text(Self.timeWithSecondsFormatter.string(from: displayedDate))
                    .font(.subheadline.weight(.bold).monospacedDigit())
                    .foregroundStyle(isDragging ? Color.orange : Color.white)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Color.black.opacity(0.4), in: Capsule())

            Spacer()

            HStack(spacing: 2) {
                ForEach(TimelineZoom.allCases) { option in
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            zoom = option
                        }
                    } label: {
                        Text(option.label)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(zoom == option ? Color.black : Color.white.opacity(0.75))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(
                                zoom == option ? Color.cyan : Color.clear,
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(Color.white.opacity(0.08), in: Capsule())
        }
    }

    private var timelineScrubber: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width)
            let height = geometry.size.height
            let halfWidth = width / 2.0
            let activeDate = displayedDate
            let pps = Double(zoom.pixelsPerSecond)

            ZStack {
                Canvas { context, size in
                    let canvasHalfW = size.width / 2.0
                    let trackTop: CGFloat = 24
                    let trackHeight: CGFloat = max(24, size.height - 32)
                    let trackRect = CGRect(x: 0, y: trackTop, width: size.width, height: trackHeight)

                    // Base track background
                    context.fill(
                        Path(roundedRect: trackRect, cornerRadius: 8),
                        with: .color(Color.white.opacity(0.05))
                    )

                    let visibleHalfSeconds = Double(canvasHalfW) / pps + 120
                    let visibleStart = activeDate.addingTimeInterval(-visibleHalfSeconds)
                    let visibleEnd = activeDate.addingTimeInterval(visibleHalfSeconds)

                    // Pass 1: Continuous normal recording ribbon (merge contiguous <= 10s gaps)
                    let normalSpans = mergedNormalSpans(from: segmentsForSelectedDay, within: visibleStart...visibleEnd)
                    for span in normalSpans {
                        let startX = canvasHalfW + CGFloat(span.start.timeIntervalSince(activeDate) * pps)
                        let endX = canvasHalfW + CGFloat(span.end.timeIntervalSince(activeDate) * pps)
                        let segWidth = max(3.0, endX - startX)
                        let clampedStartX = max(-20, startX)
                        let clampedEndX = min(size.width + 20, startX + segWidth)
                        guard clampedEndX > clampedStartX else { continue }

                        let barRect = CGRect(
                            x: clampedStartX,
                            y: trackTop + 6,
                            width: clampedEndX - clampedStartX,
                            height: trackHeight - 12
                        )
                        context.fill(
                            Path(roundedRect: barRect, cornerRadius: 4),
                            with: .color(Color.cyan.opacity(0.75))
                        )
                    }

                    // Pass 2: Highlight events & parking segments on top
                    let highlightSegments = segmentsForSelectedDay.filter {
                        ($0.category == .events || $0.category == .parking)
                            && $0.endDate >= visibleStart
                            && $0.startDate <= visibleEnd
                    }
                    for segment in highlightSegments {
                        let startX = canvasHalfW + CGFloat(segment.startDate.timeIntervalSince(activeDate) * pps)
                        let endX = canvasHalfW + CGFloat(segment.endDate.timeIntervalSince(activeDate) * pps)
                        let segWidth = max(6.0, endX - startX)
                        let clampedStartX = max(-20, startX)
                        let clampedEndX = min(size.width + 20, startX + segWidth)
                        guard clampedEndX > clampedStartX else { continue }

                        let highlightColor = color(for: segment.category)
                        let barRect = CGRect(
                            x: clampedStartX,
                            y: trackTop + 3,
                            width: clampedEndX - clampedStartX,
                            height: trackHeight - 6
                        )
                        context.fill(
                            Path(roundedRect: barRect, cornerRadius: 3),
                            with: .color(highlightColor.opacity(0.95))
                        )

                        let markerCenterX = (clampedStartX + clampedEndX) / 2.0
                        let markerDot = CGRect(x: markerCenterX - 3, y: trackTop - 2, width: 6, height: 6)
                        context.fill(Path(ellipseIn: markerDot), with: .color(highlightColor))
                    }

                    // Draw LIVE zone at right edge if Today
                    if isTodaySelected {
                        let liveX = canvasHalfW + CGFloat(liveEdgeDate.timeIntervalSince(activeDate) * pps)
                        if liveX < size.width {
                            let liveRect = CGRect(
                                x: max(0, liveX),
                                y: trackTop,
                                width: max(0, size.width - max(0, liveX)),
                                height: trackHeight
                            )
                            context.fill(
                                Path(liveRect),
                                with: .color(Color.green.opacity(0.18))
                            )

                            var liveEdge = Path()
                            liveEdge.move(to: CGPoint(x: liveX, y: trackTop - 4))
                            liveEdge.addLine(to: CGPoint(x: liveX, y: trackTop + trackHeight))
                            context.stroke(liveEdge, with: .color(.green), lineWidth: 1.5)
                        }
                    }

                    // Ruler ticks
                    let (majorStep, minorStep) = tickSteps(for: zoom)
                    let startEpoch = floor(visibleStart.timeIntervalSince1970 / minorStep) * minorStep
                    var t = startEpoch
                    let endEpoch = visibleEnd.timeIntervalSince1970

                    while t <= endEpoch {
                        let tickDate = Date(timeIntervalSince1970: t)
                        let x = canvasHalfW + CGFloat(tickDate.timeIntervalSince(activeDate) * pps)
                        if x >= -10 && x <= size.width + 10 {
                            let isMajor = abs(t.truncatingRemainder(dividingBy: majorStep)) < 0.5
                            var tickPath = Path()
                            tickPath.move(to: CGPoint(x: x, y: isMajor ? 14 : 19))
                            tickPath.addLine(to: CGPoint(x: x, y: trackTop))
                            context.stroke(
                                tickPath,
                                with: .color(Color.white.opacity(isMajor ? 0.45 : 0.18)),
                                lineWidth: isMajor ? 1.2 : 0.8
                            )

                            if isMajor {
                                let label = Self.rulerTimeFormatter.string(from: tickDate)
                                let text = Text(label)
                                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                                    .foregroundColor(.white.opacity(0.62))
                                context.draw(
                                    context.resolve(text),
                                    at: CGPoint(x: x, y: 7),
                                    anchor: .center
                                )
                            }
                        }
                        t += minorStep
                    }
                }

                // Live marker label near right edge when visible
                if isTodaySelected {
                    let liveOffsetX = halfWidth + CGFloat(liveEdgeDate.timeIntervalSince(activeDate) * pps)
                    if liveOffsetX > 24 && liveOffsetX < width - 22 {
                        Text("DIRECT")
                            .font(.system(size: 8, weight: .heavy))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.green.opacity(0.9), in: Capsule())
                            .position(x: liveOffsetX + 22, y: height / 2 + 8)
                            .allowsHitTesting(false)
                    }
                }

                // Center fixed needle
                VStack(spacing: 0) {
                    Circle()
                        .fill(Color.red)
                        .frame(width: 8, height: 8)
                        .overlay(
                            Circle()
                                .strokeBorder(Color.white, lineWidth: 1.2)
                        )
                    Rectangle()
                        .fill(
                            LinearGradient(
                                colors: [Color.red, Color.white],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(width: 2)
                }
                .frame(height: height)
                .shadow(color: .red.opacity(0.6), radius: 4)
                .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { value in
                        if !isDragging {
                            isDragging = true
                            dragStartDate = activeDate
                            impactFeedback.prepare()
                        }
                        let origin = dragStartDate ?? activeDate
                        let deltaSeconds = -Double(value.translation.width) / pps
                        let candidate = clampedDate(origin.addingTimeInterval(deltaSeconds))
                        centerDate = candidate
                        triggerHapticIfCrossingEvent(at: candidate)
                    }
                    .onEnded { _ in
                        let target = centerDate
                        isDragging = false
                        dragStartDate = nil
                        lastCrossedEventID = nil
                        commitTimelineSeek(to: target)
                    }
            )
        }
        .frame(height: 76)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var legendRow: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                legendItem(color: .cyan, label: "Continu")
                legendItem(color: .red, label: "Événement")
                legendItem(color: .purple, label: "Parking")
            }

            Spacer(minLength: 4)

            HStack(spacing: 6) {
                Button {
                    viewModel.jumpToPreviousSegment()
                } label: {
                    Text("← Préc.")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.08), in: Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    viewModel.jumpToNextSegment()
                } label: {
                    Text("Suiv. →")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.08), in: Capsule())
                }
                .buttonStyle(.plain)

                if case .playback = viewModel.playerMode {
                    Button {
                        selectedDay = availableDays.first ?? Calendar.current.startOfDay(for: Date())
                        viewModel.switchToLive()
                    } label: {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(Color.green)
                                .frame(width: 6, height: 6)
                            Text("DIRECT")
                                .font(.caption2.weight(.bold))
                        }
                        .foregroundStyle(.green)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(Color.green.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    private func legendItem(color: Color, label: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(color)
                .frame(width: 8, height: 5)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.65))
                .lineLimit(1)
        }
    }

    private func mergedNormalSpans(
        from segments: [TimelineSegment],
        within range: ClosedRange<Date>
    ) -> [(start: Date, end: Date)] {
        let normalSorted = segments
            .filter { $0.category == .normal && $0.endDate >= range.lowerBound && $0.startDate <= range.upperBound }
            .sorted { $0.startDate < $1.startDate }

        var spans: [(start: Date, end: Date)] = []
        for seg in normalSorted {
            if let last = spans.last, seg.startDate.timeIntervalSince(last.end) <= 10 {
                spans[spans.count - 1].end = max(last.end, seg.endDate)
            } else {
                spans.append((start: seg.startDate, end: seg.endDate))
            }
        }
        return spans
    }

    private func color(for category: RecordingCategory) -> Color {
        switch category {
        case .normal:
            return .cyan
        case .events:
            return .red
        case .parking:
            return .purple
        case .emmc:
            return .orange
        }
    }

    private func tickSteps(for zoom: TimelineZoom) -> (major: TimeInterval, minor: TimeInterval) {
        switch zoom {
        case .minutes15:
            return (300, 60)
        case .hour1:
            return (900, 300)
        case .hours4:
            return (1800, 600)
        }
    }

    private func dayLabel(for date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return "Aujourd'hui"
        }
        if calendar.isDateInYesterday(date) {
            return "Hier"
        }
        return Self.dayMenuFormatter.string(from: date).capitalized
    }

    private func selectDay(_ day: Date) {
        selectedDay = Calendar.current.startOfDay(for: day)
        if Calendar.current.isDateInToday(day) {
            centerDate = liveEdgeDate
            viewModel.switchToLive()
        } else if let latestOfDay = segmentsForSelectedDay.max(by: { $0.endDate < $1.endDate }) {
            centerDate = latestOfDay.startDate
            viewModel.seekTimeline(to: latestOfDay.startDate)
        } else {
            centerDate = selectedDay.addingTimeInterval(12 * 3600)
        }
    }

    private func syncCenterWithPlayerMode() {
        switch viewModel.playerMode {
        case .live:
            selectedDay = availableDays.first ?? Calendar.current.startOfDay(for: Date())
            centerDate = liveEdgeDate
        case .playback(let record, let seekOffset):
            if let start = record.startTimestamp, start > 0 {
                let target = Date(timeIntervalSince1970: start + seekOffset)
                selectedDay = Calendar.current.startOfDay(for: target)
                centerDate = target
            }
        }
    }

    private func clampedDate(_ date: Date) -> Date {
        let dayStart = Calendar.current.startOfDay(for: selectedDay)
        let dayEnd = Calendar.current.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86_400)
        let minDate = min(dayStart, segmentsForSelectedDay.map(\.startDate).min() ?? dayStart)
        let maxDate = isTodaySelected ? liveEdgeDate : (segmentsForSelectedDay.map(\.endDate).max() ?? dayEnd)
        let safeMaxDate = max(minDate, maxDate)
        return min(max(date, minDate), safeMaxDate)
    }

    private func triggerHapticIfCrossingEvent(at date: Date) {
        if let hit = segmentsForSelectedDay.first(where: {
            ($0.category == .events || $0.category == .parking)
                && date >= $0.startDate
                && date <= $0.endDate
        }) {
            if lastCrossedEventID != hit.id {
                lastCrossedEventID = hit.id
                impactFeedback.impactOccurred()
            }
        } else {
            lastCrossedEventID = nil
        }
    }

    private func commitTimelineSeek(to targetDate: Date) {
        let isInsideOrNearSegment = segmentsForSelectedDay.contains { segment in
            targetDate >= segment.startDate.addingTimeInterval(-15)
                && targetDate <= segment.endDate.addingTimeInterval(15)
        }
        if isInsideOrNearSegment {
            viewModel.seekTimeline(to: targetDate)
            return
        }

        if isTodaySelected && targetDate > liveEdgeDate.addingTimeInterval(-15) {
            viewModel.switchToLive()
            return
        }

        viewModel.seekTimeline(to: targetDate)
    }
}
