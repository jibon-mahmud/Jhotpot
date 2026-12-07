import Foundation
@testable import ClipFlowCore

/// In-memory pasteboard for tests.
final class FakePasteboard: PasteboardSource, @unchecked Sendable {
    private(set) var changeCount = 0
    private var dataByType: [String: Data] = [:]
    private var orderedTypes: [String] = []
    private var files: [URL] = []

    var types: [String] { orderedTypes }

    func data(forType type: String) -> Data? { dataByType[type] }

    func string(forType type: String) -> String? {
        dataByType[type].flatMap { String(data: $0, encoding: .utf8) }
    }

    func fileURLs() -> [URL] { files }

    /// Replaces the contents, like a new copy (Cmd+C / Cmd+X).
    @discardableResult
    func set(
        string: String? = nil,
        extra: [String: Data] = [:],
        markers: [String] = [],
        files: [URL] = []
    ) -> Self {
        changeCount += 1
        dataByType = extra
        orderedTypes = []
        if let string {
            dataByType[PasteboardTypes.string] = Data(string.utf8)
            orderedTypes.append(PasteboardTypes.string)
        }
        orderedTypes += extra.keys.sorted()
        for marker in markers {
            orderedTypes.append(marker)
            dataByType[marker] = Data()
        }
        self.files = files
        if !files.isEmpty { orderedTypes.append(PasteboardTypes.fileURL) }
        return self
    }
}

extension CaptureDecision {
    var clip: CapturedClip? {
        if case .capture(let clip) = self { return clip }
        return nil
    }

    var skipReason: SkipReason? {
        if case .skip(let reason) = self { return reason }
        return nil
    }
}

/// A tiny valid 1×1 PNG.
let onePixelPNG = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!

func decide(_ pasteboard: FakePasteboard, source: SourceApp? = nil, settings: CaptureSettings = CaptureSettings()) -> CaptureDecision {
    ClipCapturer.decide(pasteboard: pasteboard, source: source, settings: settings)
}
