import PDFKit
import SwiftUI

/// Manages coordinated TDLib PDF transfer lifecycle outside the SwiftUI View struct
/// so cancellation, multi-consumer sharing, session isolation, and late-callback
/// rejection are deterministic and directly testable.
@MainActor
final class PDFTransferController: ObservableObject {
    @Published private(set) var document: PDFDocument?
    @Published private(set) var resolvedPath: String = ""
    @Published private(set) var progress: Double = 0
    @Published private(set) var totalPages: Int = 0
    @Published private(set) var errorMessage: String?

    private let client: TDLibClientProtocol
    private let coordinator: TelegramTdLibGuard
    private var activeSessionId: UUID?
    private var activeTicket: TDLibConsumerTicket?
    private var activeRequestHandle: TDLibRequestHandle?
    private var activeFileId: Int = 0
    private var activeChatId: Int64 = 0
    private var activeMessageId: Int64 = 0
    private var didRefreshFileId = false

    nonisolated init(
        client: TDLibClientProtocol = TelegramAuthManager.shared,
        coordinator: TelegramTdLibGuard = .shared
    ) {
        self.client = client
        self.coordinator = coordinator
    }

    func load(fileId: Int, localFilePath: String? = nil, chatId: Int64 = 0, messageId: Int64 = 0) {
        cancel()
        self.document = nil
        self.resolvedPath = ""
        self.totalPages = 0
        self.progress = 0
        self.errorMessage = nil

        if let localFilePath,
           FileManager.default.fileExists(atPath: localFilePath),
           let doc = PDFDocument(url: URL(fileURLWithPath: localFilePath)) {
            self.resolvedPath = localFilePath
            self.document = doc
            self.totalPages = doc.pageCount
            self.progress = 1
            return
        }

        guard fileId > 0 else {
            self.errorMessage = "PDF file is unavailable."
            return
        }

        if coordinator.isFloodWaiting() {
            let secs = coordinator.remainingWaitSeconds()
            self.errorMessage = "Server cooling down. Please wait \(secs)s and retry."
            return
        }

        self.activeChatId = chatId
        self.activeMessageId = messageId
        self.didRefreshFileId = false
        startRemoteSession(fileId: fileId)
    }

    private func startRemoteSession(fileId: Int) {
        let sessionId = UUID()
        self.activeSessionId = sessionId
        self.activeFileId = fileId

        let ticket = coordinator.registerConsumer(
            fileId: fileId,
            role: .pdf,
            owner: "pdf-viewer-\(sessionId.uuidString.prefix(8))",
            onUpdate: { [weak self] file in
                Task { @MainActor [weak self] in
                    self?.handleFileUpdate(file, sessionId: sessionId, fileId: fileId)
                }
            },
            onNeedsFullDownload: { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self,
                          self.activeSessionId == sessionId,
                          let currentTicket = self.activeTicket else { return }
                    self.dispatchDownload(ticket: currentTicket, sessionId: sessionId)
                }
            }
        )
        self.activeTicket = ticket

