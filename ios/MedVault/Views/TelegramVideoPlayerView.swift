import AVFoundation
import AVKit
import MediaPlayer
import SwiftUI
import UIKit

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
    private static let speedOptions: [Double] = [1.0, 1.25, 1.5, 1.75, 2.0]

    @ObservedObject private var pm = PlayerManager.shared
    @ObservedObject private var guardMgr = TelegramTdLibGuard.shared
    @ObservedObject private var bookmarks = BookmarksStore.shared
    @ObservedObject private var downloads = DownloadStore.shared
    @ObservedObject private var watchHistory = WatchHistoryStore.shared
    @ObservedObject private var settings = AppSettingsStore.shared

    @State private var workspaceTab = 0 // 0: Up Next, 1: Timestamps, 2: Notes
    @State private var showingTimestampSheet = false
    @State private var newTimestampTitle = ""
    @State private var newTimestampTag = "Important"
    @State private var hudMessage: String?
    @State private var hudIcon: String?
    @State private var seekPulseSide: SeekPulseSide?
    @State private var seekPulseAmount: Int = 10
    @State private var showControlsOverlay = true
    @State private var controlsAutoHideToken = UUID()
    @State private var touchLocked = false
    @State private var showUnlockHint = false
    @State private var showRemainingTime = true
    @State private var isBoosting2x = false
    @State private var previewImageNote: LectureImageNote?
    @State private var openedPDF: DownloadedPDF?

    @State private var isScrubbing = false
    @State private var scrubSeconds: Double = 0
    @State private var dragStartValue: Float = 0
    @State private var dragKind: DragKind?
    @State private var levelIndicatorValue: Float = 0
    @State private var levelIndicatorKind: DragKind?

    private enum DragKind {
        case brightness
        case volume
    }

    private enum SeekPulseSide {
        case backward
        case forward
    }

    var body: some View {
        let isHiddenForMini = !pm.isPresentedFullscreen

        GeometryReader { outer in
            let safe = outer.safeAreaInsets
            let portraitVideoHeight = min(max(outer.size.width * 9.0 / 16.0, 224), max(outer.size.height * 0.42, 236))
            let videoHeight = pm.isLandscapeFullscreen ? outer.size.height : portraitVideoHeight

            ZStack(alignment: .top) {
                if !isHiddenForMini {
                    MedVaultTheme.bgCanvas.ignoresSafeArea()
                }

                // Persistent AVPlayerLayer + AVPictureInPictureController host.
                // Never torn down during mini-player or PiP transitions.
                if let player = pm.player {
                    ZStack {
                        if !isHiddenForMini {
                            Color.black
                        }
                        MedVaultPlayerLayerView(player: player, isFillMode: pm.isFillMode)
                    }
                    .frame(
                        width: isHiddenForMini ? 1 : outer.size.width,
                        height: isHiddenForMini ? 1 : videoHeight
                    )
                    .opacity(isHiddenForMini ? 0.01 : 1.0)
                    .allowsHitTesting(false)
                    .ignoresSafeArea(edges: pm.isLandscapeFullscreen ? .all : [])
                }

                if !isHiddenForMini {
                    // Never apply .ignoresSafeArea() to interactive controls —
                    // Apple HIG / SwiftUI safe-area layout keeps buttons out of the
                    // Dynamic Island, notch, and Home Indicator gesture zones.
                    VStack(spacing: 0) {
                        videoSurfaceControls(
                            height: videoHeight,
                            safeInsets: pm.isLandscapeFullscreen ? safe : EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0),
                            isFullscreen: pm.isLandscapeFullscreen
                        )
                        if !pm.isLandscapeFullscreen {
                            workspaceSection
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(pm.isLandscapeFullscreen && !showControlsOverlay)
        .persistentSystemOverlays(pm.isLandscapeFullscreen ? .hidden : .automatic)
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
                withAnimation(.easeOut(duration: 0.18)) {
                    showControlsOverlay = true
                }
            }
        }
        .onDisappear {
            if isBoosting2x {
                isBoosting2x = false
                pm.setTemporaryBoost(false)
            }
        }
    }

    // MARK: - Video Surface & Native Controls

    private func videoSurfaceControls(height surfaceHeight: CGFloat, safeInsets: EdgeInsets, isFullscreen: Bool) -> some View {
        GeometryReader { geo in
            let width = geo.size.width
            let height = geo.size.height

            ZStack {
                // Gesture layer only handles touches when controls are hidden (or locked),
                // so it never competes with player buttons, menus, AirPlay, or the scrubber.
                gestureSurface(width: width, height: height)
                    .allowsHitTesting(!showControlsOverlay)

                // Double-tap seek ripple pills
                if let side = seekPulseSide {
                    HStack {
                        if side == .forward { Spacer() }
                        VStack(spacing: 4) {
                            Image(systemName: side == .backward ? "gobackward.10" : "goforward.10")
                                .font(.title2.weight(.semibold))
                            Text("\(side == .backward ? "-" : "+")\(seekPulseAmount)s")
                                .font(.caption2.weight(.bold).monospacedDigit())
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
                        .padding(side == .backward ? .leading : .trailing, max(safeInsets.leading, safeInsets.trailing, 24))
                        if side == .backward { Spacer() }
                    }
                    .allowsHitTesting(false)
                    .transition(.scale(scale: 0.88).combined(with: .opacity))
                    .zIndex(18)
                }

                // Vertical Brightness / Volume level bar (opposite side of thumb)
                if let kind = levelIndicatorKind {
                    HStack {
                        if kind == .brightness { Spacer() }
                        VStack(spacing: 6) {
                            Image(systemName: kind == .brightness ? "sun.max.fill" : (levelIndicatorValue <= 0.02 ? "speaker.slash.fill" : "speaker.wave.2.fill"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                            GeometryReader { barGeo in
                                ZStack(alignment: .bottom) {
                                    Capsule()
                                        .fill(.white.opacity(0.24))
                                    Capsule()
                                        .fill(.white)
                                        .frame(height: max(2, barGeo.size.height * CGFloat(min(max(levelIndicatorValue, 0), 1))))
                                }
                            }
                            .frame(width: 5, height: 74)
                            Text("\(Int(round(levelIndicatorValue * 100)))%")
                                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 10)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
                        .padding(kind == .brightness ? .trailing : .leading, max(safeInsets.leading, safeInsets.trailing, 16))
                        if kind == .volume { Spacer() }
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity)
                    .zIndex(19)
                }

                // Temporary 2x Speed Boost badge
                if isBoosting2x {
                    VStack {
                        HStack(spacing: 5) {
                            Image(systemName: "forward.fill")
                                .font(.caption2.bold())
                                .foregroundStyle(MedVaultTheme.accentPrimary)
                            Text("2× Speed")
                                .font(.caption.bold())
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(MedVaultTheme.accentPrimary.opacity(0.5), lineWidth: 0.75))
                        .padding(.top, max(safeInsets.top, 10) + 4)
                        Spacer()
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity)
                    .zIndex(22)
                }

                // Error overlay (highest precedence)
                if case .failed(let message) = pm.playbackState {
                    errorOverlay(message: message, safeInsets: safeInsets)
                        .zIndex(30)
                } else if showControlsOverlay && !touchLocked {
                    controlsOverlay(safeInsets: safeInsets, isFullscreen: isFullscreen, width: width)
                        .zIndex(10)
                        .transition(.opacity)
                } else if touchLocked {
                    touchLockedOverlay(safeInsets: safeInsets)
                        .zIndex(15)
                }

                // Center buffering indicator when controls are hidden
                if !showControlsOverlay && !touchLocked && (pm.playbackState == .buffering || pm.playbackState == .preparing) {
                    ProgressView()
                        .controlSize(.large)
                        .tint(.white)
                        .padding(14)
                        .background(.ultraThinMaterial, in: Circle())
                        .allowsHitTesting(false)
                        .zIndex(12)
                }

                // Transient status HUD (e.g., Slide captured, A–B Loop set)
                if let hudMessage {
                    VStack {
                        HStack(spacing: 6) {
                            if let hudIcon {
                                Image(systemName: hudIcon)
                                    .font(.caption.bold())
                                    .foregroundStyle(MedVaultTheme.accentPrimary)
                            }
                            Text(hudMessage)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
                        .padding(.top, max(safeInsets.top, 10) + (isFullscreen ? 48 : 42))
                        Spacer()
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity)
                    .zIndex(25)
                }

                // TDLib flood cooldown banner
                if guardMgr.floodWaitRemainingSeconds > 0 {
                    VStack {
                        Spacer()
                        Label("Server cooling down: \(guardMgr.floodWaitRemainingSeconds)s", systemImage: "hourglass")
                            .font(.caption2.bold())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(MedVaultTheme.accentAmber.opacity(0.9), in: Capsule())
                            .padding(.bottom, max(safeInsets.bottom, 6) + (showControlsOverlay ? 72 : 12))
                    }
                    .allowsHitTesting(false)
                    .zIndex(24)
                }
            }
            .environment(\.colorScheme, .dark)
            .clipped()
        }
        .frame(height: surfaceHeight)
    }

    // MARK: - Gesture Layer

    private func gestureSurface(width: CGFloat, height: CGFloat) -> some View {
        HStack(spacing: 0) {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    guard !touchLocked else { revealUnlockHint(); return }
                    performQuickSeek(-10)
                }
                .onTapGesture(count: 1) {
                    if touchLocked { revealUnlockHint() } else { toggleControls() }
                }
                .simultaneousGesture(longPressBoostGesture())
                .simultaneousGesture(verticalAdjustGesture(kind: .brightness, height: height))

            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    guard !touchLocked else { revealUnlockHint(); return }
                    performQuickSeek(10)
                }
                .onTapGesture(count: 1) {
                    if touchLocked { revealUnlockHint() } else { toggleControls() }
                }
                .simultaneousGesture(longPressBoostGesture())
                .simultaneousGesture(verticalAdjustGesture(kind: .volume, height: height))
        }
        .frame(width: width, height: height)
    }

    private func longPressBoostGesture() -> some Gesture {
        LongPressGesture(minimumDuration: 0.45)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .onChanged { value in
                guard !touchLocked, !isScrubbing, dragKind == nil else { return }
                if case .second(true, _) = value, !isBoosting2x {
                    isBoosting2x = true
                    triggerHaptic(.light)
                    pm.setTemporaryBoost(true)
                }
            }
            .onEnded { _ in
                if isBoosting2x {
                    isBoosting2x = false
                    pm.setTemporaryBoost(false)
                }
            }
    }

    private func verticalAdjustGesture(kind: DragKind, height: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 20)
            .onChanged { value in
                guard !touchLocked, !isScrubbing, !isBoosting2x else { return }
                guard abs(value.translation.height) > abs(value.translation.width) * 1.25 else { return }
                if dragKind == nil {
                    dragKind = kind
                    if kind == .brightness {
                        dragStartValue = Float(currentScreenBrightness())
                    } else {
                        dragStartValue = AVAudioSession.sharedInstance().outputVolume
                    }
                }
                guard dragKind == kind else { return }
                let delta = Float(-value.translation.height / max(height, 140))
                let next = min(max(dragStartValue + delta, kind == .brightness ? 0.02 : 0.0), 1.0)
                if kind == .brightness {
                    setScreenBrightness(CGFloat(next))
                } else {
                    SystemVolumeHelper.setVolume(next)
                }
                levelIndicatorKind = kind
                levelIndicatorValue = next
            }
            .onEnded { _ in
                dragKind = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
                    if dragKind == nil {
                        withAnimation(.easeOut(duration: 0.2)) {
                            levelIndicatorKind = nil
                        }
                    }
                }
            }
    }

    // MARK: - Touch Lock Overlay

    private func touchLockedOverlay(safeInsets: EdgeInsets) -> some View {
        ZStack {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { revealUnlockHint() }

            if showUnlockHint {
                VStack {
                    Button {
                        triggerHaptic(.medium)
                        touchLocked = false
                        showUnlockHint = false
                        withAnimation(.easeOut(duration: 0.2)) {
                            showControlsOverlay = true
                        }
                        scheduleAutoHide()
                    } label: {
                        Label("Locked · Tap to unlock", systemImage: "lock.open.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(Capsule().strokeBorder(MedVaultTheme.accentPrimary.opacity(0.6), lineWidth: 0.75))
                    }
                    .buttonStyle(.plain)
                    .padding(.top, max(safeInsets.top, 12))
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }

    // MARK: - 3-Zone Native iOS Controls Overlay

    private func controlsOverlay(safeInsets: EdgeInsets, isFullscreen: Bool, width: CGFloat) -> some View {
        // Parent VStack already respects SwiftUI safe area, so do not double-add safeInsets.
        let hPad: CGFloat = isFullscreen ? 14 : 12
        let topPad: CGFloat = isFullscreen ? 10 : 8
        let bottomPad: CGFloat = isFullscreen ? 10 : 8
        let isCompactWidth = width < 390

        return ZStack {
            // Subtle Apple-style vignette gradients (never washes out the video)
            VStack(spacing: 0) {
                LinearGradient(
                    colors: [.black.opacity(0.68), .black.opacity(0.0)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: isFullscreen ? 96 : 64)

                Spacer(minLength: 0)

                LinearGradient(
                    colors: [.black.opacity(0.0), .black.opacity(0.78)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: isFullscreen ? 124 : 92)
            }
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                // TOP BAR: Minimal left + single frosted right utility capsule (zero overlap)
                HStack(alignment: .center, spacing: 10) {
                    glassCircleButton(icon: "chevron.down", size: isFullscreen ? 42 : 40, iconSize: 15, label: "Minimize") {
                        triggerHaptic(.light)
                        pm.minimizeToMiniPlayer()
                    }

                    if isFullscreen {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(pm.currentTitle)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            if !pm.currentSubject.isEmpty {
                                Text(pm.currentSubject)
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.72))
                                    .lineLimit(1)
                            }
                        }
                        .layoutPriority(0)
                    }

                    Spacer(minLength: 6)

                    // Single cohesive top-right frosted action pill
                    HStack(spacing: 2) {
                        pillIconButton(icon: "camera.fill", label: "Capture slide") {
                            triggerHaptic(.light)
                            captureSlideNote()
                            scheduleAutoHide()
                        }

                        if pm.isPictureInPicturePossible || pm.isPictureInPictureActive {
                            pillIconButton(icon: pm.isPictureInPictureActive ? "pip.exit" : "pip.enter", label: "Picture in Picture") {
                                triggerHaptic(.light)
                                pm.togglePictureInPicture()
                            }
                        }

                        pillIconButton(icon: "lock.open", label: "Lock controls") {
                            triggerHaptic(.medium)
                            touchLocked = true
                            withAnimation(.easeOut(duration: 0.18)) {
                                showControlsOverlay = false
                            }
                            revealUnlockHint()
                        }
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 0.5))

                    glassCircleButton(icon: "xmark", size: isFullscreen ? 42 : 40, iconSize: 14, label: "Close") {
                        triggerHaptic(.light)
                        pm.closeCompletely()
                    }
                }
                .padding(.horizontal, hPad)
                .padding(.top, topPad)
                .allowsHitTesting(true)

                Spacer(minLength: 4)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if !isScrubbing { toggleControls() }
                    }

                // CENTER TRANSPORT BAR: Balanced, generous tap targets, never overlaps top/bottom
                HStack(spacing: isFullscreen ? 26 : (isCompactWidth ? 16 : 22)) {
                    if pm.previousLectureInPlaylist != nil || pm.currentSeconds > 5 {
                        Button {
                            triggerHaptic(.light)
                            pm.playPreviousNow()
                            scheduleAutoHide()
                        } label: {
                            Image(systemName: "backward.end.fill")
                                .font(.system(size: isFullscreen ? 18 : 15, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.92))
                                .frame(width: isFullscreen ? 44 : 40, height: isFullscreen ? 44 : 40)
                                .background(.ultraThinMaterial, in: Circle())
                                .overlay(Circle().strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Previous lecture")
                    }

                    Button {
                        triggerHaptic(.light)
                        pm.seek(by: -10)
                        scheduleAutoHide()
                    } label: {
                        Image(systemName: "gobackward.10")
                            .font(.system(size: isFullscreen ? 24 : 20, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: isFullscreen ? 54 : 48, height: isFullscreen ? 54 : 48)
                            .background(.ultraThinMaterial, in: Circle())
                            .overlay(Circle().strokeBorder(.white.opacity(0.16), lineWidth: 0.5))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Back 10 seconds")

                    Button {
                        triggerHaptic(.medium)
                        pm.togglePlayPause()
                        scheduleAutoHide()
                    } label: {
                        ZStack {
                            Circle()
                                .fill(.ultraThinMaterial)
                                .frame(width: isFullscreen ? 68 : 60, height: isFullscreen ? 68 : 60)
                                .overlay(Circle().strokeBorder(.white.opacity(0.24), lineWidth: 0.75))
                                .shadow(color: .black.opacity(0.35), radius: 8, y: 2)
                            if pm.playbackState == .buffering || pm.playbackState == .preparing {
                                ProgressView()
                                    .controlSize(isFullscreen ? .regular : .small)
                                    .tint(.white)
                            } else {
                                Image(systemName: pm.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: isFullscreen ? 28 : 24, weight: .bold))
                                    .foregroundStyle(.white)
                                    .offset(x: pm.isPlaying ? 0 : 1.5)
                            }
                        }
                        .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(pm.isPlaying ? "Pause" : "Play")

                    Button {
                        triggerHaptic(.light)
                        pm.seek(by: 10)
                        scheduleAutoHide()
                    } label: {
                        Image(systemName: "goforward.10")
                            .font(.system(size: isFullscreen ? 24 : 20, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: isFullscreen ? 54 : 48, height: isFullscreen ? 54 : 48)
                            .background(.ultraThinMaterial, in: Circle())
                            .overlay(Circle().strokeBorder(.white.opacity(0.16), lineWidth: 0.5))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Forward 10 seconds")

                    if pm.nextLectureInPlaylist != nil {
                        Button {
                            triggerHaptic(.light)
                            pm.playNextNow()
                            scheduleAutoHide()
                        } label: {
                            Image(systemName: "forward.end.fill")
                                .font(.system(size: isFullscreen ? 18 : 15, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.92))
                                .frame(width: isFullscreen ? 44 : 40, height: isFullscreen ? 44 : 40)
                                .background(.ultraThinMaterial, in: Circle())
                                .overlay(Circle().strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Next lecture")
                    }
                }
                .allowsHitTesting(true)

                Spacer(minLength: 4)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if !isScrubbing { toggleControls() }
                    }

                // BOTTOM BAR: Precision scrubber (Row 1) + Time & Clean Control Strip (Row 2)
                VStack(spacing: isFullscreen ? 8 : 6) {
                    timelineScrubber

                    HStack(alignment: .center, spacing: 8) {
                        // Elapsed & Remaining/Total time (tap to toggle)
                        Button {
                            showRemainingTime.toggle()
                            scheduleAutoHide()
                        } label: {
                            let duration = effectiveDuration
                            let current = isScrubbing ? scrubSeconds : pm.currentSeconds
                            HStack(spacing: 4) {
                                Text(formatTime(current))
                                    .foregroundStyle(.white)
                                Text("/")
                                    .foregroundStyle(.white.opacity(0.45))
                                if showRemainingTime && duration > 0 {
                                    Text("-\(formatTime(max(0, duration - current)))")
                                        .foregroundStyle(.white.opacity(0.78))
                                } else {
                                    Text(formatTime(duration))
                                        .foregroundStyle(.white.opacity(0.78))
                                }
                            }
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .frame(minHeight: 40)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Spacer(minLength: 4)

                        // Active A–B loop badge
                        if let a = pm.loopStartSeconds {
                            Button {
                                triggerHaptic(.light)
                                pm.clearABLoop()
                                showHUD("A–B loop cleared", icon: "repeat")
                                scheduleAutoHide()
                            } label: {
                                let label = pm.loopEndSeconds.map { _ in "A–B ×" } ?? "A: \(formatTime(a))"
                                Text(label)
                                    .font(.caption2.weight(.bold).monospacedDigit())
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(MedVaultTheme.accentPrimary.opacity(0.85), in: Capsule())
                                    .frame(minHeight: 40)
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }

                        // Compact Speed Menu (1x, 1.25x, 1.5x, 1.75x, 2x)
                        speedMenuButton {
                            Text(formatSpeed(Double(pm.playbackRate)))
                                .font(.caption2.weight(.bold).monospacedDigit())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(.ultraThinMaterial, in: Capsule())
                                .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
                                .frame(minWidth: 40, minHeight: 40)
                                .contentShape(Capsule())
                        }

                        // Native AirPlay Route Picker
                        NativeAirPlayButton()
                            .frame(width: 40, height: 40)
                            .contentShape(Circle())

                        // Overflow Menu (A–B Loop, Aspect Fit/Fill, Bookmark, Timestamp, Capture)
                        Menu {
                            Button {
                                pm.cycleABLoop()
                                if pm.loopStartSeconds == nil {
                                    showHUD("A–B loop cleared", icon: "repeat")
                                } else if pm.loopEndSeconds == nil {
                                    showHUD("Loop A set · Tap again for B", icon: "repeat")
                                } else {
                                    showHUD("A–B loop active", icon: "repeat")
                                }
                                scheduleAutoHide()
                            } label: {
                                Label(abLoopMenuTitle, systemImage: "repeat")
                            }

                            Button {
                                pm.isFillMode.toggle()
                                showHUD(pm.isFillMode ? "Zoom: Fill" : "Zoom: Fit", icon: pm.isFillMode ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left")
                                scheduleAutoHide()
                            } label: {
                                Label(pm.isFillMode ? "Video Zoom: Fill (Switch to Fit)" : "Video Zoom: Fit (Switch to Fill)", systemImage: pm.isFillMode ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                            }

                            Divider()

                            Button {
                                toggleCurrentBookmark()
                                showHUD(isCurrentBookmarked ? "Bookmarked" : "Bookmark removed", icon: isCurrentBookmarked ? "bookmark.fill" : "bookmark")
                                scheduleAutoHide()
                            } label: {
                                Label(isCurrentBookmarked ? "Remove Bookmark" : "Bookmark Lecture", systemImage: isCurrentBookmarked ? "bookmark.fill" : "bookmark")
                            }

                            Button {
                                if pm.isPlaying { pm.pause() }
                                showingTimestampSheet = true
                            } label: {
                                Label("Add Timestamp at \(formatTime(pm.currentSeconds))", systemImage: "clock.badge.plus")
                            }

                            Button {
                                captureSlideNote()
                                scheduleAutoHide()
                            } label: {
                                Label("Capture Slide Note", systemImage: "camera.fill")
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 40, height: 40)
                                .background(.ultraThinMaterial, in: Circle())
                                .overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
                                .contentShape(Circle())
                        }
                        .accessibilityLabel("More player controls")

                        // Fullscreen / Portrait toggle
                        Button {
                            triggerHaptic(.light)
                            pm.setLandscapeFullscreen(!isFullscreen)
                            scheduleAutoHide()
                        } label: {
                            Image(systemName: isFullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 40, height: 40)
                                .background(.ultraThinMaterial, in: Circle())
                                .overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(isFullscreen ? "Exit fullscreen" : "Enter fullscreen")
                    }
                }
                .padding(.horizontal, hPad)
                .padding(.bottom, bottomPad)
                .allowsHitTesting(true)
            }
        }
    }

    // MARK: - Precision Native Timeline Scrubber (Single Seek Commit on Release — TDLib Safe)

    private var effectiveDuration: Double {
        let fallback = Double(pm.activeLecture?.durationSeconds ?? 0)
        return pm.durationSeconds > 0 ? pm.durationSeconds : fallback
    }

    private var timelineScrubber: some View {
        let duration = max(effectiveDuration, 1)
        let canSeek = effectiveDuration > 0
        let markers = pm.currentStableId.map { bookmarks.timestamps(for: $0) } ?? []
        let displayed = isScrubbing ? scrubSeconds : pm.currentSeconds
        let progress = PlayerTimelineMath.fraction(forSeconds: displayed, duration: duration)
        let bufferedProgress = PlayerTimelineMath.fraction(forSeconds: pm.bufferedSeconds, duration: duration)

        return GeometryReader { geo in
            let w = max(geo.size.width, 1)
            let trackHeight: CGFloat = isScrubbing ? 7 : 4.5
            let thumbSize: CGFloat = isScrubbing ? 18 : 13
            let thumbCenterX = min(max(CGFloat(progress) * w, thumbSize / 2), max(thumbSize / 2, w - thumbSize / 2))

            ZStack(alignment: .leading) {
                // Base track
                Capsule()
                    .fill(Color.white.opacity(0.24))
                    .frame(height: trackHeight)

                // Buffered track
                Capsule()
                    .fill(Color.white.opacity(0.42))
                    .frame(width: max(0, CGFloat(bufferedProgress) * w), height: trackHeight)

                // Active progress track
                Capsule()
                    .fill(MedVaultTheme.accentPrimary)
                    .frame(width: max(0, CGFloat(progress) * w), height: trackHeight)

                // A–B loop highlight segment
                if let a = pm.loopStartSeconds, let b = pm.loopEndSeconds, b > a {
                    let xStart = CGFloat(PlayerTimelineMath.fraction(forSeconds: a, duration: duration)) * w
                    let xWidth = max(CGFloat(PlayerTimelineMath.fraction(forSeconds: b - a, duration: duration)) * w, 3)
                    Capsule()
                        .fill(MedVaultTheme.accentAmber.opacity(0.85))
                        .frame(width: xWidth, height: trackHeight)
                        .offset(x: xStart)
                }

                // Saved timestamp markers
                ForEach(markers) { ts in
                    let frac = PlayerTimelineMath.fraction(forSeconds: Double(ts.timeMs) / 1000.0, duration: duration)
                    Circle()
                        .fill(MedVaultTheme.accentAmber)
                        .frame(width: 6, height: 6)
                        .offset(x: max(0, CGFloat(frac) * w - 3))
                }

                // Draggable thumb
                Circle()
                    .fill(Color.white)
                    .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
                    .frame(width: thumbSize, height: thumbSize)
                    .position(x: thumbCenterX, y: geo.size.height / 2)

                // Floating live timestamp preview while dragging
                if isScrubbing {
                    Text(formatTime(scrubSeconds))
                        .font(.caption2.bold().monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 0.5))
                        .position(x: min(max(thumbCenterX, 30), max(30, w - 30)), y: -14)
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                Rectangle()
                    .fill(Color.clear)
                    .frame(height: 26)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                guard canSeek else { return }
                                if !isScrubbing {
                                    triggerHaptic(.light)
                                    isScrubbing = true
                                }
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
                                // Single TDLib-safe seek commit only when finger lifts.
                                pm.seek(toSeconds: target)
                                isScrubbing = false
                                scheduleAutoHide()
                            }
                    )
            }
            .animation(.easeOut(duration: 0.12), value: isScrubbing)
        }
        .frame(height: 26)
    }

    // MARK: - Error Overlay

    private func errorOverlay(message: String, safeInsets: EdgeInsets) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title2)
                .foregroundStyle(MedVaultTheme.accentRed)
            Text(message)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.9))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
            HStack(spacing: 12) {
                Button {
                    pm.retryCurrent()
                } label: {
                    Label("Retry", systemImage: "arrow.clockwise")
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
        .padding(.top, safeInsets.top)
        .padding(.bottom, safeInsets.bottom)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.92))
    }

    // MARK: - Reusable Glass Controls

    private func glassCircleButton(icon: String, size: CGFloat, iconSize: CGFloat, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.16), lineWidth: 0.5))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func pillIconButton(icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 38)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func speedMenuButton<Label: View>(@ViewBuilder label: () -> Label) -> some View {
        Menu {
            ForEach(Self.speedOptions, id: \.self) { rate in
                Button {
                    triggerHaptic(.light)
                    pm.setSpeed(Float(rate))
                    scheduleAutoHide()
                } label: {
                    HStack {
                        Text(formatSpeed(rate))
                        if abs(Double(pm.playbackRate) - rate) < 0.01 {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            label()
        }
        .accessibilityLabel("Playback speed")
    }

    private var abLoopMenuTitle: String {
        if pm.loopStartSeconds == nil { return "A–B Loop: Set Point A" }
        if pm.loopEndSeconds == nil { return "A–B Loop: Set Point B" }
        return "Clear A–B Loop"
    }

    // MARK: - Lecture Workspace (Portrait)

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
                    .padding(12)
                    .background(MedVaultTheme.bgSurfacePrimary)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(MedVaultTheme.borderHairline, lineWidth: 1))
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text(pm.currentTitle)
                        .font(.headline)
                        .foregroundStyle(MedVaultTheme.textPrimary)
                    HStack(spacing: 6) {
                        if !pm.currentSubject.isEmpty {
                            Text(pm.currentSubject)
                        }
                        if effectiveDuration > 0 {
                            Text("· \(formatTime(effectiveDuration))")
                        }
                        if let id = pm.currentStableId, watchHistory.record(for: id)?.completed == true {
                            Text("· COMPLETED")
                                .foregroundStyle(MedVaultTheme.accentGreen)
                                .fontWeight(.semibold)
                        }
                        if pm.activeLecture.flatMap({ downloads.localLecturePath(for: $0.stableId) }) != nil || pm.activeDownloaded != nil {
                            Text("· OFFLINE")
                                .foregroundStyle(MedVaultTheme.accentPrimary)
                                .fontWeight(.semibold)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(MedVaultTheme.textSecondary)
                }

                // 4 Action Tiles (matching Android workspace)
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

                    speedMenuButton {
                        VStack(spacing: 5) {
                            Image(systemName: "speedometer")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(MedVaultTheme.textPrimary)
                            Text(formatSpeed(Double(pm.playbackRate)))
                                .font(.caption2.weight(.medium).monospacedDigit())
                                .foregroundStyle(MedVaultTheme.textSecondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(MedVaultTheme.bgSurfacePrimary)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(MedVaultTheme.borderHairline, lineWidth: 1))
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
                    } else {
                        actionTile(icon: "checkmark.circle.fill", label: "Offline", tint: MedVaultTheme.accentGreen) {}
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
                        showHUD("Added to Revision Planner", icon: "calendar.badge.plus")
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
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(MedVaultTheme.textSecondary)
                                }
                            }
                            Spacer()
                            if item.stableId == pm.currentStableId {
                                Image(systemName: "waveform")
                                    .foregroundStyle(MedVaultTheme.accentPrimary)
                            }
                        }
                        .padding(12)
                        .background(MedVaultTheme.bgSurfacePrimary)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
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
                        showHUD("Copied timestamps", icon: "doc.on.doc")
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
                                    .lineLimit(1)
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
                    .padding(12)
                    .background(MedVaultTheme.bgSurfacePrimary)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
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
                        .padding(12)
                        .background(MedVaultTheme.bgSurfacePrimary)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Sheets & Helpers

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

    private func performQuickSeek(_ delta: Double) {
        triggerHaptic(.light)
        pm.seek(by: delta)
        let side: SeekPulseSide = delta < 0 ? .backward : .forward
        if seekPulseSide == side {
            seekPulseAmount += Int(abs(delta))
        } else {
            seekPulseSide = side
            seekPulseAmount = Int(abs(delta))
        }
        let pulseToken = UUID()
        controlsAutoHideToken = pulseToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) {
            if controlsAutoHideToken == pulseToken {
                withAnimation(.easeOut(duration: 0.2)) {
                    seekPulseSide = nil
                }
                if showControlsOverlay && pm.isPlaying {
                    scheduleAutoHide()
                }
            }
        }
    }

    private func revealUnlockHint() {
        withAnimation(.easeOut(duration: 0.18)) {
            showUnlockHint = true
        }
        let token = UUID()
        controlsAutoHideToken = token
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
            if controlsAutoHideToken == token && touchLocked {
                withAnimation(.easeOut(duration: 0.2)) {
                    showUnlockHint = false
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
            if controlsAutoHideToken == token && pm.isPlaying && !isScrubbing && !showingTimestampSheet && !touchLocked && !isBoosting2x {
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
                showHUD("Frame capture unavailable", icon: "exclamationmark.circle")
                return
            }
            guard bookmarks.saveCapturedImage(
                img,
                lectureStableId: stableId,
                lectureTitle: pm.currentTitle,
                subjectName: pm.currentSubject,
                timestampMs: tsMs
            ) != nil else {
                showHUD("Couldn't save slide note", icon: "exclamationmark.circle")
                return
            }
            showHUD("Slide captured to Notes", icon: "camera.fill")
        }
    }

    private func actionTile(icon: String, label: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(tint)
                Text(label)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(MedVaultTheme.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 11)
            .background(MedVaultTheme.bgSurfacePrimary)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(MedVaultTheme.borderHairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func showHUD(_ text: String, icon: String? = nil) {
        withAnimation(.easeOut(duration: 0.15)) {
            hudIcon = icon
            hudMessage = text
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            if hudMessage == text {
                withAnimation(.easeOut(duration: 0.2)) {
                    hudMessage = nil
                    hudIcon = nil
                }
            }
        }
    }

    private func triggerHaptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        let generator = UIImpactFeedbackGenerator(style: style)
        generator.impactOccurred()
    }

    private func formatSpeed(_ rate: Double) -> String {
        if abs(rate - Double(Int(rate))) < 0.01 {
            return "\(Int(rate))×"
        }
        if abs((rate * 10) - round(rate * 10)) < 0.01 {
            return String(format: "%.1f×", rate)
        }
        return String(format: "%.2f×", rate)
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
        let total = max(0, Int(seconds.isFinite ? seconds : 0))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }
}

// MARK: - Native AirPlay Route Picker

private struct NativeAirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = UIColor.white
        picker.activeTintColor = UIColor(red: 0.04, green: 0.52, blue: 1.0, alpha: 1.0)
        picker.prioritizesVideoDevices = true
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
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
    let isFillMode: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> PlayerLayerUIView {
        let view = PlayerLayerUIView()
        view.playerLayer.videoGravity = isFillMode ? .resizeAspectFill : .resizeAspect
        view.playerLayer.player = player
        context.coordinator.setupPiP(for: view.playerLayer)
        return view
    }

    func updateUIView(_ uiView: PlayerLayerUIView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
        let targetGravity: AVLayerVideoGravity = isFillMode ? .resizeAspectFill : .resizeAspect
        if uiView.playerLayer.videoGravity != targetGravity {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            uiView.playerLayer.videoGravity = targetGravity
            CATransaction.commit()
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

        func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
            Task { @MainActor in
                PlayerManager.shared.isPictureInPictureActive = false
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
