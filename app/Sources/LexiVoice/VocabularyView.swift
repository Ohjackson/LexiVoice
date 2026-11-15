import AppKit
import LexiVoiceCore
import SwiftUI
import UniformTypeIdentifiers

struct VocabularyView: View {
    @ObservedObject var model: AppModel
    @State private var search = ""
    @State private var entries: [VocabEntry] = []
    @State private var selection = Set<Int64>()
    @State private var notes = ""
    @State private var confirmDelete = false
    @State private var total = 0

    private var selected: VocabEntry? { selection.count == 1 ? entries.first { $0.id == selection.first } : nil }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TextField("Search words, sentences, notes", text: $search).textFieldStyle(.roundedBorder).frame(maxWidth: 320)
                Text("\(entries.count) of \(total)").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button { copyForAI() } label: { Label("Copy for AI", systemImage: "sparkles") }
                    .disabled(entries.isEmpty)
                    .help("Copy the selected words (or all shown) as a Markdown table with a study request, ready to paste into an AI chat")
                Menu("Export") {
                    ForEach(VocabularyStore.ExportFormat.allCases, id: \.self) { f in
                        Button(f.label + "…") { export(f) }
                    }
                }.fixedSize()
                Button("Backup") {
                    if let u = model.vocab?.backup() { model.flash("Backup saved"); NSWorkspace.shared.activateFileViewerSelecting([u]) }
                }
                Button { if let u = model.vocab?.url { NSWorkspace.shared.activateFileViewerSelecting([u]) } } label: { Image(systemName: "folder") }
                    .help("Show database in Finder")
            }.padding(10)
            if let err = model.vocabError {
                Text("Database error: \(err)").foregroundStyle(.red).padding()
            }
            HSplitView {
                Table(entries, selection: $selection) {
                    TableColumn("Word / phrase") { e in Text(e.term).fontWeight(.medium) }.width(min: 90, ideal: 140)
                    TableColumn("Context") { e in Text(e.context).lineLimit(2).foregroundStyle(.secondary) }.width(min: 150, ideal: 320)
                    TableColumn("Source") { e in Text(e.sourceApp).foregroundStyle(.secondary) }.width(min: 60, ideal: 90)
                    TableColumn("Saved") { e in Text(e.createdAt, style: .date).foregroundStyle(.secondary) }.width(min: 70, ideal: 90)
                }
                .contextMenu(forSelectionType: Int64.self) { ids in
                    Button("Speak") { if let e = entries.first(where: { ids.contains($0.id) }) { model.speakTerm(e.term) } }
                    Button("Speak Context") { if let e = entries.first(where: { ids.contains($0.id) }) { model.speakTerm(e.context) } }
                    Divider()
                    Button("Delete", role: .destructive) { selection = ids; confirmDelete = true }
                } primaryAction: { ids in
                    if let e = entries.first(where: { ids.contains($0.id) }) { model.speakTerm(e.term) }
                }
                .frame(minWidth: 420)

                detail.frame(minWidth: 220, idealWidth: 260)
            }
        }
        .frame(minWidth: 720, minHeight: 380)
        .onAppear(perform: reload)
        .onChange(of: search) { reload() }
        .onChange(of: model.vocabRevision) { reload() }
        .onChange(of: selection) { notes = selected?.notes ?? "" }
        .onDeleteCommand { if !selection.isEmpty { confirmDelete = true } }
        .confirmationDialog("Delete \(selection.count) saved item(s)?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) {
                try? model.vocab?.delete(ids: Array(selection))
                selection.removeAll()
                model.vocabRevision += 1
            }
        } message: { Text("This cannot be undone (use Backup first if unsure).") }
    }

    @ViewBuilder private var detail: some View {
        if let e = selected {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(e.term).font(.title2.bold()).textSelection(.enabled)
                    Button { model.speakTerm(e.term) } label: { Image(systemName: "speaker.wave.2") }.buttonStyle(.borderless)
                }
                Text(e.context).textSelection(.enabled)
                Button("Play sentence") { model.speakTerm(e.context) }.controlSize(.small)
                Text("\(e.sourceApp)\(e.sourceTitle.isEmpty ? "" : " · " + e.sourceTitle)").font(.caption).foregroundStyle(.secondary)
                if !e.sourceURL.isEmpty, let u = URL(string: e.sourceURL) { Link(e.sourceURL, destination: u).font(.caption).lineLimit(1) }
                Text("Saved \(e.createdAt.formatted(date: .abbreviated, time: .shortened))" + (e.timesSaved > 1 ? " · ×\(e.timesSaved)" : ""))
                    .font(.caption).foregroundStyle(.secondary)
                Text("Notes").font(.caption.bold())
                TextEditor(text: $notes).font(.body).frame(minHeight: 80).border(Color.secondary.opacity(0.3))
                Button("Save Notes") {
                    try? model.vocab?.updateNotes(id: e.id, notes: notes)
                    model.vocabRevision += 1
                }.disabled(notes == e.notes)
                Spacer()
            }.padding(12)
        } else {
            Text(selection.isEmpty ? "Select a word" : "\(selection.count) selected").foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func reload() {
        entries = (try? model.vocab?.all(search: search)) ?? []
        total = (try? model.vocab?.count()) ?? 0
    }

    private func copyForAI() {
        let picked = entries.filter { selection.contains($0.id) }
        let items = picked.isEmpty ? entries : picked
        guard !items.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(VocabularyStore.aiPrompt(items), forType: .string)
        model.flash("Copied \(items.count) word(s) for AI")
    }

    private func export(_ f: VocabularyStore.ExportFormat) {
        guard let vocab = model.vocab else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "lexivoice-vocabulary.\(f.fileExtension)"
        panel.allowedContentTypes = [UTType(filenameExtension: f.fileExtension) ?? .data]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try vocab.export(f, entries: search.isEmpty ? nil : entries).write(to: url)
            model.flash("Exported \(entries.count) item(s)")
        } catch {
            model.flash("Export failed: \(error.localizedDescription)")
        }
    }
}
