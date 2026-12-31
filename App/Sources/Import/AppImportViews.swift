import SwiftUI
import DexterityCore

/// General → the button and the sheet of an import from another app (ADR-0072).
struct AppImportSection: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var importer = AppImportModel()

    var body: some View {
        Section("Import") {
            Text("Bring over rules and key remaps from BetterTouchTool, Karabiner-Elements or Rectangle.",
                 comment: "Note in General above the import button.")
                .font(Look.noteFont)
                .foregroundStyle(.secondary)
            Button("Import from Another App…") { importer.chooseFile(app: model) }
        }
        .scaledSheet(isPresented: $importer.isPresented) {
            AppImportSheet(importer: importer).environmentObject(model)
        }
    }
}

struct AppImportSheet: View {
    @ObservedObject var importer: AppImportModel
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Import from Another App", comment: "Title of the import sheet.").font(.title3.weight(.semibold))
            if let failure = importer.failure {
                WarningLabel.failure(failure).fixedSize(horizontal: false, vertical: true)
            }
            if let preview = importer.preview {
                summary(preview)
                list(preview)
            } else {
                if let result = importer.result { Text(verbatim: result).fixedSize(horizontal: false, vertical: true) }
                Spacer()
            }
            footer
        }
        .padding(16)
        .frame(width: 620, height: 600)
    }

    private func summary(_ preview: AppImportPreview) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("From \(preview.source.title)", comment: "Import sheet. The value is the name of an app.")
            Text("Rules: \(preview.rules.count). Key remaps: \(preview.remaps.count).", comment: "Import sheet: what would be added.")
            if preview.present > 0 {
                Text("Already here: \(preview.present).", comment: "Import sheet: entries that are not added again.")
            }
            if preview.waiting > 0 {
                Text("Rules that run commands or press keys: \(preview.waiting). Each waits for your approval after the import.",
                     comment: "Import sheet.")
            }
        }
        .font(Look.noteFont)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func list(_ preview: AppImportPreview) -> some View {
        List {
            ForEach(preview.rules) { rule in
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: VisibleText.make(rule.sentence).text).lineLimit(3)
                    if !rule.enabled {
                        Text("Off", comment: "Import sheet: this rule is switched off.").font(Look.noteFont).foregroundStyle(.secondary)
                    }
                }
            }
            ForEach(preview.remaps) { remap in
                Text(verbatim: "\(KeyRemapCatalog.name(of: remap.fromUsage)) → \(KeyRemapCatalog.name(of: remap.toUsage))")
            }
            if !preview.skipped.isEmpty {
                Section {
                    ForEach(Array(preview.skipped.enumerated()), id: \.offset) { _, entry in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: VisibleText.make(entry.what).text).lineLimit(2)
                            Text(verbatim: entry.reason.message).font(Look.noteFont).foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Not imported: \(preview.skipped.count)", comment: "Import sheet: heading of the entries left out.")
                }
            }
        }
    }

    private var footer: some View {
        HStack {
            Spacer()
            if let preview = importer.preview {
                Button("Cancel", role: .cancel) { importer.isPresented = false }.keyboardShortcut(.cancelAction)
                Button("Import") { importer.commit(app: model) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(preview.count == 0)
            } else {
                Button("Close") { importer.isPresented = false }.keyboardShortcut(.defaultAction)
            }
        }
    }
}
