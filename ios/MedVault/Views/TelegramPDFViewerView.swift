import PDFKit
import SwiftUI

struct TelegramPDFViewerView: View {
    let title: String
    let stableId: String
    let telegramFileId: Int
    let localFilePath: String?
    var chatId: Int64 = 0
    var topicId: Int = 0
    var messageId: Int64 = 0

    @StateObject private var settings = AppSettingsStore.shared
    @StateObject private var bookmarks = BookmarksStore.shared

    @State private var document: PDFDocument?
    @State private var resolvedPath: String = ""
    @State private var progress: Double = 0
    @State private var currentPageIndex: Int = 0
    @State private var totalPages: Int = 0
    @State private var sliderValue: Double = 0
    @State private var errorMessage: String?
    @State private var observerToken: UUID?
    @State private var showingPageBookmarks = false
    @State private var jumpToPageTrigger: Int?
    @State private var toastText: String?

    init(studyDocument: TelegramStudyDocument, localFilePath: String? = nil) {
        self.title = studyDocument.title
        self.stableId = studyDocument.stableId
        self.telegramFileId = studyDocument.fileId
        self.localFilePath = localFilePath
        self.chatId = studyDocument.chatId
        self.topicId = studyDocument.topicId
        self.messageId = studyDocument.messageId
    }

