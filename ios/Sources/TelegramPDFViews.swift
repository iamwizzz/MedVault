import PDFKit
import SwiftUI
import UIKit

struct TelegramDocumentLibraryView: View {
    @EnvironmentObject private var telegram: TelegramService
    @EnvironmentObject private var library: MedVaultLibrary
    let onSettings: () -> Void
    let role: TelegramLibraryRole
    let title: String
    @State private var searchText = ""
    @State private var selectedPDF: TelegramOfflinePDF?
    @State private var downloadError: String?

    init(
        onSettings: @escaping () -> Void,
        role: TelegramLibraryRole = .qbank,
        title: String = "QBank"
    ) {
        self.onSettings = onSettings
        self.role = role
        self.title = title
    }

    private var visibleDocuments: [TelegramPDFItem] {
        guard !searchText.isEmpty else { return telegram.pdfDocuments }
        return telegram.pdfDocuments.filter {
            $0.title.localizedCaseInsensitiveContains(searchText) ||
            $0.fileName.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            if telegram.state != .ready {
                Spacer()
                VStack(spacing: 12) {
                    Image(systemName: "paperplane.circle").font(.system(size: 44)).foregroundStyle(MedVaultTheme.accent)
                    Text("Connect Telegram to load your QBank")
                        .font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                    Button("Connect Telegram", action: onSettings).buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity)
                Spacer()
            } else if telegram.isLoadingLibrary {
                ProgressView("Loading study documents…")
                    .tint(MedVaultTheme.accent)
                    .foregroundStyle(MedVaultTheme.secondaryText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if telegram.pdfDocuments.isEmpty {
                Spacer()
                LiquidCard(tint: MedVaultTheme.secondaryText) {
                    VStack(spacing: 9) {
                        Image(systemName: "doc.text").font(.system(size: 29)).foregroundStyle(MedVaultTheme.secondaryText)
                        Text("No PDF documents found")
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                        Text("Choose a Telegram group or topic containing your question papers and notes.")
                            .font(.system(size: 12)).foregroundStyle(MedVaultTheme.secondaryText).multilineTextAlignment(.center)
                        Button("Refresh documents") { telegram.loadPDFDocuments() }
                            .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity)
                }
                Spacer()
            } else {
                documentList
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(MedVaultTheme.background)
        .onAppear {
            telegram.setLibraryContext(role: role, edition: library.selectedEdition)
            telegram.start()
            if telegram.state == .ready { telegram.refreshLibrary() }
        }
        .onChange(of: library.selectedEdition) { edition in
            telegram.setLibraryContext(role: role, edition: edition)
        }
        .fullScreenCover(item: $selectedPDF) { pdf in
            TelegramPDFReaderView(document: pdf)
        }
        .alert("PDF download failed", isPresented: Binding(
            get: { downloadError != nil },
            set: { if !$0 { downloadError = nil } }
        )) {
            Button("OK") { downloadError = nil }
        } message: {
            Text(downloadError ?? "The PDF could not be downloaded.")
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text(role == .notes ? "NOTES & REFERENCE PDFs" : "QUESTION PAPERS & STUDY PDFs")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1.2)
                    .foregroundStyle(MedVaultTheme.secondaryText)
            }
            Spacer()
            Menu {
                ForEach(telegram.sources) { source in
                    Button(source.title) { telegram.selectSource(source) }
                }
            } label: {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(MedVaultTheme.surface, in: Circle())
            }
            Menu {
                ForEach(telegram.topics) { topic in
                    Button(topic.name) { telegram.selectTopic(topic) }
                }
            } label: {
                Image(systemName: "line.3.horizontal.decrease")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(MedVaultTheme.surface, in: Circle())
            }
        }
    }

    private var documentList: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(MedVaultTheme.secondaryText)
                TextField("Search PDFs", text: $searchText)
                    .font(.system(size: 13))
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .background(MedVaultTheme.surface, in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(.white.opacity(0.07)))

            HStack {
                Text("STUDY DOCUMENTS")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1.2)
                    .foregroundStyle(MedVaultTheme.secondaryText)
                Spacer()
                Text("\(visibleDocuments.count) PDFs")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(MedVaultTheme.secondaryText)
            }

            ScrollView {
                LazyVStack(spacing: 9) {
                    ForEach(visibleDocuments) { document in
                        let saved = telegram.offlinePDFs.first(where: { $0.id == document.id })
                        Button {
                            if let saved {
                                selectedPDF = saved
                            } else {
                                telegram.downloadPDF(document) { result in
                                    switch result {
                                    case .success(let pdf): selectedPDF = pdf
                                    case .failure(let error): downloadError = error.localizedDescription
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 11) {
                                Image(systemName: "doc.richtext.fill")
                                    .font(.system(size: 18))
                                    .foregroundStyle(MedVaultTheme.accent)
                                    .frame(width: 40, height: 42)
                                    .background(MedVaultTheme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(document.title)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .lineLimit(2)
                                    Text(ByteCountFormatter.string(fromByteCount: document.fileSize, countStyle: .file))
                                        .font(.system(size: 10))
                                        .foregroundStyle(MedVaultTheme.secondaryText)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: saved == nil ? "arrow.down.to.line" : "checkmark.circle.fill")
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(saved == nil ? MedVaultTheme.secondaryText : MedVaultTheme.teal)
                            }
                            .padding(11)
                            .background(MedVaultTheme.surface.opacity(0.85), in: RoundedRectangle(cornerRadius: 15))
                            .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(.white.opacity(0.06)))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.bottom, 100)
            }
        }
    }
}

struct TelegramPDFReaderView: View {
    @Environment(\.dismiss) private var dismiss
    let document: TelegramOfflinePDF

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            TelegramPDFDocumentView(url: URL(fileURLWithPath: document.localPath))
                .ignoresSafeArea()
            Button { dismiss() } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .buttonStyle(.plain)
            .padding(.leading, 16)
            .padding(.top, 12)
        }
        .statusBarHidden()
    }
}

private struct TelegramPDFDocumentView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.backgroundColor = UIColor(white: 0.055, alpha: 1)
        view.document = PDFDocument(url: url)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        if view.document?.documentURL != url {
            view.document = PDFDocument(url: url)
        }
    }
}