        coordinator.scheduleTransferOperation(ticket: ticket, client: client) { [weak self] activeTicket in
            guard let self else { return }
            Task { @MainActor [weak self] in
                guard let self, self.activeSessionId == sessionId else { return }
                self.dispatchDownload(ticket: activeTicket, sessionId: sessionId)
            }
        }
    }

    private func dispatchDownload(ticket: TDLibConsumerTicket, sessionId: UUID) {
        guard activeSessionId == sessionId else { return }
        if coordinator.isFloodWaiting() {
            let secs = coordinator.remainingWaitSeconds()
            errorMessage = "Server cooling down. Please wait \(secs)s and retry."
            _ = coordinator.releaseConsumer(ticket, cancelIfUnused: false, client: client)
            if activeTicket == ticket { activeTicket = nil }
            return
        }

        // Single-dispatch guarantee: if another consumer already dispatched this file's transfer,
        // share it and wait for coordinator-dispatched updateFile notifications instead of duplicating RPCs.
        guard coordinator.claimDownloadDispatch(
            ticket: ticket,
            offset: 0,
            limit: 0,
            priority: TelegramTdLibGuard.priorityPDF
        ) else {
            return
        }

        let handle = client.sendRequest([
            "@type": "downloadFile",
            "file_id": ticket.fileId,
            "priority": TelegramTdLibGuard.priorityPDF,
            "offset": 0,
            "limit": 0,
            "synchronous": false
        ], timeoutSeconds: 30) { [weak self] response in
            guard let self else { return }
            self.coordinator.clearTransferHandle(fileId: ticket.fileId, generation: ticket.generation, consumerToken: ticket.token)
            Task { @MainActor [weak self] in
                guard let self, self.activeSessionId == sessionId else { return }
                self.activeRequestHandle = nil

                if (response["@type"] as? String) == "error" {
                    let code = (response["code"] as? NSNumber)?.intValue ?? -1
                    if code == 499 { return }
                    let msg = response["message"] as? String ?? "Failed to download PDF."
                    if let waitSec = self.coordinator.recordErrorIfFloodWait(code: code, message: msg) {
                        self.coordinator.recordTransferFailure(fileId: ticket.fileId, generation: ticket.generation, code: code, message: msg)
                        self.errorMessage = "Server cooling down. Please wait \(waitSec)s and retry."
                        _ = self.coordinator.releaseConsumer(ticket, cancelIfUnused: false, client: self.client)
                        if self.activeTicket == ticket { self.activeTicket = nil }
                        return
                    }
                    if (code == 400 || code == 404 || msg.uppercased().contains("FILE_REFERENCE")),
                       !self.didRefreshFileId,
                       self.activeChatId != 0,
                       self.activeMessageId != 0 {
                        self.didRefreshFileId = true
                        self.refreshPDFFileIdAndRetry(failedTicket: ticket, sessionId: sessionId, fallbackError: msg)
                        return
                    }
                    self.coordinator.recordTransferFailure(fileId: ticket.fileId, generation: ticket.generation, code: code, message: msg)
                    self.errorMessage = msg
                    _ = self.coordinator.releaseConsumer(ticket, cancelIfUnused: false, client: self.client)
                    if self.activeTicket == ticket { self.activeTicket = nil }
                    return
                }
                self.coordinator.recordSuccess()
                self.coordinator.recordTransferUpdate(response)
            }
        }
        if let handle {
            if activeSessionId == sessionId {
                activeRequestHandle = handle
                coordinator.attachTransferHandle(fileId: ticket.fileId, generation: ticket.generation, consumerToken: ticket.token, handle: handle)
            } else {
                handle.cancel()
            }
        }
    }

    private func refreshPDFFileIdAndRetry(failedTicket: TDLibConsumerTicket, sessionId: UUID, fallbackError: String) {
        let chatId = activeChatId
        let messageId = activeMessageId
        let handle = client.sendRequest([
            "@type": "getMessage",
            "chat_id": chatId,
            "message_id": messageId
        ], timeoutSeconds: 15) { [weak self] response in
            Task { @MainActor [weak self] in
                guard let self, self.activeSessionId == sessionId else { return }
                self.activeRequestHandle = nil
                guard let content = response["content"] as? [String: Any],
                      let doc = content["document"] as? [String: Any],
                      let fileObj = doc["document"] as? [String: Any],
                      let freshId = (fileObj["id"] as? NSNumber)?.intValue,
                      freshId > 0 else {
                    self.coordinator.recordTransferFailure(fileId: failedTicket.fileId, generation: failedTicket.generation, code: 404, message: fallbackError)
                    self.errorMessage = fallbackError
                    self.releaseActiveTicket(cancelIfUnused: false)
                    return
                }
                self.releaseActiveTicket(cancelIfUnused: false)
                self.startRemoteSession(fileId: freshId)
            }
        }
        if let handle {
            if activeSessionId == sessionId {
                activeRequestHandle = handle
            } else {
                handle.cancel()
            }
        }
    }

    func handleFileUpdate(_ file: [String: Any], sessionId: UUID, fileId: Int) {
        guard activeSessionId == sessionId,
              activeFileId == fileId,
              let ticket = activeTicket,
              ticket.fileId == fileId else { return }

        let size = max(
            (file["size"] as? NSNumber)?.doubleValue ?? 0,
            (file["expected_size"] as? NSNumber)?.doubleValue ?? 0
        )
        guard let local = file["local"] as? [String: Any] else { return }
        let downloaded = (local["downloaded_size"] as? NSNumber)?.doubleValue ?? 0
        let completed = local["is_downloading_completed"] as? Bool ?? false
        let path = local["path"] as? String ?? ""

        if size > 0 {
            self.progress = min(max(downloaded / size, 0), 1)
        }
        if completed, !path.isEmpty, FileManager.default.fileExists(atPath: path) {
            if let doc = PDFDocument(url: URL(fileURLWithPath: path)) {
                self.resolvedPath = path
                self.document = doc
                self.totalPages = doc.pageCount
                self.progress = 1
                self.releaseActiveTicket(cancelIfUnused: false)
            } else {
                self.errorMessage = "Could not open downloaded PDF."
                self.releaseActiveTicket(cancelIfUnused: false)
            }
        }
    }

    func cancel() {
        activeSessionId = nil
        activeFileId = 0
        activeChatId = 0
        activeMessageId = 0
        didRefreshFileId = false
        let handle = activeRequestHandle
        activeRequestHandle = nil
        handle?.cancel()
        releaseActiveTicket(cancelIfUnused: true)
    }

    private func releaseActiveTicket(cancelIfUnused: Bool) {
        guard let ticket = activeTicket else { return }
        activeTicket = nil
        _ = coordinator.releaseConsumer(ticket, cancelIfUnused: cancelIfUnused, client: client)
    }
}

