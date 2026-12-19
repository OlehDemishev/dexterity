import SwiftUI
import DexterityCore

/// The state of the New Shape sheet (ADR-0046): up to three drawings of one shape, a name, and whether the direction
/// counts. The drawings come from the engine, which records them from the trackpad only while the sheet is open; nothing
/// is written until Save, and a drawing that is thrown away is gone (never logged, ADR-0015).
final class OwnShapeEditorModel: ObservableObject {
    @Published var name: String
    @Published var onlyAsDrawn: Bool
    @Published private(set) var samples: [[ShapePoint]]
    /// What the last touch was, when it was no drawing or when there is no room for it: shown under the drawings.
    @Published private(set) var notice: String?
    /// The engine records drawings now. False after any end of the recording (Pause, sleep, a failed start): Draw Again.
    @Published private(set) var recording = false
    /// The drawing that counts, as far as it has come, while the fingers move; nil otherwise. Dropped at the lift and at
    /// every end: nothing of it is kept.
    @Published private(set) var live: ShapeLive?
    /// The shape of the trackpad's area, from the last live drawing (width ÷ height); the usual one until there is one.
    private(set) var padAspect = 160.0 / 115.0

    /// nil for a new shape; the id of the one being edited.
    let editingID: String?
    private unowned let app: AppModel
    /// Called with the id of the shape after Save, so the rule that opened the sheet can use it.
    var onSaved: ((String) -> Void)?

    init(app: AppModel, editing: OwnShape?) {
        self.app = app
        editingID = editing?.id
        name = editing?.name ?? ""
        onlyAsDrawn = editing?.onlyAsDrawn ?? false
        samples = editing?.samples ?? []
    }

    var canAddDrawing: Bool { samples.count < OwnShape.maxSamples }
    /// The one check of the name that the file uses too, so Save is on exactly when the shape can be written.
    var nameProblem: OwnShapeNameProblem? { OwnShape.nameProblem(name) }
    var canSave: Bool { nameProblem == nil && !samples.isEmpty }

    /// What is wrong with a name that is typed (not an empty one: the field says Name already), in words.
    var nameNotice: String? {
        switch nameProblem {
        case .hiddenCharacters?:
            return String(localized: "The name has a control or invisible character. Remove it to save.", comment: "New Shape sheet: the name holds a character that cannot be seen or typed normally (a control character, a zero-width space, a direction mark). Shown under the name field.")
        case .tooLong?:
            return String(localized: "The name is too long.", comment: "New Shape sheet: the name has more characters than a shape's name may have. Shown under the name field.")
        case .empty?, nil:
            return nil
        }
    }

    // MARK: - Recording

    func start() {
        app.onShapeRecording = { [weak self] event in self?.receive(event) }
        let result = app.run(.startShapeRecording)
        // It records only if the engine said ok: anything else is a failure to say, and no handler is kept for it.
        guard case .ok = result else {
            app.onShapeRecording = nil
            recording = false
            if case .failed(let text) = result {
                // Said here, in the sheet, not in the message line of a window behind it.
                app.message = nil
                notice = text
            }
            return
        }
        recording = true
        notice = nil
    }

    /// The sheet closed, whichever way: the engine gives the rules back.
    func stop() {
        app.onShapeRecording = nil
        recording = false
        live = nil
        app.run(.cancelShapeRecording)
    }

    private func receive(_ event: ShapeRecordingEvent) {
        switch event {
        case .live(let drawing):
            if let drawing, drawing.height > 0 { padAspect = drawing.width / drawing.height }
            live = drawing
        case .drawn(let sample):
            live = nil
            if canAddDrawing {
                samples.append(sample)
                notice = nil
            } else {
                notice = String(localized: "Three drawings are enough. Remove one to draw another.", comment: "New Shape sheet: the user drew a fourth drawing; at most three are kept.")
            }
        case .rejected(let miss):
            live = nil
            notice = miss.message(shapes: app.shapes)
        case .ended:
            live = nil
            recording = false
        }
    }

    func remove(at index: Int) {
        guard samples.indices.contains(index) else { return }
        samples.remove(at: index)
        notice = nil
    }

    // MARK: - What the drawings look like

    /// The known shape the drawings look most like, if any is alike enough to warn about (ADR-0046: from 80 %). The shape
    /// is judged as it will be stored, with "only as drawn", and compared both ways.
    var lookAlike: (name: String, percent: Int)? {
        guard let found = app.shapes.lookAlike(samples: samples, onlyAsDrawn: onlyAsDrawn, excluding: editingID) else { return nil }
        return (app.shapes.displayName(for: found.id), Int((found.score * 100).rounded(.down)))
    }

    // MARK: - Save

    /// Saves the shape. True when it was saved (the sheet then closes).
    func save() -> Bool {
        var shape = OwnShape(id: editingID ?? UUID().uuidString, name: name, onlyAsDrawn: onlyAsDrawn, samples: samples)
        shape.name = OwnShape.clean(name: name)
        let result = app.run(.saveShape(shape: shape))
        if case .failed(let text) = result {
            app.message = nil
            notice = text
            return false
        }
        guard case .ok = result else { return false }
        // The engine ended the recording with the save; the handler is no longer needed.
        app.onShapeRecording = nil
        recording = false
        live = nil
        onSaved?(shape.id)
        return true
    }
}
