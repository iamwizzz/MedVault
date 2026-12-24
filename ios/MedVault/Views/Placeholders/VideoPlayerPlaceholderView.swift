import AVKit
import SwiftUI

struct VideoPlayerPlaceholderView: View {
    let title: String
    var streamURL: URL? = nil

    @State private var player: AVPlayer?

    var body: some View {
        VStack(spacing: 16) {
            if let player {
                VideoPlayer(player: player)
                    .frame(height: 240)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(MedVaultTheme.bgSurfacePrimary)
                        .frame(height: 240)
                    VStack(spacing: 10) {
                        Image(systemName: "play.rectangle.fill")
                            .font(.system(size: 42))
                            .foregroundStyle(MedVaultTheme.accentPrimary)
                        Text("AVKit Video Player Ready")
                            .font(.headline)
                            .foregroundStyle(MedVaultTheme.textPrimary)
                        Text("TDLib range-streaming & getFileDownloadedPrefixSize seeking will be wired in Run 2.")
                            .font(.caption)
                            .foregroundStyle(MedVaultTheme.textSecondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                    }
                }
            }

            Spacer()
        }
        .padding(16)
        .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if let streamURL {
                player = AVPlayer(url: streamURL)
            }
        }
        .onDisappear {
            player?.pause()
            player = nil
        }
    }
}
