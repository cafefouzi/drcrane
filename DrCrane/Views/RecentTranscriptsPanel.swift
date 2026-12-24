import SwiftUI
import AppKit

/// Home-screen panel listing the latest transcripts; click one to reveal it in Finder.
struct RecentTranscriptsPanel: View {
    let library: TranscriptLibrary
    let folder: URL?
    @AppStorage("recentTranscriptsExpanded") private var expanded = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            if expanded {
                if folder == nil {
                    placeholder("Choose a save folder to see your transcripts here.")
                } else if library.recent.isEmpty {
                    placeholder("No transcripts yet. They'll show up here after your first call.")
                } else {
                    VStack(spacing: 2) {
                        ForEach(library.recent) { file in
                            RecentRow(file: file)
                        }
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    private var header: some View {
        HStack {
            Button {
                withAnimation(.snappy) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                    Text("Recent Transcripts").font(.headline)
                }
            }
            .buttonStyle(.plain)

            Spacer()

            Button("Open Folder", systemImage: "folder") {
                if let folder {
                    let scoped = folder.startAccessingSecurityScopedResource()
                    NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: folder.path)
                    if scoped { folder.stopAccessingSecurityScopedResource() }
                }
            }
            .buttonStyle(.glass)
            .controlSize(.small)
            .disabled(folder == nil)
            .help("Open the transcripts folder in Finder")
        }
    }

    private func placeholder(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(.vertical, 6)
    }

    private struct RecentRow: View {
        let file: TranscriptFile
        @State private var hovering = false

        var body: some View {
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([file.url])
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "doc.text")
                        .foregroundStyle(.tint)
                    Text(file.title)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 8)
                    Text(file.date, format: .dateTime.month(.abbreviated).day().hour().minute())
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .contentShape(.rect)
                .background(hovering ? Color.primary.opacity(0.08) : .clear, in: .rect(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .help("Show in Finder")
        }
    }
}
