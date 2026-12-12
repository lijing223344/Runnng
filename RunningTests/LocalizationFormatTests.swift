import XCTest
@testable import Running

/// Both languages read the code's arguments through the same slots. A %@ that
/// takes a number — a language's word order against the code's — is a crash,
/// as happened on the saved-results toast for a beep test in Chinese.
final class LocalizationFormatTests: XCTestCase {
    private func strings(_ language: String, in bundle: Bundle = .main) throws -> [String: String] {
        let path = try XCTUnwrap(
            bundle.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: language),
            "\(language) has no strings table"
        )
        return try XCTUnwrap(NSDictionary(contentsOfFile: path) as? [String: String])
    }

    /// The arguments a format reads through a pointer — an object, a C string —
    /// by their position. A bare percent sign in prose ("100% intensity") reads
    /// no argument, and a "%%" is a literal.
    private func pointerArguments(_ format: String) -> Set<Int> {
        let conversion = #/%(?:(\d+)\$)?[-+0#]*\d*(?:\.\d+)?(?:hh|h|ll|l|q|z|t|j|L)?([@sSpdiuoxXfFeEgGaAcC])/#
        var slots: Set<Int> = []
        var next = 1
        for match in format.replacingOccurrences(of: "%%", with: "").matches(of: conversion) {
            let slot = match.1.flatMap { Int($0) } ?? next
            if match.1 == nil { next += 1 }
            if "@sSp".contains(match.2) { slots.insert(slot) }
        }
        return slots
    }

    private func assertSameObjects(_ english: [String: String], _ chinese: [String: String],
                                   file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(Set(english.keys), Set(chinese.keys), "one language is missing keys", file: file, line: line)
        for key in english.keys.sorted() {
            XCTAssertEqual(pointerArguments(english[key] ?? ""), pointerArguments(chinese[key] ?? ""),
                           "\(key): en \"\(english[key] ?? "")\" · zh-Hans \"\(chinese[key] ?? "")\"", file: file, line: line)
        }
    }

    func testBothLanguagesReadTheSameArgumentsAsObjects() throws {
        assertSameObjects(try strings("en"), try strings("zh-Hans"))
    }

    /// The watch has no tests of its own, and its tables ship inside the app.
    func testTheWatchReadsTheSameArgumentsAsObjects() throws {
        let watch = Bundle.main.url(forResource: "PaceCoach Watch App", withExtension: "app", subdirectory: "Watch")
        try XCTSkipIf(watch == nil, "this build does not embed the watch app")
        let bundle = try XCTUnwrap(Bundle(url: watch!))
        assertSameObjects(try strings("en", in: bundle), try strings("zh-Hans", in: bundle))
    }

    /// The toast that crashed: the count, the speed's name, the count again.
    func testTheSavedToastNamesTheSpeedAndTheCountInBothLanguages() throws {
        for language in ["en", "zh-Hans"] {
            let format = try XCTUnwrap(try strings(language)["field_test_saved_markers"])
            let message = String(format: format, 10, "MAS", 10)
            XCTAssertTrue(message.contains("MAS"), "\(language): \(message)")
            XCTAssertEqual(message.components(separatedBy: "10").count, 3, "\(language): \(message)")
        }
    }
}
