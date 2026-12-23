import SwiftUI
import DexterityCore

/// The preview of an import: the columns of a CSV file, what will be added, the duplicates and what was rejected, and every
/// snippet with what could surprise in it, because importing approves it.
struct SnippetImportSheet: View {
    @EnvironmentObject var importer: SnippetImportModel
    @State private var shown: SnippetImportRow?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Import Snippets", comment: "Title of the import sheet.").font(.title3.weight(.semibold))
            if let failure = importer.failure {
                Text(verbatim: failure).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            if !importer.csv.isEmpty { columns }
            if let preview = importer.preview {
                summary(preview)
                list(preview)
            } else {
                Spacer()
            }
            footer
        }
        .padding(16)
        .frame(width: 620, height: 600)
        .popover(item: $shown) { row in
            ScrollView {
                SnippetFullDisplay(snippet: row.snippet).padding(14)
            }
            .frame(width: 460, height: 420)
        }
    }

    /// Four columns fit the sheet; more scroll.
    private static let columnWidth: CGFloat = 140

    private var columns: some View {
        VStack(alignment: .leading, spacing: 6) {
            ScrollView(.horizontal) {
                Grid(alignment: .topLeading, horizontalSpacing: 8, verticalSpacing: 3) {
                    GridRow {
                        ForEach(importer.columns.indices, id: \.self) { index in
                            Picker("Column \(index + 1)", selection: Binding(
                                // Guarded: after Cancel or Import the columns are gone while these views still are not.
                                get: { importer.columns.indices.contains(index) ? importer.columns[index] : .ignored },
                                set: { importer.setColumn(index, to: $0) })) {
                                ForEach(SnippetImportModel.columns, id: \.self) { column in
                                    Self.title(column).tag(column)
                                }
                            }
                            .labelsHidden()
                            .frame(width: Self.columnWidth)
                        }
                    }
                    ForEach(Array(importer.csv.prefix(SnippetImportModel.previewRows).enumerated()), id: \.offset) { number, row in
                        GridRow {
                            ForEach(importer.columns.indices, id: \.self) { index in
                                Text(verbatim: index < row.count ? SnippetMenu.preview(row[index], length: 60) : "")
                                    .font(.caption.monospaced())
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                    .frame(width: Self.columnWidth, alignment: .leading)
                                    .opacity(number == 0 && importer.skipFirstRow ? 0.4 : 1)
                            }
                        }
                    }
                }
                .padding(.bottom, 6)
            }
            .scrollIndicators(.visible)
            Toggle("The first row holds the column names", isOn: Binding(
                get: { importer.skipFirstRow }, set: { importer.setSkipFirstRow($0) }))
        }
    }

    private static func title(_ column: SnippetTransfer.Column) -> Text {
        switch column {
        case .name: return Text("Name")
        case .abbreviation: return Text("Abbreviation", comment: "Snippet editor: the text that is typed to insert the snippet.")
        case .text: return Text("Text", comment: "Snippet editor: the text that is inserted.")
        case .ignored: return Text("Not imported", comment: "Import of a CSV file: this column is left out.")
        }
    }

    private func summary(_ preview: SnippetImportPreview) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(preview.plan.new.count) snippets will be added.", comment: "Import preview. Plural.")
            if preview.rejected > 0 {
                Label {
                    Text("\(preview.rejected) entries cannot be imported.", comment: "Import preview: rows without a text, with a bad abbreviation or too long. Plural.")
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
            if !preview.plan.duplicates.isEmpty {
                Text("\(preview.plan.duplicates.count) snippets are here already.", comment: "Import preview: duplicates. Plural.")
                Picker("Duplicates", selection: $importer.duplicates) {
                    Text("Skip them", comment: "Import: what happens to duplicates.").tag(SnippetTransfer.DuplicateChoice.skip)
                    Text("Replace mine", comment: "Import: what happens to duplicates.").tag(SnippetTransfer.DuplicateChoice.replace)
                    Text("Keep both", comment: "Import: what happens to duplicates.").tag(SnippetTransfer.DuplicateChoice.keepBoth)
                }
                .pickerStyle(.radioGroup)
                .horizontalRadioGroupLayout()
            }
            warnings(preview)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func warnings(_ preview: SnippetImportPreview) -> some View {
        let flagged: [(Int, Text)] = [
            (preview.count(.hidden), Text("\(preview.count(.hidden)) snippets hide characters.", comment: "Import preview. Plural.")),
            (preview.count(.mixed), Text("\(preview.count(.mixed)) abbreviations mix alphabets.", comment: "Import preview. Plural.")),
            (preview.count(.readsClipboard), Text("\(preview.count(.readsClipboard)) snippets take what is on the clipboard.", comment: "Import preview. Plural.")),
            (preview.count(.mayRunLines), Text("\(preview.count(.mayRunLines)) snippets may run lines in a terminal.", comment: "Import preview. Plural."))
        ]
        ForEach(Array(flagged.enumerated()), id: \.offset) { _, entry in
            if entry.0 > 0 {
                Label { entry.1 } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
            }
        }
        Text("Importing approves these snippets. Import only files you trust.", comment: "Import preview.")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    /// Flagged first, so nothing that matters is far down a long list.
    private func list(_ preview: SnippetImportPreview) -> some View {
        List(preview.rows.filter { !$0.flags.isEmpty } + preview.rows.filter { $0.flags.isEmpty }) { row in
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack {
                        Text(verbatim: SnippetsModel.title(row.snippet)).lineLimit(1)
                        Text(verbatim: SnippetMenu.preview(row.snippet.abbreviation))
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    Text(verbatim: SnippetMenu.preview(row.snippet.text))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    SnippetFlagNotes(flags: row.flags)
                }
                Spacer()
                if row.isDuplicate {
                    Text("Duplicate", comment: "Import preview: badge of a snippet that is here already.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button("Show All…") { shown = row }
            }
        }
        .listStyle(.bordered)
    }

    private var footer: some View {
        HStack {
            if importer.isWorking {
                ProgressView().controlSize(.small)
                Text("Working…", comment: "Import of snippets: reading the file or saving.")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Cancel", role: .cancel) { importer.cancel() }
                .keyboardShortcut(.cancelAction)
            Button {
                importer.commit()
            } label: {
                Text("Import \(importer.count)", comment: "Button of the import sheet; the value is how many snippets it saves.")
            }
            .keyboardShortcut(.defaultAction)
            .disabled(!importer.canImport)
        }
    }
}
