import Foundation

/// A hover summary derived from the Effect column and the cue's original override blocks.
public struct ASSEffectDescriptor: Equatable, Sendable {
    public let hasEffects: Bool
    public let tooltipText: String?

    public static func describe(effectField: String?, inlineTags: [String]) -> ASSEffectDescriptor {
        let field = effectField?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !field.isEmpty || !inlineTags.isEmpty else {
            return Self(hasEffects: false, tooltipText: nil)
        }

        func rawDescription() -> Self {
            let raw = ([field] + inlineTags).filter { !$0.isEmpty }.joined(separator: " ")
            return Self(hasEffects: true, tooltipText: raw)
        }

        var descriptions = field.isEmpty ? [] : [field]
        var recognizedTag = false
        for block in inlineTags {
            // A block can contain several commands, including repeated formatting toggles.
            let commands = block.split(separator: "\\", omittingEmptySubsequences: false).dropFirst()
            guard !commands.isEmpty else { return rawDescription() }
            for command in commands {
                let label = Self.label(for: command)
                if label != nil { recognizedTag = true }
                let description = label ?? "\\" + command.trimmingCharacters(in: CharacterSet(charactersIn: "}"))
                if !descriptions.contains(description) { descriptions.append(description) }
                if descriptions.count > 4 { return rawDescription() }
            }
        }
        if !inlineTags.isEmpty && !recognizedTag { return rawDescription() }
        let summary = descriptions.joined(separator: ", ")
        return summary.count > 180 ? rawDescription() : Self(hasEffects: true, tooltipText: summary)
    }

    private static func label(for command: Substring) -> String? {
        // Font names can begin immediately after fn. Other parameters start after the tag name.
        if command.hasPrefix("fn") { return "Font" }
        let name = command.prefix(while: \.isLetter)
        switch name {
        case "i": return "Italic"
        case "b": return "Bold"
        case "u": return "Underline"
        case "s": return "Strikeout"
        case "an":
            let alignment = command.dropFirst(2).prefix(while: \.isNumber)
            guard let number = Int(alignment), (1...9).contains(number) else { return nil }
            return "Alignment"
        case "pos": return "Positioned"
        case "move": return "Animated movement"
        case "fad", "fade": return "Fade"
        case "c": return "Color override"
        case "fs": return "Size"
        case "bord": return "Border"
        case "shad": return "Shadow"
        case "blur", "be": return "Blur"
        case "frz", "frx", "fry": return "Rotation"
        case "k", "K", "kf", "ko": return "Karaoke timing"
        case "clip", "iclip": return "Clipping mask"
        default:
            return ["1c", "2c", "3c", "4c"].contains(String(command.prefix(2))) ? "Color override" : nil
        }
    }
}
