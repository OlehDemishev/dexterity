import SwiftUI
import DexterityCore

/// A drawing of a shape: the line, and a dot where it began. System colors, so light and dark both read.
struct ShapeDrawing: View {
    let points: [ShapePoint]
    var inset = 6.0

    var body: some View {
        Canvas { context, size in
            guard points.count > 1 else { return }
            let box = CGSize(width: max(0, size.width - 2 * inset), height: max(0, size.height - 2 * inset))
            func place(_ p: ShapePoint) -> CGPoint {
                CGPoint(x: inset + p.x * box.width, y: inset + (1 - p.y) * box.height)
            }
            var line = Path()
            line.addLines(points.map(place))
            context.stroke(line, with: .color(.primary), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            let start = place(points[0])
            context.fill(Path(ellipseIn: CGRect(x: start.x - 3.5, y: start.y - 3.5, width: 7, height: 7)), with: .color(.accentColor))
        }
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor), lineWidth: 1))
    }
}

/// A trackpad-shaped area that shows the drawing while it is made. Only a drawing that counts is shown (keys held with
/// one finger, or 3-5 fingers); nothing stays after the lift.
private struct LivePad: View {
    let live: ShapeLive?
    let aspect: Double
    let recording: Bool

    var body: some View {
        Canvas { context, size in
            let frame = RoundedRectangle(cornerRadius: 10).path(in: CGRect(origin: .zero, size: size))
            context.fill(frame, with: .color(Color(nsColor: .controlBackgroundColor)))
            context.stroke(frame, with: .color(Color(nsColor: .separatorColor)), lineWidth: 1)
            guard let live, live.points.count > 1, live.width > 0, live.height > 0 else { return }
            func place(_ p: ShapePoint) -> CGPoint {
                CGPoint(x: p.x / live.width * size.width, y: (1 - p.y / live.height) * size.height)
            }
            var line = Path()
            line.addLines(live.points.map(place))
            context.stroke(line, with: .color(.accentColor), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            let start = place(live.points[0])
            context.fill(Path(ellipseIn: CGRect(x: start.x - 4, y: start.y - 4, width: 8, height: 8)), with: .color(.accentColor))
        }
        .aspectRatio(aspect, contentMode: .fit)
        .frame(maxWidth: 260)
        .opacity(recording ? 1 : 0.5)
        .accessibilityHidden(true)
    }
}

/// The New Shape sheet (ADR-0046): draw the shape on the trackpad up to three times, name it, save it. While it is open
/// the engine records drawings and no rule runs; closing it, however, gives the rules back.
struct OwnShapeSheet: View {
    @StateObject var model: OwnShapeEditorModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Group {
                if model.editingID == nil {
                    Text("New Shape", comment: "Title of the sheet where the user draws a shape of their own.")
                } else {
                    Text("Edit Shape", comment: "Title of the sheet where the user changes a shape of their own.")
                }
            }
            .font(.title2.weight(.semibold))

            instructions

            LivePad(live: model.live, aspect: model.padAspect, recording: model.recording)

            HStack(alignment: .top, spacing: 12) {
                ForEach(Array(model.samples.enumerated()), id: \.offset) { index, sample in
                    VStack(spacing: 4) {
                        ShapeDrawing(points: sample)
                            .frame(width: 96, height: 96)
                            .accessibilityLabel(Text("Drawing \(index + 1)", comment: "VoiceOver label of one of the drawings in the New Shape sheet. The value is 1, 2 or 3."))
                        Button {
                            model.remove(at: index)
                        } label: {
                            Label("Remove", systemImage: "minus.circle")
                                .labelStyle(.titleAndIcon)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(Text("Remove drawing \(index + 1)", comment: "VoiceOver label of the button that removes one drawing in the New Shape sheet. The value is 1, 2 or 3."))
                    }
                }
                if model.samples.isEmpty {
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4]))
                        .foregroundStyle(.secondary)
                        .frame(width: 96, height: 96)
                        .overlay {
                            Text("No drawing yet", comment: "New Shape sheet: shown where the first drawing will appear.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                }
                Spacer(minLength: 0)
            }

            if let notice = model.notice {
                Label {
                    Text(verbatim: notice).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "info.circle")
                }
                .foregroundStyle(.secondary)
                .font(.callout)
            }

            if !model.recording {
                Button {
                    model.start()
                } label: {
                    Text("Draw Again", comment: "New Shape sheet: button that starts listening to the trackpad again after it stopped (Pause, sleep).")
                }
            }

