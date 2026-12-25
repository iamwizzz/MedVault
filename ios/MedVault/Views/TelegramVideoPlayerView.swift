import AVFoundation
import AVKit
import MediaPlayer
import SwiftUI

enum PlayerTimelineMath {
    static func fraction(forSeconds seconds: Double, duration: Double) -> Double {
        guard seconds.isFinite, duration.isFinite, duration > 0 else { return 0 }
        return min(max(seconds / duration, 0), 1)
    }

    static func seconds(atLocationX x: CGFloat, width: CGFloat, duration: Double) -> Double {
        guard x.isFinite, width.isFinite, width > 0, duration.isFinite, duration > 0 else { return 0 }
        let fraction = min(max(x / width, 0), 1)
        return Double(fraction) * duration
    }
}

struct TelegramVideoPlayerView: View {
    @ObservedObject private var pm = PlayerManager.shared
    @ObservedObject private var guardMgr = TelegramTdLibGuard.shared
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
    @State private var controlsAutoHideToken = UUID()
    @State private var touchLocked = false
    @State private var showingSpeedSheet = false
    @State private var previewImageNote: LectureImageNote?
    @State private var openedPDF: DownloadedPDF?

    @State private var isScrubbing = false
    @State private var scrubSeconds: Double = 0
    @State private var dragStartValue: Float = 0
    @State private var dragKind: DragKind?

    private enum DragKind {
        case brightness
        case volume
    }

