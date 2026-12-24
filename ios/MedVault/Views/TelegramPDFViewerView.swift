import PDFKit
import SwiftUI

struct TelegramPDFViewerView: View {
    let title: String
    let stableId: String
    let telegramFileId: Int
    let localFilePath: String?

    @State private var document: PDFDocument?
    @State private var progress: Double = 0
    @State private var currentPageIndex: Int = 0
    @State private var totalPages: Int = 0
    @State private var errorMessage: String?
    @State private var observerToken: UUID?

    init(studyDocument: TelegramStudyDocument, localFilePath: String? = nil) {
        self.title = studyDocument.title
        self.stableId = studyDocument.stableId
        self.telegramFileId = studyDocument.fileId
        self.localFilePath = localFilePath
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
                    onPageChanged: { page, total in
                        currentPageIndex = page
                        totalPages = total
                        savePageProgress(page: page, total: total)
                    }
                )
                .ignoresSafeArea(edges: .bottom)

                if totalPages > 0 {
                    Text("Page \(currentPageIndex + 1) of \(totalPages)")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.ultraThinMaterial)
                        .clipShape(Capsule())
                        .padding(.bottom, 12)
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
                    Text(progress > 0 ? "Downloading PDF (\(Int(progress * 100))%)..." : "Fetching PDF from Telegram...")
                        .font(.subheadline)
                        .foregroundStyle(MedVaultTheme.textSecondary)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: loadPDF)
        .onDisappear(perform: cleanupObserver)
    }

    private func loadPDF() {
        currentPageIndex = UserDefaults.standard.integer(forKey: pageStorageKey)

        if let localFilePath,
           FileManager.default.fileExists(atPath: localFilePath),
           let doc = PDFDocument(url: URL(fileURLWithPath: localFilePath)) {
            self.document = doc
            self.totalPages = doc.pageCount
            return
        }

        guard telegramFileId > 0 else {
            errorMessage = "PDF file is unavailable."
            return
        }

        let targetId = telegramFileId
        observerToken = TelegramAuthManager.shared.addUpdateObserver { update in
            guard (update["@type"] as? String) == "updateFile",
                  let file = update["file"] as? [String: Any],
                  (file["id"] as? NSNumber)?.intValue == targetId else {
                return
            }
            handleFileUpdate(file)
        }

        TelegramAuthManager.shared.sendRequest([
            "@type": "downloadFile",
            "file_id": telegramFileId,
            "priority": 32,
            "offset": 0,
            "limit": 0,
            "synchronous": false
        ]) { response in
            if (response["@type"] as? String) == "error" {
                let msg = response["message"] as? String ?? "Failed to download PDF."
                DispatchQueue.main.async {
                    self.errorMessage = msg
                }
                return
            }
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
        if let token = observerToken {
            TelegramAuthManager.shared.removeUpdateObserver(token)
            observerToken = nil
        }
    }

    private var pageStorageKey: String {
        "pdf_last_page_\(stableId)"
    }

    private func savePageProgress(page: Int, total: Int) {
        UserDefaults.standard.set(page, forKey: pageStorageKey)
        UserDefaults.standard.set(total, forKey: "\(pageStorageKey)_total")
    }
}

struct PDFKitRepresentable: UIViewRepresentable {
    let document: PDFDocument
    let initialPageIndex: Int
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
