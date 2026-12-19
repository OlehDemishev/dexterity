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
    var canSave: Bool { !OwnShape.clean(name: name).isEmpty && !samples.isEmpty }

    // MARK: - Recording

    func start() {
        app.onShapeRecording = { [weak self] event in self?.receive(event) }
        let result = app.run(.startShapeRecording)
        if case .failed(let text) = result {
            // Said here, in the sheet, not in the message line of a window behind it.
            app.message = nil
            notice = text
            recording = false
        } else {
            recording = true
            notice = nil
        }
    }

    /// The sheet closed, whichever way: the engine gives the rules back.
    func stop() {
        app.onShapeRecording = nil
        recording = false
        app.run(.cancelShapeRecording)
    }

    private func receive(_ event: ShapeRecordingEvent) {
        switch event {
        case .drawn(let sample):
            if canAddDrawing {
                samples.append(sample)
                notice = nil
            } else {
                notice = String(localized: "Three drawings are enough. Remove one to draw another.", comment: "New Shape sheet: the user drew a fourth drawing; at most three are kept.")
            }
        case .rejected(let miss):
            notice = miss.message(shapes: app.shapes)
        case .ended:
            recording = false
        }
    }

    func remove(at index: Int) {
        guard samples.indices.contains(index) else { return }
        samples.remove(at: index)
        notice = nil
    }

    // MARK: - What the drawings look like

    /// The known shape the drawings look most like, if any is alike enough to warn about (ADR-0046: from 80 %).
    var lookAlike: (name: String, percent: Int)? {
        var best: ShapeScore?
        for sample in samples {
            guard let found = app.shapes.lookAlike(sample, excluding: editingID) else { continue }
            if best == nil || found.score > best!.score { best = found }
        }
        guard let best else { return nil }
        return (app.shapes.displayName(for: best.id), Int((best.score * 100).rounded(.down)))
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
        onSaved?(shape.id)
        return true
    }
}
