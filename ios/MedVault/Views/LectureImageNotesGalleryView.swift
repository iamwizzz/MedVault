import SwiftUI

struct LectureImageNotesGalleryView: View {
    @ObservedObject private var bookmarks = BookmarksStore.shared
    @State private var selectedNote: LectureImageNote?

    var body: some View {
        List {
            if bookmarks.imageNotes.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.largeTitle)
                        .foregroundStyle(MedVaultTheme.accentPrimary)
                    Text("No Slide Notes Yet")
                        .font(.headline)
                    Text("Capture slide frames from the video player camera button.")
                        .font(.caption)
                        .foregroundStyle(MedVaultTheme.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 32)
                .listRowBackground(Color.clear)
            } else {
                let grouped = Dictionary(grouping: bookmarks.imageNotes, by: \.subjectName)
                ForEach(grouped.keys.sorted(), id: \.self) { subject in
                    Section(subject) {
                        let notes = grouped[subject] ?? []
                        ForEach(notes) { note in
                            Button {
                                selectedNote = note
                            } label: {
                                HStack(spacing: 12) {
                                    if let img = UIImage(contentsOfFile: note.imagePath) {
                                        Image(uiImage: img)
                                            .resizable()
                                            .scaledToFill()
                                            .frame(width: 84, height: 52)
                                            .clipped()
                                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(note.lectureTitle)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(MedVaultTheme.textPrimary)
                                            .lineLimit(1)
                                        Text(note.caption.isEmpty ? "Captured slide" : note.caption)
                                            .font(.caption)
                                            .foregroundStyle(MedVaultTheme.textSecondary)
                                            .lineLimit(1)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                        .onDelete { indices in
                            for index in indices {
                                bookmarks.deleteImageNote(notes[index])
                            }
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
        .navigationTitle("Slide Notes")
        .sheet(item: $selectedNote) { note in
            LectureImageNoteDetailSheet(note: note, onJumpToTimestamp: nil)
        }
    }
}

struct LectureImageNoteDetailSheet: View {
    let note: LectureImageNote
    let onJumpToTimestamp: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var bookmarks = BookmarksStore.shared
    @State private var caption: String

    init(note: LectureImageNote, onJumpToTimestamp: (() -> Void)?) {
        self.note = note
        self.onJumpToTimestamp = onJumpToTimestamp
        _caption = State(initialValue: note.caption)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let img = UIImage(contentsOfFile: note.imagePath) {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    TextField("Add caption...", text: $caption, axis: .vertical)
                        .textFieldStyle(.roundedBorder)

                    HStack {
                        Button("Save Caption") {
                            bookmarks.updateImageNoteCaption(id: note.id, caption: caption)
                        }
                        .buttonStyle(.borderedProminent)

                        if let onJumpToTimestamp {
                            Button("Jump to Timestamp") {
                                onJumpToTimestamp()
                            }
                            .buttonStyle(.bordered)
                        }
                    }

                    ShareLink(item: URL(fileURLWithPath: note.imagePath)) {
                        Label("Share Image", systemImage: "square.and.arrow.up")
                    }
                }
                .padding(16)
            }
            .background(MedVaultTheme.bgCanvas.ignoresSafeArea())
            .navigationTitle(note.lectureTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }
}