    init(title: String, stableId: String, localFilePath: String) {
        self.title = title
        self.stableId = stableId
        self.telegramFileId = 0
        self.localFilePath = localFilePath
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            if let document {
                PDFKitRepresentable(
                    document: document,
                    initialPageIndex: currentPageIndex,
                    jumpToPageIndex: $jumpToPageTrigger,
                    onPageChanged: { page, total in
                        currentPageIndex = page
                        totalPages = total
                        sliderValue = Double(page)
                        settings.setLastPdfPage(page, for: stableId)
                    }
                )
                .colorInvert(settings.pdfDarkTint)
                .ignoresSafeArea(edges: .bottom)

                if totalPages > 0 {
                    VStack(spacing: 6) {
                        if totalPages > 1 {
                            Slider(value: $sliderValue, in: 0...Double(totalPages - 1), step: 1) { editing in
                                if !editing {
                                    jumpToPageTrigger = Int(sliderValue)
                                }
                            }
                            .tint(MedVaultTheme.accentPrimary)
                        }
                        HStack {
                            Text("Page \(currentPageIndex + 1) of \(totalPages)")
                                .font(.caption.weight(.medium))
                            Spacer()
                            Button {
                                settings.togglePdfPageBookmark(
                                    docKey: stableId,
                                    docTitle: title,
                                    filePath: resolvedPath,
                                    pageIndex: currentPageIndex
                                )
                            } label: {
                                let isMarked = settings.isPageBookmarked(docKey: stableId, pageIndex: currentPageIndex)
                                Image(systemName: isMarked ? "bookmark.fill" : "bookmark")
                                    .foregroundStyle(isMarked ? MedVaultTheme.accentAmber : .white)
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
                }
            } else if let errorMessage {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.largeTitle)
                        .foregroundStyle(MedVaultTheme.accentRed)
                    Text(errorMessage)
                        .font(.subheadline)
                        .foregroundStyle(MedVaultTheme.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
            } else {
                VStack(spacing: 14) {
                    ProgressView(value: progress > 0 ? progress : nil)
                        .frame(width: 200)
                        .tint(MedVaultTheme.accentPrimary)
                    Text(progress > 0 ? "Downloading PDF (\(Int(progress * 100))%)..." : "Fetching PDF...")
                        .font(.subheadline)
                        .foregroundStyle(MedVaultTheme.textSecondary)
                }
            }

            if let toastText {
                Text(toastText)
                    .font(.caption.bold())
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.8))
                    .clipShape(Capsule())
                    .padding(.bottom, 84)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    settings.pdfDarkTint.toggle()
                } label: {
                    Image(systemName: settings.pdfDarkTint ? "sun.max.fill" : "moon.fill")
                }

                Button {
                    showingPageBookmarks = true
                } label: {
                    Image(systemName: "list.bullet.rectangle")
                }

                Menu {
                    Button {
                        PlannerDatabase.shared.quickAddRevisionTask(title: "Review PDF: \(title)", subject: "Notes")
                        showToast("Added to Revision Planner")
                    } label: {
                        Label("Add to Revision Planner", systemImage: "calendar.badge.plus")
                    }

                    if chatId != 0 {
                        Button {
                            bookmarks.toggleBookmark(
                                type: "pdf",
                                stableId: stableId,
                                title: title,
                                edition: settings.activeEdition.rawValue,
                                chatId: chatId,
                                topicId: topicId,
                                messageId: messageId,
                                page: currentPageIndex
                            )
                        } label: {
                            let isSaved = bookmarks.isBookmarked(type: "pdf", stableId: stableId)
                            Label(isSaved ? "Remove Bookmark" : "Bookmark PDF", systemImage: isSaved ? "bookmark.slash" : "bookmark")
                        }
                    }

                    if !resolvedPath.isEmpty {
                        ShareLink(item: URL(fileURLWithPath: resolvedPath)) {
                            Label("Open / Share Externally", systemImage: "square.and.arrow.up")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .sheet(isPresented: $showingPageBookmarks) {
            NavigationStack {
                let docBookmarks = settings.pdfPageBookmarks.filter { $0.docKey == stableId }
                List {
                    if docBookmarks.isEmpty {
                        Text("No bookmarked pages in this PDF yet.")
                            .foregroundStyle(MedVaultTheme.textSecondary)
                    } else {
                        ForEach(docBookmarks) { bm in
                            Button {
                                jumpToPageTrigger = bm.pageIndex
                                showingPageBookmarks = false
                            } label: {
                                HStack {
                                    Text("Page \(bm.pageIndex + 1)")
                                        .font(.headline)
                                    Spacer()
                                    if !bm.note.isEmpty {
                                        Text(bm.note)
                                            .font(.caption)
                                            .foregroundStyle(MedVaultTheme.textSecondary)
                                    }
                                }
                            }
                        }
                        .onDelete { indices in
                            for index in indices {
                                settings.removePdfPageBookmark(docBookmarks[index])
                            }
                        }
                    }
                }
                .navigationTitle("Bookmarked Pages")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { showingPageBookmarks = false }
                    }
                }
            }
        }
        .onAppear(perform: loadPDF)
        .onDisappear(perform: cleanupObserver)
    }

    private func loadPDF() {
        currentPageIndex = settings.lastPdfPage(for: stableId)
        sliderValue = Double(currentPageIndex)

        if let localFilePath,
           FileManager.default.fileExists(atPath: localFilePath),
           let doc = PDFDocument(url: URL(fileURLWithPath: localFilePath)) {
            self.resolvedPath = localFilePath
            self.document = doc
            self.totalPages = doc.pageCount
            return
        }

        guard telegramFileId > 0 else {
            errorMessage = "PDF file is unavailable."
            return
        }

        if TelegramTdLibGuard.shared.isFloodWaiting() {
            let secs = TelegramTdLibGuard.shared.remainingWaitSeconds()
            errorMessage = "Server cooling down. Please wait \(secs)s and retry."
            return
        }

        let targetId = telegramFileId
        TelegramTdLibGuard.shared.activatePDF(fileId: targetId)
        observerToken = TelegramAuthManager.shared.addUpdateObserver { update in
            guard (update["@type"] as? String) == "updateFile",
                  let file = update["file"] as? [String: Any],
                  (file["id"] as? NSNumber)?.intValue == targetId else {
                return
            }
            handleFileUpdate(file)
        }

        _ = TelegramAuthManager.shared.sendRequest([
            "@type": "downloadFile",
            "file_id": telegramFileId,
            "priority": TelegramTdLibGuard.priorityPDF,
            "offset": 0,
            "limit": 0,
            "synchronous": false
        ]) { response in
            if (response["@type"] as? String) == "error" {
                let code = (response["code"] as? NSNumber)?.intValue ?? -1
                let msg = response["message"] as? String ?? "Failed to download PDF."
                TelegramTdLibGuard.shared.recordErrorIfFloodWait(code: code, message: msg)
                DispatchQueue.main.async {
                    self.errorMessage = msg
                }
                return
            }
            TelegramTdLibGuard.shared.recordSuccess()
            handleFileUpdate(response)
        }
    }

    private func handleFileUpdate(_ file: [String: Any]) {
        let size = max(
            (file["size"] as? NSNumber)?.doubleValue ?? 0,
            (file["expected_size"] as? NSNumber)?.doubleValue ?? 0
        )
        guard let local = file["local"] as? [String: Any] else { return }
        let downloaded = (local["downloaded_size"] as? NSNumber)?.doubleValue ?? 0
        let completed = local["is_downloading_completed"] as? Bool ?? false
        let path = local["path"] as? String ?? ""

        DispatchQueue.main.async {
            if size > 0 {
                self.progress = min(max(downloaded / size, 0), 1)
            }
            if completed, !path.isEmpty, FileManager.default.fileExists(atPath: path) {
                if let doc = PDFDocument(url: URL(fileURLWithPath: path)) {
                    self.resolvedPath = path
                    self.document = doc
                    self.totalPages = doc.pageCount
                    self.cleanupObserver()
                } else {
                    self.errorMessage = "Could not open downloaded PDF."
                }
            }
        }
    }

    private func cleanupObserver() {
        if telegramFileId > 0 {
            TelegramTdLibGuard.shared.releasePDF(fileId: telegramFileId)
        }
        if let token = observerToken {
            TelegramAuthManager.shared.removeUpdateObserver(token)
            observerToken = nil
        }
    }

    private func showToast(_ text: String) {
        toastText = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            if toastText == text { toastText = nil }
        }
    }
}

private extension View {
    @ViewBuilder
    func colorInvert(_ enabled: Bool) -> some View {
        if enabled {
            self.colorInvert()
        } else {
            self
        }
    }
}

struct PDFKitRepresentable: UIViewRepresentable {
    let document: PDFDocument
    let initialPageIndex: Int
    @Binding var jumpToPageIndex: Int?
    let onPageChanged: (Int, Int) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPageChanged: onPageChanged)
    }

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.backgroundColor = UIColor(MedVaultTheme.bgCanvas)
        view.document = document

        if initialPageIndex > 0, initialPageIndex < document.pageCount,
           let page = document.page(at: initialPageIndex) {
            DispatchQueue.main.async {
                view.go(to: page)
            }
        }

        context.coordinator.observe(pdfView: view, document: document)
        return view
    }

    func updateUIView(_ uiView: PDFView, context: Context) {
        if uiView.document !== document {
            uiView.document = document
        }
        if let target = jumpToPageIndex,
           target >= 0, target < document.pageCount,
           let page = document.page(at: target) {
            uiView.go(to: page)
            DispatchQueue.main.async {
                jumpToPageIndex = nil
            }
        }
    }

    final class Coordinator: NSObject {
        private let onPageChanged: (Int, Int) -> Void
        private var observer: NSObjectProtocol?

        init(onPageChanged: @escaping (Int, Int) -> Void) {
            self.onPageChanged = onPageChanged
        }

        func observe(pdfView: PDFView, document: PDFDocument) {
            observer = NotificationCenter.default.addObserver(
                forName: .PDFViewPageChanged,
                object: pdfView,
                queue: .main
            ) { [weak pdfView] _ in
                guard let pdfView, let currentPage = pdfView.currentPage else { return }
                let index = document.index(for: currentPage)
                if index != NSNotFound {
                    self.onPageChanged(index, document.pageCount)
                }
            }
        }

        deinit {
            if let observer {
                NotificationCenter.default.removeObserver(observer)
            }
        }
    }
}
