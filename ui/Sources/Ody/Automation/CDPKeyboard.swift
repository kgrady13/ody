import Foundation

/// Key names as the DOM's `KeyboardEvent.key`, turned into `Input.dispatchKeyEvent` parameters.
enum CDPKeyboard {
    struct Key {
        let key: String
        let code: String
        let keyCode: Int
        var text: String?
        var location = 0
    }

    struct Chord {
        let key: Key
        let modifiers: Int
        let modifierKeys: [Key]
        /// What macOS's key bindings would turn the chord into; injected key events skip them, so they ride along.
        let commands: [String]
    }

    static let modifierBits = ["Alt": 1, "Control": 2, "Meta": 4, "Shift": 8]

    private static let named: [String: Key] = {
        var keys: [String: Key] = [
            "Enter": Key(key: "Enter", code: "Enter", keyCode: 13, text: "\r"),
            "Tab": Key(key: "Tab", code: "Tab", keyCode: 9, text: "\t"),
            "Backspace": Key(key: "Backspace", code: "Backspace", keyCode: 8),
            "Delete": Key(key: "Delete", code: "Delete", keyCode: 46),
            "Escape": Key(key: "Escape", code: "Escape", keyCode: 27),
            "Insert": Key(key: "Insert", code: "Insert", keyCode: 45),
            "Home": Key(key: "Home", code: "Home", keyCode: 36),
            "End": Key(key: "End", code: "End", keyCode: 35),
            "PageUp": Key(key: "PageUp", code: "PageUp", keyCode: 33),
            "PageDown": Key(key: "PageDown", code: "PageDown", keyCode: 34),
            "ArrowLeft": Key(key: "ArrowLeft", code: "ArrowLeft", keyCode: 37),
            "ArrowUp": Key(key: "ArrowUp", code: "ArrowUp", keyCode: 38),
            "ArrowRight": Key(key: "ArrowRight", code: "ArrowRight", keyCode: 39),
            "ArrowDown": Key(key: "ArrowDown", code: "ArrowDown", keyCode: 40),
            "Shift": Key(key: "Shift", code: "ShiftLeft", keyCode: 16, location: 1),
            "Control": Key(key: "Control", code: "ControlLeft", keyCode: 17, location: 1),
            "Alt": Key(key: "Alt", code: "AltLeft", keyCode: 18, location: 1),
            "Meta": Key(key: "Meta", code: "MetaLeft", keyCode: 91, location: 1),
        ]
        for n in 1...12 { keys["F\(n)"] = Key(key: "F\(n)", code: "F\(n)", keyCode: 111 + n) }
        keys["Space"] = character(" ")
        return keys
    }()

    private static let punctuation: [Character: (code: String, keyCode: Int, shifted: Character)] = [
        "`": ("Backquote", 192, "~"), "-": ("Minus", 189, "_"), "=": ("Equal", 187, "+"),
        "[": ("BracketLeft", 219, "{"), "]": ("BracketRight", 221, "}"), "\\": ("Backslash", 220, "|"),
        ";": ("Semicolon", 186, ":"), "'": ("Quote", 222, "\""), ",": ("Comma", 188, "<"),
        ".": ("Period", 190, ">"), "/": ("Slash", 191, "?"),
    ]
    private static let shiftedDigits: [Character] = [")", "!", "@", "#", "$", "%", "^", "&", "*", "("]

    /// A key on a US keyboard that types the character, nil for any other character.
    static func character(_ character: Character) -> Key? {
        let text = String(character)
        if character == "\n" || character == "\r" { return named["Enter"] }
        if character == "\t" { return named["Tab"] }
        if character == " " { return Key(key: " ", code: "Space", keyCode: 32, text: " ") }
        guard character.isASCII, let ascii = character.asciiValue else { return nil }
        if character.isLetter {
            let upper = Character(text.uppercased())
            return Key(key: text, code: "Key\(upper)", keyCode: Int(upper.asciiValue!), text: text)
        }
        if character.isNumber {
            return Key(key: text, code: "Digit\(text)", keyCode: Int(ascii), text: text)
        }
        if let digit = shiftedDigits.firstIndex(of: character) {
            return Key(key: text, code: "Digit\(digit)", keyCode: 48 + digit, text: text)
        }
        if let entry = punctuation[character] {
            return Key(key: text, code: entry.code, keyCode: entry.keyCode, text: text)
        }
        if let entry = punctuation.first(where: { $0.value.shifted == character })?.value {
            return Key(key: text, code: entry.code, keyCode: entry.keyCode, text: text)
        }
        return nil
    }