    var body: some View {
        let isHiddenForMini = !pm.isPresentedFullscreen

        GeometryReader { outer in
            ZStack(alignment: .top) {
                if !isHiddenForMini {
                    MedVaultTheme.bgCanvas.ignoresSafeArea()
                }

                // Single persistent player layer + AVPictureInPictureController host.
                if let player = pm.player {
                    ZStack {
                        if !isHiddenForMini {
                            Color.black
                        }
                        MedVaultPlayerLayerView(player: player)
                    }
                    .frame(
                        width: isHiddenForMini ? 1 : outer.size.width,
                        height: isHiddenForMini ? 1 : (pm.isLandscapeFullscreen ? outer.size.height : 240)
                    )
                    .opacity(isHiddenForMini ? 0.01 : 1.0)
                    .allowsHitTesting(false)
                    .ignoresSafeArea(edges: pm.isLandscapeFullscreen ? .all : [])
                }

                if !isHiddenForMini {
                    VStack(spacing: 0) {
                        videoSurfaceControls(height: pm.isLandscapeFullscreen ? outer.size.height : 240)
                        if !pm.isLandscapeFullscreen {
                            workspaceSection
                        }
                    }
                    .ignoresSafeArea(edges: pm.isLandscapeFullscreen ? .all : [])
                }
            }
        }
        .sheet(isPresented: $showingTimestampSheet) {
            timestampSheet
        }
        .sheet(item: $previewImageNote) { note in
            LectureImageNoteDetailSheet(note: note) {
                pm.seek(toSeconds: Double(note.timestampMs) / 1000.0)
                previewImageNote = nil
            }
        }
        .sheet(item: $openedPDF) { pdf in
            NavigationStack {
                TelegramPDFViewerView(title: pdf.title, stableId: pdf.stableId, localFilePath: pdf.localPath)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close") { openedPDF = nil }
                        }
                    }
            }
        }
        .onChange(of: pm.isPlaying) { playing in
            if playing {
                scheduleAutoHide()
            } else {
                showControlsOverlay = true
            }
        }
    }

    // MARK: - Video Controls & Gestures (Layered Over Persistent AVPlayerLayer)

    private func videoSurfaceControls(height surfaceHeight: CGFloat) -> some View {
        GeometryReader { geo in
            let width = geo.size.width
            let height = geo.size.height

            ZStack {
                Color.clear

                // Gesture layer sits BELOW the interactive controls overlay and yields when controls are visible.
                gestureSurface(width: width, height: height)
                    .allowsHitTesting(!showControlsOverlay)

                // Error overlay (takes precedence)
                if case .failed(let message) = pm.playbackState {
                    errorOverlay(message: message)
                        .zIndex(20)
                } else if showControlsOverlay {
                    controlsOverlay
                        .zIndex(10)
                        .transition(.opacity)
                } else if touchLocked {
                    VStack {
                        HStack {
                            Spacer()
                            Button {
                                touchLocked = false
                                showControlsOverlay = true
                                scheduleAutoHide()
                            } label: {
                                Label("Tap to unlock", systemImage: "lock.fill")
                                    .font(.caption.bold())
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(.black.opacity(0.72))
                                    .foregroundStyle(.white)
                                    .clipShape(Capsule())
                            }
                        }
                        .padding(14)
                        Spacer()
                    }
                    .zIndex(15)
                }

                if let hudMessage {
                    Text(hudMessage)
                        .font(.caption.bold())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.black.opacity(0.78))
                        .clipShape(Capsule())
                        .allowsHitTesting(false)
                        .zIndex(25)
                }

                if guardMgr.floodWaitRemainingSeconds > 0 {
                    VStack {
                        Spacer()
                        Text("Server cooling down: \(guardMgr.floodWaitRemainingSeconds)s")
                            .font(.caption2.bold())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(MedVaultTheme.accentAmber.opacity(0.85))
                            .clipShape(Capsule())
                            .padding(.bottom, 56)
                    }
                    .allowsHitTesting(false)
                    .zIndex(25)
                }
            }
        }
        .frame(height: surfaceHeight)
    }

    private func gestureSurface(width: CGFloat, height: CGFloat) -> some View {
        HStack(spacing: 0) {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    guard !touchLocked else { return }
                    pm.seek(by: -10)
                    showHUD("-10s")
                }
                .onTapGesture(count: 1) {
                    toggleControls()
                }
                .gesture(verticalAdjustGesture(kind: .brightness, height: height))

            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    guard !touchLocked else { return }
                    pm.seek(by: 10)
                    showHUD("+10s")
                }
                .onTapGesture(count: 1) {
                    toggleControls()
                }
                .gesture(verticalAdjustGesture(kind: .volume, height: height))
        }
        .frame(width: width, height: height)
    }

    private func verticalAdjustGesture(kind: DragKind, height: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 16)
            .onChanged { value in
                guard !touchLocked else { return }
                guard abs(value.translation.height) > abs(value.translation.width) else { return }
                if dragKind == nil {
                    dragKind = kind
                    if kind == .brightness {
                        dragStartValue = Float(currentScreenBrightness())
                    } else {
                        dragStartValue = AVAudioSession.sharedInstance().outputVolume
                    }
                }
                guard dragKind == kind else { return }
                let delta = Float(-value.translation.height / max(height, 120))
                let next = min(max(dragStartValue + delta, kind == .brightness ? 0.02 : 0.0), 1.0)
                if kind == .brightness {
                    setScreenBrightness(CGFloat(next))
                    showHUD("Brightness \(Int(next * 100))%")
                } else {
                    SystemVolumeHelper.setVolume(next)
                    showHUD("Volume \(Int(next * 100))%")
                }
            }
            .onEnded { _ in
                dragKind = nil
            }
    }

    private var controlsOverlay: some View {
        ZStack {
            LinearGradient(
                colors: [.black.opacity(0.65), .black.opacity(0.18), .black.opacity(0.72)],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                // Top Bar
                HStack(spacing: 10) {
                    controlCircleButton(icon: "chevron.down") {
                        pm.minimizeToMiniPlayer()
                    }

                    if pm.isLandscapeFullscreen {
                        Text(pm.currentTitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                    }

                    Spacer()

                    if !touchLocked {
                        controlCircleButton(icon: "camera.fill") {
                            captureSlideNote()
                            scheduleAutoHide()
                        }

                        Menu {
                            ForEach([1.0, 1.5, 1.75, 2.0, 2.5], id: \.self) { rate in
                                Button {
                                    pm.setSpeed(Float(rate))
                                    scheduleAutoHide()
                                } label: {
                                    HStack {
                                        Text(String(format: "%.2gx", rate))
                                        if abs(Double(pm.playbackRate) - rate) < 0.01 {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                        } label: {
                            Text(String(format: "%.2gx", pm.playbackRate))
                                .font(.caption.bold())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(.black.opacity(0.55))
                                .clipShape(Capsule())
                        }

                        if pm.isPictureInPicturePossible || pm.isPictureInPictureActive {
                            controlCircleButton(icon: pm.isPictureInPictureActive ? "pip.exit" : "pip.enter") {
                                pm.togglePictureInPicture()
                            }
                        }
                    }

                    controlCircleButton(icon: touchLocked ? "lock.fill" : "lock.open") {
                        touchLocked.toggle()
                        if touchLocked {
                            showControlsOverlay = false
                        } else {
                            showControlsOverlay = true
                            scheduleAutoHide()
                        }
                    }

                    if !touchLocked {
                        controlCircleButton(icon: pm.isLandscapeFullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") {
                            pm.setLandscapeFullscreen(!pm.isLandscapeFullscreen)
                            scheduleAutoHide()
                        }

                        controlCircleButton(icon: "xmark") {
                            pm.closeCompletely()
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 10)

                Spacer()
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if !isScrubbing { toggleControls() }
                    }

                // Center Playback Controls
                if !touchLocked {
                    HStack(spacing: 34) {
                        Button {
                            pm.seek(by: -10)
                            scheduleAutoHide()
                        } label: {
                            Image(systemName: "gobackward.10")
                                .font(.title2.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(width: 48, height: 48)
                                .background(.black.opacity(0.45))
                                .clipShape(Circle())
                        }

                        Button {
                            pm.togglePlayPause()
                            scheduleAutoHide()
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(.black.opacity(0.55))
                                    .frame(width: 60, height: 60)
                                if pm.playbackState == .buffering || pm.playbackState == .preparing {
                                    ProgressView()
                                        .tint(.white)
                                } else {
                                    Image(systemName: pm.isPlaying ? "pause.fill" : "play.fill")
                                        .font(.title.weight(.bold))
                                        .foregroundStyle(.white)
                                }
                            }
                        }

                        Button {
                            pm.seek(by: 10)
                            scheduleAutoHide()
                        } label: {
                            Image(systemName: "goforward.10")
                                .font(.title2.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(width: 48, height: 48)
                                .background(.black.opacity(0.45))
                                .clipShape(Circle())
                        }
                    }
                }

                Spacer()
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if !isScrubbing { toggleControls() }
                    }

                // Bottom Timeline & Time Readout
                if !touchLocked {
                    VStack(spacing: 4) {
                        timelineScrubber
                        HStack {
                            Text("\(formatTime(isScrubbing ? scrubSeconds : pm.currentSeconds)) / \(formatTime(pm.durationSeconds))")
                                .font(.caption2.monospacedDigit().weight(.medium))
                                .foregroundStyle(.white.opacity(0.92))

                            Spacer()

                            if let a = pm.loopStartSeconds {
                                Button {
                                    pm.loopStartSeconds = nil
                                    pm.loopEndSeconds = nil
                                } label: {
                                    let bText = pm.loopEndSeconds.map { formatTime($0) } ?? "…"
                                    Text("A-B \(formatTime(a))-\(bText) ×")
                                        .font(.caption2.bold())
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(MedVaultTheme.accentPrimary.opacity(0.85))
                                        .clipShape(Capsule())
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
                }
            }
        }
    }

    private var timelineScrubber: some View {
        let fallbackDuration = Double(pm.activeLecture?.durationSeconds ?? 0)
        let duration = max(pm.durationSeconds > 0 ? pm.durationSeconds : fallbackDuration, 1)
        let canSeek = (pm.durationSeconds > 0 || fallbackDuration > 0)
        let markers = pm.currentStableId.map { bookmarks.timestamps(for: $0) } ?? []
        let displayed = isScrubbing ? scrubSeconds : pm.currentSeconds
        let progress = PlayerTimelineMath.fraction(forSeconds: displayed, duration: duration)

        return GeometryReader { geo in
            let w = max(geo.size.width, 1)
            let thumbSize: CGFloat = isScrubbing ? 16 : 13

            ZStack(alignment: .leading) {
                // Background track
                Capsule()
                    .fill(Color.white.opacity(0.32))
                    .frame(height: isScrubbing ? 6 : 4)

                // Active progress track
                Capsule()
                    .fill(MedVaultTheme.accentPrimary)
                    .frame(width: max(0, CGFloat(progress) * w), height: isScrubbing ? 6 : 4)

                // A-B Loop segment
                if let a = pm.loopStartSeconds, let b = pm.loopEndSeconds, b > a, duration > 0 {
                    let xStart = CGFloat(min(max(a / duration, 0), 1)) * w
                    let xWidth = max(CGFloat(min(max((b - a) / duration, 0), 1)) * w, 2)
                    Capsule()
                        .fill(MedVaultTheme.accentAmber.opacity(0.65))
                        .frame(width: xWidth, height: 6)
                        .offset(x: xStart)
                }

                // Timestamp markers
                ForEach(markers) { ts in
                    let frac = min(max((Double(ts.timeMs) / 1000.0) / duration, 0), 1)
                    Circle()
                        .fill(MedVaultTheme.accentAmber)
                        .frame(width: 6, height: 6)
                        .offset(x: max(0, CGFloat(frac) * w - 3))
                }

                // Draggable thumb
                Circle()
                    .fill(Color.white)
                    .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                    .frame(width: thumbSize, height: thumbSize)
                    .offset(x: min(max(CGFloat(progress) * w - thumbSize / 2, 0), max(0, w - thumbSize)))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            // Only this narrow transparent hit target owns scrubbing.
            // The surrounding timeline layout remains available to adjacent controls.
            .overlay {
                Rectangle()
                    .fill(Color.clear)
                    .frame(height: 26)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                guard canSeek else { return }
                                isScrubbing = true
                                controlsAutoHideToken = UUID()
                                scrubSeconds = PlayerTimelineMath.seconds(
                                    atLocationX: value.location.x,
                                    width: w,
                                    duration: duration
                                )
                            }
                            .onEnded { value in
                                guard canSeek else {
                                    isScrubbing = false
                                    return
                                }
                                let target = PlayerTimelineMath.seconds(
                                    atLocationX: value.location.x,
                                    width: w,
                                    duration: duration
                                )
                                scrubSeconds = target
                                pm.seek(toSeconds: target)
                                isScrubbing = false
                                scheduleAutoHide()
                            }
                    )
            }
        }
        .frame(height: 28)
    }

    private func errorOverlay(message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title2)
                .foregroundStyle(MedVaultTheme.accentRed)
            Text(message)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.9))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            HStack(spacing: 12) {
                Button("Retry") {
                    pm.retryCurrent()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button("Close") {
                    pm.closeCompletely()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.92))
    }

    private func controlCircleButton(icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(.black.opacity(0.55))
                .clipShape(Circle())
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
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
                        if pm.isPlaying { pm.pause() }
                        showingTimestampSheet = true
                    }

                    Menu {
                        ForEach([1.0, 1.5, 1.75, 2.0, 2.5], id: \.self) { rate in
                            Button {
                                pm.setSpeed(Float(rate))
                            } label: {
                                HStack {
                                    Text(String(format: "%.2gx", rate))
                                    if abs(Double(pm.playbackRate) - rate) < 0.01 {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: "speedometer")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(MedVaultTheme.textPrimary)
                            Text(String(format: "%.2gx", pm.playbackRate))
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(MedVaultTheme.textSecondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(MedVaultTheme.bgSurfacePrimary)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    if let lecture = pm.activeLecture {
                        let isSaved = downloads.localLecturePath(for: lecture.stableId) != nil
                        if isSaved {
                            actionTile(icon: "checkmark.circle.fill", label: "Saved", tint: MedVaultTheme.accentGreen) {}
                        } else if let active = downloads.activeDownloads[lecture.stableId] {
                            let label: String = {
                                switch active.status {
                                case .paused: return "Paused"
                                case .failed: return "Retry"
                                case .queued: return "Queued"
                                case .downloading: return "\(Int(active.progress * 100))%"
                                }
                            }()
                            actionTile(icon: active.status == .failed ? "arrow.clockwise" : "pause.circle", label: label, tint: MedVaultTheme.accentAmber) {
                                if active.status == .downloading || active.status == .queued {
                                    downloads.pauseDownload(stableId: lecture.stableId)
                                } else {
                                    downloads.resumeDownload(stableId: lecture.stableId)
                                }
                            }
                        } else {
                            actionTile(icon: "arrow.down.circle", label: "Download", tint: MedVaultTheme.accentPrimary) {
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
                    if pm.isPlaying { pm.pause() }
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
                    Button {
                        openedPDF = pdf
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
                    .buttonStyle(.plain)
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

    private func toggleControls() {
        withAnimation(.easeInOut(duration: 0.2)) {
            showControlsOverlay.toggle()
        }
        if showControlsOverlay && pm.isPlaying {
            scheduleAutoHide()
        }
    }

    private func scheduleAutoHide() {
        let token = UUID()
        controlsAutoHideToken = token
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) {
            if controlsAutoHideToken == token && pm.isPlaying && !isScrubbing && !showingSpeedSheet && !showingTimestampSheet {
                withAnimation(.easeInOut(duration: 0.25)) {
                    showControlsOverlay = false
                }
            }
        }
    }

    private var isCurrentBookmarked: Bool {
        guard let id = pm.currentStableId else { return false }
        return bookmarks.isBookmarked(type: "video", stableId: id)
    }

    private func toggleCurrentBookmark() {
        if let lecture = pm.activeLecture {
            bookmarks.toggleBookmark(
                type: "video",
                stableId: lecture.stableId,
                title: lecture.displayTitle,
                edition: settings.activeEdition.rawValue,
                chatId: lecture.chatId,
                topicId: lecture.topicId,
                messageId: lecture.messageId
            )
        } else if let downloaded = pm.activeDownloaded {
            bookmarks.toggleBookmark(
                type: "video",
                stableId: downloaded.fileId,
                title: downloaded.name,
                edition: settings.activeEdition.rawValue,
                chatId: downloaded.chatId,
                topicId: downloaded.topicId,
                messageId: downloaded.messageId
            )
        }
    }

    private func captureSlideNote() {
        guard let stableId = pm.currentStableId else { return }
        let tsMs = Int64(pm.currentSeconds * 1000)
        pm.captureCurrentFrame { img in
            guard let img else {
                showHUD("Frame capture unavailable")
                return
            }
            guard bookmarks.saveCapturedImage(
                img,
                lectureStableId: stableId,
                lectureTitle: pm.currentTitle,
                subjectName: pm.currentSubject,
                timestampMs: tsMs
            ) != nil else {
                showHUD("Couldn't save slide note")
                return
            }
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

    private func currentScreenBrightness() -> CGFloat {
        let screen = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.screen
        return screen?.brightness ?? 0.5
    }

    private func setScreenBrightness(_ value: CGFloat) {
        let screen = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.screen
        screen?.brightness = value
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

// MARK: - System Volume Adjuster (hidden MPVolumeView slider)

private enum SystemVolumeHelper {
    private static let volumeView: MPVolumeView = {
        let view = MPVolumeView(frame: CGRect(x: -1000, y: -1000, width: 1, height: 1))
        view.isHidden = false
        return view
    }()

    static func setVolume(_ value: Float) {
        if volumeView.superview == nil,
           let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap({ $0.windows })
            .first(where: { $0.isKeyWindow }) {
            window.addSubview(volumeView)
        }
        if let slider = volumeView.subviews.first(where: { $0 is UISlider }) as? UISlider {
            slider.value = value
        }
    }
}

// MARK: - AVPlayerLayer + Real Native AVPictureInPictureController

private struct MedVaultPlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> PlayerLayerUIView {
        let view = PlayerLayerUIView()
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        context.coordinator.setupPiP(for: view.playerLayer)
        return view
    }

    func updateUIView(_ uiView: PlayerLayerUIView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
    }

    static func dismantleUIView(_ uiView: PlayerLayerUIView, coordinator: Coordinator) {
        coordinator.teardownPiP()
    }

    final class PlayerLayerUIView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    final class Coordinator: NSObject, AVPictureInPictureControllerDelegate {
        private var pipController: AVPictureInPictureController?

        func setupPiP(for layer: AVPlayerLayer) {
            guard AVPictureInPictureController.isPictureInPictureSupported() else { return }
            let controller = AVPictureInPictureController(playerLayer: layer)
            controller?.canStartPictureInPictureAutomaticallyFromInline = true
            controller?.delegate = self
            self.pipController = controller
            Task { @MainActor in
                PlayerManager.shared.attachPictureInPictureController(controller)
            }
        }

        func teardownPiP() {
            pipController?.delegate = nil
            pipController = nil
            Task { @MainActor in
                PlayerManager.shared.attachPictureInPictureController(nil)
            }
        }

        func pictureInPictureControllerWillStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
            Task { @MainActor in
                PlayerManager.shared.isPictureInPictureActive = true
            }
        }

        func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
            Task { @MainActor in
                PlayerManager.shared.isPictureInPictureActive = false
            }
        }

        func pictureInPictureController(
            _ pictureInPictureController: AVPictureInPictureController,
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