struct TelegramPDFViewerView: View {
    let title: String
    let stableId: String
    let telegramFileId: Int
    let localFilePath: String?
    var chatId: Int64 = 0
    var topicId: Int = 0
    var messageId: Int64 = 0
    var initialPageIndex: Int? = nil

    @StateObject private var settings = AppSettingsStore.shared
    @StateObject private var bookmarks = BookmarksStore.shared
    @StateObject private var transfer = PDFTransferController()

    @State private var currentPageIndex: Int = 0
    @State private var showingPageBookmarks = false
    @State private var jumpToPageTrigger: Int?
    @State private var toastText: String?

    init(studyDocument: TelegramStudyDocument, localFilePath: String? = nil, initialPageIndex: Int? = nil) {
        self.title = studyDocument.title
        self.stableId = studyDocument.stableId
        self.telegramFileId = studyDocument.fileId
        self.localFilePath = localFilePath
        self.chatId = studyDocument.chatId
        self.topicId = studyDocument.topicId
        self.messageId = studyDocument.messageId
        self.initialPageIndex = initialPageIndex
    }

    init(title: String, stableId: String, localFilePath: String, initialPageIndex: Int? = nil) {
        self.title = title
        self.stableId = stableId
        self.telegramFileId = 0
        self.localFilePath = localFilePath
        self.initialPageIndex = initialPageIndex
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            if let document = transfer.document {
                PDFKitRepresentable(
                    document: document,
                    initialPageIndex: currentPageIndex,
                    jumpToPageIndex: $jumpToPageTrigger,
                    onPageChanged: { page, _ in
                        currentPageIndex = page
                        settings.setLastPdfPage(page, for: stableId)
                    }
                )
                .colorInvert(settings.pdfDarkTint)
                .ignoresSafeArea(edges: .bottom)
            } else if let errorMessage = transfer.errorMessage {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.largeTitle)
                        .foregroundStyle(MedVaultTheme.accentRed)
                    Text(errorMessage)
                        .font(.subheadline)
                        .foregroundStyle(MedVaultTheme.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                    Button("Retry") {
                        transfer.load(fileId: telegramFileId, localFilePath: localFilePath, chatId: chatId, messageId: messageId)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            } else {
                VStack(spacing: 14) {
                    ProgressView(value: transfer.progress > 0 ? transfer.progress : nil)
                        .frame(width: 200)
                        .tint(MedVaultTheme.accentPrimary)
                    Text(transfer.progress > 0 ? "Downloading PDF (\(Int(transfer.progress * 100))%)..." : "Fetching PDF...")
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

                    if transfer.document != nil {
                        Button {
                            let path = transfer.resolvedPath.isEmpty ? (localFilePath ?? "") : transfer.resolvedPath
                            settings.togglePdfPageBookmark(
                                docKey: stableId,
                                docTitle: title,
                                filePath: path,
                                pageIndex: currentPageIndex
                            )
                            showToast(settings.isPageBookmarked(docKey: stableId, pageIndex: currentPageIndex)
                                ? "Page bookmark saved"
                                : "Page bookmark removed")
                        } label: {
                            Label(
                                settings.isPageBookmarked(docKey: stableId, pageIndex: currentPageIndex)
                                    ? "Remove Page Bookmark"
                                    : "Bookmark Current Page",
                                systemImage: "bookmark"
                            )
                        }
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

                    if !transfer.resolvedPath.isEmpty {
                        ShareLink(item: URL(fileURLWithPath: transfer.resolvedPath)) {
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
        .onAppear {
            currentPageIndex = max(0, initialPageIndex ?? settings.lastPdfPage(for: stableId))
            transfer.load(fileId: telegramFileId, localFilePath: localFilePath, chatId: chatId, messageId: messageId)
        }
        .onDisappear {
            transfer.cancel()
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
