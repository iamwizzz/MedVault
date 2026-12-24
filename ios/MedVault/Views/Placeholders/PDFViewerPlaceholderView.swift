import PDFKit
import SwiftUI

struct PDFViewerPlaceholderView: View {
    let title: String
    var pdfURL: URL? = nil

    var body: some View {
        Group {
            if let pdfURL, let document = PDFDocument(url: pdfURL) {
                PDFKitRepresentable(document: document)
                    .ignoresSafeArea(edges: .bottom)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "doc.richtext")
                        .font(.system(size: 44))
                        .foregroundStyle(MedVaultTheme.accentGreen)
                    Text(title)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(MedVaultTheme.textPrimary)
                    Text("PDFKit viewer is linked and ready. Telegram notes rendering will be wired in Run 2.")
                        .font(.subheadline)
                        .foregroundStyle(MedVaultTheme.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct PDFKitRepresentable: UIViewRepresentable {
    let document: PDFDocument

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.backgroundColor = UIColor(MedVaultTheme.bgCanvas)
        view.document = document
        return view
    }

    func updateUIView(_ uiView: PDFView, context: Context) {
        if uiView.document !== document {
            uiView.document = document
        }
    }
}
