import Foundation

// Compile with the app's protocol and translation sources. Always generate the
// most restrictive deadline when the same call occurs in multiple protocols.
var calls = [String: [String: TimeInterval]]()
for language in ["zh", "en"] {
    var limits = [String: TimeInterval]()
    for kind in FieldTestKind.allCases {
        for cue in FieldTestProtocol.of(kind).cues {
            guard case .speech(let phrase) = cue.kind, let end = cue.deadline else { continue }
            let text = FieldTestSpeechText.text(for: phrase, kind: kind, language: language)
            precondition(!text.hasPrefix("field_test_") && !text.isEmpty, "Missing translation")
            limits[text] = min(limits[text] ?? .infinity, end - cue.time)
        }
    }
    calls[language] = limits
}
let encoder = JSONEncoder()
encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
FileHandle.standardOutput.write(try encoder.encode(calls))
