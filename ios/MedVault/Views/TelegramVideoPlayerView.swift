import AVKit
import SwiftUI

struct TelegramVideoPlayerView: View {
    @ObservedObject private var pm = PlayerManager.shared
    @StateObject private var bookmarks = BookmarksStore.shared
    @StateObject private var downloads = DownloadStore.shared
    @StateObject private var watchHistory = WatchHistoryStore.shared
    @StateObject private var settings = AppSettingsStore.shared

    @State private var workspaceTab = 0 // 0: Up Next, 1: Timestamps, 2: Notes
    @State private var showingTimestampSheet = false
    @State private var newTimestampTitle = ""
    @State private var newTimestampTag = "Important"
    @State private var hudMessage: String?
    @State private var showControlsOverlay = true
    @State private var touchLocked = false
    @State private var isFullscreen = false
    @State private var showingSpeedSheet = false
    @State private var previewImageNote: LectureImageNote?

    var body: some View {
        VStack(spacing: 0) {
            videoSurface
            if !isFullscreen {
                workspaceSection
            }
        }
        .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
        .sheet(isPresented: $showingTimestampSheet) {
            timestampSheet
        }
        .confirmationDialog("Playback & Loop", isPresented: $showingSpeedSheet) {
            ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0], id: \.self) { rate in
                Button(String(format: "%.2gx", rate)) {
                    pm.setSpeed(Float(rate))
                }
            }
            Button("Set Loop A (\(formatTime(pm.currentSeconds)))") {
                pm.loopStartSeconds = pm.currentSeconds
            }
            Button("Set Loop B (\(formatTime(pm.currentSeconds)))") {
                pm.loopEndSeconds = pm.currentSeconds
            }
            if pm.loopStartSeconds != nil || pm.loopEndSeconds != nil {
                Button("Clear A-B Loop", role: .destructive) {
                    pm.loopStartSeconds = nil
                    pm.loopEndSeconds = nil
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(item: $previewImageNote) { note in
            LectureImageNoteDetailSheet(note: note) {
                pm.seek(toSeconds: Double(note.timestampMs) / 1000.0)
                previewImageNote = nil
            }
        }
    }

    // MARK: - Video Surface

    private var videoSurface: some View {
        ZStack {
            if case .failed(let message) = pm.playbackState {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.title2)
                        .foregroundStyle(MedVaultTheme.accentRed)
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(MedVaultTheme.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                    Button("Retry") {
                        pm.retryCurrent()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .frame(maxWidth: .infinity)
                .frame(height: isFullscreen ? UIScreen.main.bounds.height * 0.72 : 240)
                .background(Color.black)
            } else if let player = pm.player {
                MedVaultAVPlayerViewController(player: player)
                    .frame(height: isFullscreen ? UIScreen.main.bounds.height * 0.72 : 240)
            } else {
                Rectangle()
                    .fill(Color.black)
                    .frame(height: 240)
                    .overlay(ProgressView().tint(.white))
            }

            if pm.playbackState == .buffering || pm.playbackState == .preparing {
                ProgressView()
                    .tint(.white)
                    .padding(10)
                    .background(.black.opacity(0.55))
                    .clipShape(Circle())
            }

            // Double-tap seek zones
            HStack(spacing: 0) {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        guard !touchLocked else { return }
                        pm.seek(by: -10)
                        showHUD("-10s")
                    }
                    .onTapGesture(count: 1) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showControlsOverlay.toggle()
                        }
                    }

                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        guard !touchLocked else { return }
                        pm.seek(by: 10)
                        showHUD("+10s")
                    }
                    .onTapGesture(count: 1) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showControlsOverlay.toggle()
                        }
                    }
            }
            .onLongPressGesture(minimumDuration: 0.35, pressing: { pressing in
                guard !touchLocked else { return }
                pm.setTemporaryBoost(pressing)
                if pressing {
                    showHUD("2.0x Boost")
                }
            }, perform: {})

            if showControlsOverlay {
                VStack {
                    HStack(spacing: 14) {
                        Button {
                            pm.minimizeToMiniPlayer()
                        } label: {
                            Image(systemName: "chevron.down")
                                .font(.headline)
                                .padding(8)
                                .background(.black.opacity(0.55))
                                .clipShape(Circle())
                        }

                        Spacer()

                        if !touchLocked {
                            Button {
                                captureSlideNote()
                            } label: {
                                Image(systemName: "camera.fill")
                                    .font(.subheadline)
                                    .padding(8)
                                    .background(.black.opacity(0.55))
                                    .clipShape(Circle())
                            }

                            Button {
                                showingSpeedSheet = true
                            } label: {
                                Text(String(format: "%.2gx", pm.playbackRate))
                                    .font(.caption.bold())
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(.black.opacity(0.55))
                                    .clipShape(Capsule())
                            }
                        }

                        Button {
                            touchLocked.toggle()
                        } label: {
                            Image(systemName: touchLocked ? "lock.fill" : "lock.open")
                                .font(.subheadline)
                                .padding(8)
                                .background(.black.opacity(0.55))
                                .clipShape(Circle())
                        }

                        Button {
                            withAnimation { isFullscreen.toggle() }
                        } label: {
                            Image(systemName: isFullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                                .font(.subheadline)
                                .padding(8)
                                .background(.black.opacity(0.55))
                                .clipShape(Circle())
                        }

                        Button {
                            pm.closeCompletely()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.subheadline.bold())
                                .padding(8)
                                .background(.black.opacity(0.55))
                                .clipShape(Circle())
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(12)

                    Spacer()
                }
            }

            if let hudMessage {
                Text(hudMessage)
                    .font(.caption.bold())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.75))
                    .clipShape(Capsule())
            }
        }
        .frame(height: isFullscreen ? UIScreen.main.bounds.height * 0.72 : 240)
    }

    // MARK: - Lecture Workspace

    private var workspaceSection: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let countdown = pm.autoPlayCountdown, let next = pm.nextLectureInPlaylist {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Up next in \(countdown)s")
                                .font(.caption.bold())
                                .foregroundStyle(MedVaultTheme.accentPrimary)
                            Text(next.displayTitle)
                                .font(.caption)
                                .foregroundStyle(MedVaultTheme.textPrimary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Button("Cancel") { pm.cancelAutoPlayNext() }
                            .font(.caption)
                        Button("Play Now") { pm.playNextNow() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.mini)
                    }
                    .padding(10)
                    .background(MedVaultTheme.bgSurfacePrimary)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(pm.currentTitle)
                        .font(.headline)
                        .foregroundStyle(MedVaultTheme.textPrimary)
                    HStack(spacing: 8) {
                        if !pm.currentSubject.isEmpty {
                            Text(pm.currentSubject)
                        }
                        if pm.durationSeconds > 0 {
                            Text("· \(formatTime(pm.durationSeconds))")
                        }
                        if let id = pm.currentStableId, watchHistory.record(for: id)?.completed == true {
                            Text("· COMPLETED")
                                .foregroundStyle(MedVaultTheme.accentGreen)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(MedVaultTheme.textSecondary)
                }

                // 4 Action Tiles
                HStack(spacing: 10) {
                    actionTile(
                        icon: isCurrentBookmarked ? "bookmark.fill" : "bookmark",
                        label: "Bookmark",
                        tint: isCurrentBookmarked ? MedVaultTheme.accentAmber : MedVaultTheme.textPrimary
                    ) {
                        toggleCurrentBookmark()
                    }

                    actionTile(icon: "clock.badge.plus", label: "Timestamp", tint: MedVaultTheme.accentPrimary) {
                        if pm.isPlaying { pm.togglePlayPause() }
                        showingTimestampSheet = true
                    }

                    actionTile(icon: "speedometer", label: String(format: "%.2gx", pm.playbackRate), tint: MedVaultTheme.textPrimary) {
                        showingSpeedSheet = true
                    }

                    if let lecture = pm.activeLecture {
                        let isSaved = downloads.localLecturePath(for: lecture.stableId) != nil
                        let active = downloads.activeDownloads[lecture.stableId]
                        actionTile(
                            icon: isSaved ? "checkmark.circle.fill" : "arrow.down.circle",
                            label: isSaved ? "Saved" : (active != nil ? "\(Int(active!.progress * 100))%" : "Download"),
                            tint: isSaved ? MedVaultTheme.accentGreen : MedVaultTheme.accentPrimary
                        ) {
                            if !isSaved && active == nil {
                                downloads.downloadLecture(lecture)
                            }
                        }
                    }
                }

                // 2 Quick Study Buttons
                HStack(spacing: 10) {
                    Button {
                        if let id = pm.currentStableId {
                            let isDone = watchHistory.record(for: id)?.completed ?? false
                            watchHistory.markCompleted(fileId: id, name: pm.currentTitle, completed: !isDone)
                        }
                    } label: {
                        let isDone = pm.currentStableId.flatMap { watchHistory.record(for: $0)?.completed } ?? false
                        Label(isDone ? "Completed" : "Mark Complete", systemImage: isDone ? "checkmark.circle.fill" : "checkmark.circle")
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(MedVaultTheme.accentGreen)

                    Button {
                        PlannerDatabase.shared.quickAddRevisionTask(
                            title: "Revise: \(pm.currentTitle)",
                            subject: pm.currentSubject.isEmpty ? "Revision" : pm.currentSubject
                        )
                        showHUD("Added to Revision Planner")
                    } label: {
                        Label("Add to Planner", systemImage: "calendar.badge.plus")
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(MedVaultTheme.accentAmber)
                }

                Picker("Workspace", selection: $workspaceTab) {
                    Text("Up Next").tag(0)
                    let tsCount = pm.currentStableId.map { bookmarks.timestamps(for: $0).count } ?? 0
                    Text("Timestamps (\(tsCount))").tag(1)
                    Text("Notes").tag(2)
                }
                .pickerStyle(.segmented)

                if workspaceTab == 0 {
                    upNextList
                } else if workspaceTab == 1 {
                    timestampsList
                } else {
                    notesSection
                }
            }
            .padding(16)
        }
    }

    private var upNextList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Auto-play next", isOn: $settings.autoPlayNext)
                .font(.subheadline)

            if pm.playlist.isEmpty {
                Text("No other lectures in this subject queue.")
                    .font(.caption)
                    .foregroundStyle(MedVaultTheme.textSecondary)
            } else {
                ForEach(pm.playlist) { item in
                    Button {
                        pm.open(lecture: item, playlist: pm.playlist)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.displayTitle)
                                    .font(.subheadline.weight(item.stableId == pm.currentStableId ? .bold : .regular))
                                    .foregroundStyle(item.stableId == pm.currentStableId ? MedVaultTheme.accentPrimary : MedVaultTheme.textPrimary)
                                    .lineLimit(1)
                                if item.durationSeconds > 0 {
                                    Text(formatTime(Double(item.durationSeconds)))
                                        .font(.caption2)
                                        .foregroundStyle(MedVaultTheme.textSecondary)
                                }
                            }
                            Spacer()
                            if item.stableId == pm.currentStableId {
                                Image(systemName: "waveform")
                                    .foregroundStyle(MedVaultTheme.accentPrimary)
                            }
                        }
                        .padding(10)
                        .background(MedVaultTheme.bgSurfacePrimary)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var timestampsList: some View {
        VStack(alignment: .leading, spacing: 10) {
            let list = pm.currentStableId.map { bookmarks.timestamps(for: $0) } ?? []
            HStack {
                Button("+ Add at \(formatTime(pm.currentSeconds))") {
                    if pm.isPlaying { pm.togglePlayPause() }
                    showingTimestampSheet = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                if !list.isEmpty {
                    Button("Copy") {
                        let text = list.map { "\(formatTime(Double($0.timeMs) / 1000.0)) [\($0.tag)] \($0.title)" }.joined(separator: "\n")
                        UIPasteboard.general.string = text
                        showHUD("Copied timestamps")
                    }
                    .font(.caption)
                }
            }

            if list.isEmpty {
                Text("No timestamps saved for this lecture yet.")
                    .font(.caption)
                    .foregroundStyle(MedVaultTheme.textSecondary)
            } else {
                ForEach(list) { ts in
                    HStack {
                        Button {
                            pm.seek(toSeconds: Double(ts.timeMs) / 1000.0)
                        } label: {
                            HStack(spacing: 10) {
                                Text(formatTime(Double(ts.timeMs) / 1000.0))
                                    .font(.caption.monospacedDigit().bold())
                                    .foregroundStyle(MedVaultTheme.accentPrimary)
                                Text(ts.tag)
                                    .font(.caption2)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(MedVaultTheme.bgSurfaceSecondary)
                                    .clipShape(Capsule())
                                Text(ts.title)
                                    .font(.subheadline)
                                    .foregroundStyle(MedVaultTheme.textPrimary)
                            }
                        }
                        .buttonStyle(.plain)
                        Spacer()
                        Button(role: .destructive) {
                            if let id = pm.currentStableId {
                                bookmarks.removeTimestamp(lectureStableId: id, timestamp: ts)
                            }
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption)
                        }
                    }
                    .padding(10)
                    .background(MedVaultTheme.bgSurfacePrimary)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
        }
    }

    private var notesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            let notes = pm.currentStableId.map { bookmarks.imageNotes(for: $0) } ?? []
            if notes.isEmpty {
                Text("Tap the camera icon on the video player to capture a slide note.")
                    .font(.caption)
                    .foregroundStyle(MedVaultTheme.textSecondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(notes) { note in
                            Button {
                                previewImageNote = note
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    if let img = UIImage(contentsOfFile: note.imagePath) {
                                        Image(uiImage: img)
                                            .resizable()
                                            .scaledToFill()
                                            .frame(width: 150, height: 90)
                                            .clipped()
                                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    }
                                    Text(formatTime(Double(note.timestampMs) / 1000.0))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(MedVaultTheme.accentPrimary)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            if !downloads.downloadedPDFs.isEmpty {
                Text("PAIRED OFFLINE PDFs")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(MedVaultTheme.textSecondary)
                ForEach(downloads.downloadedPDFs.prefix(4)) { pdf in
                    NavigationLink {
                        TelegramPDFViewerView(title: pdf.title, stableId: pdf.stableId, localFilePath: pdf.localPath)
                    } label: {
                        HStack {
                            Image(systemName: "doc.richtext")
                                .foregroundStyle(MedVaultTheme.accentGreen)
                            Text(pdf.title)
                                .font(.subheadline)
                                .foregroundStyle(MedVaultTheme.textPrimary)
                                .lineLimit(1)
                            Spacer()
                        }
                        .padding(10)
                        .background(MedVaultTheme.bgSurfacePrimary)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private var timestampSheet: some View {
        NavigationStack {
            Form {
                TextField("Note (e.g. High-yield table)", text: $newTimestampTitle)
                Picker("Tag", selection: $newTimestampTag) {
                    ForEach(["Important", "Doubt", "Revise", "High-Yield"], id: \.self) { tag in
                        Text(tag).tag(tag)
                    }
                }
                .pickerStyle(.segmented)
            }
            .navigationTitle("Add Timestamp (\(formatTime(pm.currentSeconds)))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showingTimestampSheet = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let id = pm.currentStableId {
                            bookmarks.addTimestamp(
                                lectureStableId: id,
                                timeMs: Int64(pm.currentSeconds * 1000),
                                title: newTimestampTitle,
                                tag: newTimestampTag
                            )
                        }
                        newTimestampTitle = ""
                        showingTimestampSheet = false
                    }
                }
            }
        }
    }

    private var isCurrentBookmarked: Bool {
        guard let id = pm.currentStableId else { return false }
        return bookmarks.isBookmarked(type: "video", stableId: id)
    }

    private func toggleCurrentBookmark() {
        guard let lecture = pm.activeLecture else { return }
        bookmarks.toggleBookmark(
            type: "video",
            stableId: lecture.stableId,
            title: lecture.displayTitle,
            edition: settings.activeEdition.rawValue,
            chatId: lecture.chatId,
            topicId: lecture.topicId,
            messageId: lecture.messageId
        )
    }

    private func captureSlideNote() {
        guard let stableId = pm.currentStableId else { return }
        let tsMs = Int64(pm.currentSeconds * 1000)
        pm.captureCurrentFrame { img in
            guard let img else {
                showHUD("Frame capture unavailable")
                return
            }
            _ = bookmarks.saveCapturedImage(
                img,
                lectureStableId: stableId,
                lectureTitle: pm.currentTitle,
                subjectName: pm.currentSubject,
                timestampMs: tsMs
            )
            showHUD("Slide captured to Notes")
        }
    }

    private func actionTile(icon: String, label: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.body)
                    .foregroundStyle(tint)
                Text(label)
                    .font(.caption2)
                    .foregroundStyle(MedVaultTheme.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(MedVaultTheme.bgSurfacePrimary)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func showHUD(_ text: String) {
        hudMessage = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            if hudMessage == text { hudMessage = nil }
        }
    }

    private func formatTime(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }
}

private struct MedVaultAVPlayerViewController: UIViewControllerRepresentable {
    let player: AVPlayer

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.allowsPictureInPicturePlayback = true
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        controller.updatesNowPlayingInfoCenter = true
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: AVPlayerViewController, context: Context) {
        if uiViewController.player !== player {
            uiViewController.player = player
        }
    }

    final class Coordinator: NSObject, AVPlayerViewControllerDelegate {
        func playerViewControllerWillStartPictureInPicture(_ playerViewController: AVPlayerViewController) {
            Task { @MainActor in
                PlayerManager.shared.isPictureInPictureActive = true
            }
        }

        func playerViewControllerDidStopPictureInPicture(_ playerViewController: AVPlayerViewController) {
            Task { @MainActor in
                PlayerManager.shared.isPictureInPictureActive = false
            }
        }

        func playerViewController(
            _ playerViewController: AVPlayerViewController,
            restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
        ) {
            Task { @MainActor in
                PlayerManager.shared.isPictureInPictureActive = false
                PlayerManager.shared.expandFromMiniPlayer()
                completionHandler(true)
            }
        }
    }
}