            TextField(text: $model.name) {
                Text("Name", comment: "New Shape sheet: the field for the name of the shape.")
            }
            .onChange(of: model.name) { _, value in
                if value.count > OwnShape.maxNameLength { model.name = String(value.prefix(OwnShape.maxNameLength)) }
            }
            if let nameNotice = model.nameNotice {
                Text(verbatim: nameNotice)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            Toggle(isOn: $model.onlyAsDrawn) {
                Text("Only in the direction I drew it", comment: "New Shape sheet: a checkbox. On, the shape is recognized only when drawn the same way round and from the same place as in the drawings; off, either way round (and from anywhere on a closed shape) counts.")
            }
            .toggleStyle(.checkbox)

            if let alike = model.lookAlike {
                Label {
                    Text("This looks like “\(alike.name)” (\(Loc.percent(alike.percent))). A drawing of either may be taken for the other. You can still save it.",
                         comment: "New Shape sheet: the drawings look like a shape that is already known. The first value is that shape's name, the second how alike they are, e.g. “86%”. Use the quotation marks of your language.")
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle")
                }
                .foregroundStyle(.orange)
                .font(.callout)
            }

            HStack {
                Spacer()
                Button(role: .cancel) {
                    dismiss()
                } label: {
                    Text("Cancel", comment: "Button that closes the New Shape sheet without saving.")
                }
                .keyboardShortcut(.cancelAction)
                Button {
                    if model.save() { dismiss() }
                } label: {
                    Text("Save", comment: "Button that saves the new shape.")
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!model.canSave)
            }
        }
        .padding(20)
        .frame(width: 460)
        .onAppear { model.start() }
        .onDisappear { model.stop() }
    }

    @ViewBuilder
    private var instructions: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if model.recording {
                ProgressView().controlSize(.small).accessibilityHidden(true)
            }
            if model.recording {
                Text("Draw the shape on the trackpad: hold Control, Option, Shift or Command and draw with one finger, or draw with three, four or five fingers together. Lift to finish a drawing. Draw it two or three times the way you would normally draw it. No rule runs meanwhile.",
                     comment: "New Shape sheet: what to do while Dexterity is watching the trackpad for a drawing. Use the names of the keys on a Mac keyboard in your language (Control, Option, Shift, Command).")
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("The trackpad is not being watched now. Press Draw Again to draw on it.",
                     comment: "New Shape sheet: shown after the recording stopped (Pause, sleep, or another reason).")
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The shapes of one's own, under the shape picker: make a new one, change or delete the chosen one.
struct OwnShapeTools: View {
    @EnvironmentObject var editor: RuleEditorModel
    /// The id of the shape the rule has now.
    let current: String
    /// Called with the id of a shape just saved, to choose it for the rule.
    let choose: (String) -> Void

    private struct SheetRequest: Identifiable {
        let id = UUID()
        let model: OwnShapeEditorModel
    }

    @State private var sheet: SheetRequest?
    @State private var confirmDelete = false

    private var own: OwnShape? { editor.shapes.ownShape(current) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Button { open(editing: nil) } label: {
                    Text("New Shape…", comment: "Button under the shape picker in the rule editor: draw a shape of your own on the trackpad.")
                }
                if let own {
                    Button { open(editing: own) } label: {
                        Text("Edit…", comment: "Button under the shape picker in the rule editor: change the chosen shape of your own.")
                    }
                    Button(role: .destructive) { confirmDelete = true } label: {
                        Text("Delete…", comment: "Button under the shape picker in the rule editor: delete the chosen shape of your own.")
                    }
                }
            }
            if editor.unreadableShapes > 0 {
                Text("\(editor.unreadableShapes) shapes in shapes.json cannot be read. They are kept as they are and not used.",
                     comment: "Rule editor, under the shape picker: some shapes in the shapes file are damaged. The value is how many. Plural.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if editor.unusedShapes > 0 {
                Text("\(editor.unusedShapes) more shapes are kept but not used. Delete some of the others to use them.",
                     comment: "Rule editor, under the shape picker: more shapes of one's own are saved than Dexterity uses (24 at most). The value is how many are left out. Plural.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .sheet(item: $sheet) { request in
            OwnShapeSheet(model: request.model)
        }
        .confirmationDialog(
            Text("Delete “\(own?.name ?? "")”?", comment: "Title of the confirmation before a shape of one's own is deleted. The value is the shape's name. Use the quotation marks of your language."),
            isPresented: $confirmDelete,
            titleVisibility: .visible
        ) {
            Button(role: .destructive) {
                if let own { editor.deleteShape(own.id) }
            } label: {
                Text("Delete Shape", comment: "Button that deletes a shape of one's own, in a confirmation.")
            }
            Button(role: .cancel) { } label: {
                Text("Cancel", comment: "Button that closes the confirmation without deleting.")
            }
        } message: {
            deleteMessage
        }
    }

    private var deleteMessage: Text {
        guard let own else { return Text(verbatim: "") }
        let names = editor.rulesUsing(shape: own.id)
        if names.isEmpty {
            return Text("No rule uses this shape. This cannot be undone.", comment: "Confirmation before a shape of one's own is deleted: no rule uses it.")
        }
        let list = names.map { "“\($0)”" }.formatted(.list(type: .and))
        return Text("These rules use it: \(list). They stay, but they do not run until you choose another shape for them. This cannot be undone.",
                    comment: "Confirmation before a shape of one's own is deleted. The value is a list of rule names with quotation marks, e.g. “Hide”, “Quit”.")
    }

    private func open(editing shape: OwnShape?) {
        let model = editor.makeShapeEditor(editing: shape)
        model.onSaved = choose
        sheet = SheetRequest(model: model)
    }
}
