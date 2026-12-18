import SwiftUI

struct TranscriptsView: View {
    let store: TranscriptStore
    let copy: (String) -> Bool
    let back: () -> Void
    @State private var entries: [TranscriptStore.Entry] = []
    @State private var selection: TranscriptStore.Entry?
    @State private var text = ""
    @State private var copied = false
    @State private var confirming = false
    @State private var failure: String?

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Button(action: goBack) {
                    Label(selection == nil ? "General" : "Transcripts", systemImage: "chevron.left")
                }.ouviButton().keyboardShortcut(.cancelAction)
                Spacer()
                if let selection {
                    Text(selection.date.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary)
                } else {
                    Text("Transcripts").font(.headline)
                }
            }
            if let selection {
                ScrollView {
                    Text(verbatim: text).font(.system(size: 15)).lineSpacing(3)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                }.frame(height: 210).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                HStack {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([store.folder.appendingPathComponent(selection.id)]) }
                    Spacer()
                    Button("Delete", role: .destructive) { confirming = true }
                }
                action(copied ? "Copied" : "Copy", icon: copied ? "checkmark" : "doc.on.doc", primary: true) {
                    copied = copy(text)
                    failure = copied ? nil : "Couldn’t copy this transcript."
                }.disabled(text.isEmpty)
            } else if entries.isEmpty {
                ContentUnavailableView(failure == nil ? "No saved transcripts" : "Folder unavailable",
                                       systemImage: "doc.text", description: Text(failure ?? "Copy or Cut in review with saving on to see transcripts here."))
                    .frame(height: 178)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(entries) { entry in
                            Button { select(entry) } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(entry.date.formatted(date: .abbreviated, time: .standard))
                                            .font(.callout).foregroundStyle(.secondary)
                                        Text(verbatim: entry.preview).lineLimit(1)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                                }.padding(12).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            if entry.id != entries.last?.id { Divider().padding(.horizontal, 12) }
                        }
                    }
                }.frame(height: min(300, CGFloat(entries.count) * 65))
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
                HStack {
                    Text("\(entries.count) saved").foregroundStyle(.secondary)
                    Spacer()
                    Button("Delete all…", role: .destructive) { confirming = true }
                }
            }
            if let failure, !entries.isEmpty { Text(failure).font(.callout) }
            if selection == nil {
                Text((store.folder.path as NSString).abbreviatingWithTildeInPath)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(store.folder.path)
            }
        }
        .onAppear(perform: reload)
        .alert(selection == nil ? "Delete all saved transcripts?" : "Delete this transcript?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) {}
            Button(selection == nil ? "Delete all" : "Delete", role: .destructive) {
                do { try store.delete(selection.map { [$0] } ?? entries); reload() }
                catch { reload(); failure = "Couldn’t delete every selected file. Check folder permissions." }
            }
        } message: { Text("This permanently deletes the selected text files in this folder. You can’t undo this.") }
    }

    private func goBack() {
        if selection == nil { back() } else { reload() }
    }

    private func reload() {
        selection = nil
        text = ""
        copied = false
        failure = nil
        do { entries = try store.list() }
        catch { entries = []; failure = "Choose a readable, private folder in General." }
    }

    private func select(_ entry: TranscriptStore.Entry) {
        do {
            text = try store.text(entry)
            selection = entry
            failure = nil
        } catch { reload(); failure = "Couldn’t open that transcript. It may have moved." }
    }
}