    /// Parses "Enter", "a", "Shift+Tab" or "Meta+Shift+z"; "Mod" is Meta, as on a Mac.
    static func chord(_ description: String) throws -> Chord {
        var parts = description.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        // "Meta++" names the plus key.
        if description.hasSuffix("++") { parts = parts.dropLast(2) + ["+"] }
        guard let last = parts.popLast(), !last.isEmpty else {
            throw ScriptError("press() needs a key, got \"\(description)\"")
        }
        var modifiers = 0
        var modifierKeys: [Key] = []
        for part in parts {
            let name =
                part == "Mod" || part == "Command" || part == "Cmd"
                ? "Meta" : part == "Ctrl" ? "Control" : part == "Option" ? "Alt" : part
            guard let bit = modifierBits[name] else {
                throw ScriptError("unknown modifier \"\(part)\" in \"\(description)\"; use Shift, Control, Alt or Meta")
            }
            modifiers |= bit
            modifierKeys.append(named[name]!)
        }
        guard var key = named[last] ?? (last.count == 1 ? character(last.first!) : nil) else {
            throw ScriptError(
                "unknown key \"\(last)\"; use a character or a KeyboardEvent.key name such as Enter, Tab, Escape, ArrowDown"
            )
        }
        if modifiers & modifierBits["Shift"]! != 0, key.text?.count == 1, let letter = key.text?.first, letter.isLetter
        {
            key = Key(key: letter.uppercased(), code: key.code, keyCode: key.keyCode, text: letter.uppercased())
        }
        if modifiers & (modifierBits["Control"]! | modifierBits["Meta"]!) != 0 { key.text = nil }
        return Chord(key: key, modifiers: modifiers, modifierKeys: modifierKeys, commands: commands(key.key, modifiers))
    }

    private static func commands(_ key: String, _ modifiers: Int) -> [String] {
        let meta = modifiers & 4 != 0, alt = modifiers & 1 != 0, shift = modifiers & 8 != 0
        let plain = modifiers & ~8 == 0
        switch key.lowercased() {
        case "a" where meta: return ["selectAll"]
        case "c" where meta: return ["copy"]
        case "x" where meta: return ["cut"]
        case "v" where meta: return ["paste"]
        case "z" where meta: return [shift ? "redo" : "undo"]
        case "backspace" where meta: return ["deleteToBeginningOfLine"]
        case "backspace" where alt: return ["deleteWordBackward"]
        case "backspace" where plain: return ["deleteBackward"]
        case "delete" where alt: return ["deleteWordForward"]
        case "delete" where plain: return ["deleteForward"]
        case "arrowleft" where meta:
            return [shift ? "moveToBeginningOfLineAndModifySelection" : "moveToBeginningOfLine"]
        case "arrowright" where meta: return [shift ? "moveToEndOfLineAndModifySelection" : "moveToEndOfLine"]
        case "arrowup" where meta:
            return [shift ? "moveToBeginningOfDocumentAndModifySelection" : "moveToBeginningOfDocument"]
        case "arrowdown" where meta: return [shift ? "moveToEndOfDocumentAndModifySelection" : "moveToEndOfDocument"]
        case "arrowleft" where alt: return [shift ? "moveWordLeftAndModifySelection" : "moveWordLeft"]
        case "arrowright" where alt: return [shift ? "moveWordRightAndModifySelection" : "moveWordRight"]
        default: return []
        }
    }
}
