import Foundation
import Testing

struct NativeSourceInvariantTests {
    /// A source-level tripwire for the project's SwiftUI conventions, not a Swift parser.
    /// Ignore ordinary comments and string literals before inspecting modifiers and braces.
    private func code(_ source: String) -> String {
        source.replacingOccurrences(
            of: #"//[^\n]*|/\*[\s\S]*?\*/|"{3}[\s\S]*?"{3}|"(?:\\.|[^"\\])*""#,
            with: " ", options: .regularExpression)
    }

    private func hasUnsupportedUI(_ source: String) -> Bool {
        source.range(of: #"@State\b|\.\s*task\s*[({]"#, options: .regularExpression) != nil
    }

    /// The compiler checks SDK availability; here also require a nonempty 15+ else path.
    private func hasUnguardedGlass(_ source: String) -> Bool {
        let api = #"\.(?:glassEffect(?:ID|Transition|Union)?|glassProminent|glass|scrollEdgeEffectStyle)\b|\b(?:GlassEffectContainer|ToolbarSpacer)\b"#
        guard source.range(of: api, options: .regularExpression) != nil else { return false }
        let guardPattern = #"if\s+#available\s*\(\s*macOS\s+26(?:\.0)?\s*,\s*\*\s*\)\s*\{"#
        var remaining = source[...]
        while let branch = remaining.range(of: guardPattern, options: .regularExpression) {
            if remaining[..<branch.lowerBound].range(of: api, options: .regularExpression) != nil { return true }
            var depth = 1
            var end = branch.upperBound
            while depth > 0 && end < source.endIndex {
                switch source[end] {
                case "{": depth += 1
                case "}": depth -= 1
                default: break
                }
                end = source.index(after: end)
            }
            if depth != 0 { return true }
            let guarded = source[branch.upperBound..<end]
            remaining = source[end...]
            if guarded.range(of: api, options: .regularExpression) != nil,
               String(remaining).range(of: #"^\s*else\s*\{\s*[^\s}]"#, options: .regularExpression) == nil {
                return true
            }
        }
        return remaining.range(of: api, options: .regularExpression) != nil
    }

    @Test func detectsMultilineModifiersAndRejectsAnUnrelatedAvailabilityCheck() {
        #expect(hasUnsupportedUI("@State private var n = 0"))
        #expect(hasUnsupportedUI("content.task\n (id: token) {}"))
        #expect(hasUnsupportedUI("content.task\n {}"))
        #expect(!hasUnsupportedUI(code("// @State\nlet name = \".task {}\"")))
        let guarded = "if #available(macOS 26.0, *) { HStack { v.glassEffect() } }"
        #expect(hasUnguardedGlass(guarded))
        #expect(hasUnguardedGlass(guarded + " else { }"))
        #expect(!hasUnguardedGlass(guarded + " else { v.background(.ultraThinMaterial) }"))
        #expect(hasUnguardedGlass(guarded + " else { v }\nv.buttonStyle(.glass)"))
    }

    @Test func productionSourcesRespectSwiftUIAndSequoiaContracts() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/VoicePill")
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var scanned = 0
        for case let file as URL in files where file.pathExtension == "swift" {
            let source = code(try String(contentsOf: file, encoding: .utf8))
            #expect(!hasUnsupportedUI(source), "Unsupported SwiftUI modifier: \(file.lastPathComponent)")
            #expect(!hasUnguardedGlass(source), "Glass needs a guarded fallback: \(file.lastPathComponent)")
            scanned += 1
        }
        #expect(scanned > 0)
    }
}
