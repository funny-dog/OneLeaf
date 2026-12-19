import Foundation

public struct KeyShortcut: Codable, Equatable, Sendable {
    /// Carbon virtual key code (e.g., 49 = Space, 45 = N)
    public var keyCode: UInt32
    /// Carbon modifier flags (cmdKey=256, shiftKey=512, optionKey=2048, controlKey=4096)
    public var modifiers: UInt32

    public init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// Default main toggle shortcut: Option + Space
    public static let defaultToggleMain = KeyShortcut(keyCode: 49, modifiers: 2048)

    private static let nonShiftModifierMask: UInt32 = 256 | 2048 | 4096 // cmdKey | optionKey | controlKey

    private static let functionKeyNames: [UInt32: String] = [
        122: "F1",
        120: "F2",
        99: "F3",
        118: "F4",
        96: "F5",
        97: "F6",
        98: "F7",
        100: "F8",
        101: "F9",
        109: "F10",
        103: "F11",
        111: "F12",
        105: "F13",
        107: "F14",
        113: "F15",
        106: "F16",
        64: "F17",
        79: "F18",
        80: "F19",
        90: "F20"
    ]

    public static func isFunctionKey(_ code: UInt32) -> Bool {
        functionKeyNames[code] != nil
    }

    public static func isValidGlobalShortcut(keyCode: UInt32, modifiers: UInt32) -> Bool {
        if (modifiers & nonShiftModifierMask) != 0 {
            return true
        }
        return isFunctionKey(keyCode)
    }

    public var displayString: String {
        var parts = ""
        if (modifiers & 4096) != 0 { parts += "⌃" }
        if (modifiers & 2048) != 0 { parts += "⌥" }
        if (modifiers & 512) != 0 { parts += "⇧" }
        if (modifiers & 256) != 0 { parts += "⌘" }
        parts += Self.keyCodeName(keyCode)
        return parts
    }

    public static func keyCodeName(_ code: UInt32) -> String {
        if let fName = functionKeyNames[code] {
            return fName
        }
        switch code {
        case 0: return "A"
        case 1: return "S"
        case 2: return "D"
        case 3: return "F"
        case 4: return "H"
        case 5: return "G"
        case 6: return "Z"
        case 7: return "X"
        case 8: return "C"
        case 9: return "V"
        case 11: return "B"
        case 12: return "Q"
        case 13: return "W"
        case 14: return "E"
        case 15: return "R"
        case 16: return "Y"
        case 17: return "T"
        case 18: return "1"
        case 19: return "2"
        case 20: return "3"
        case 21: return "4"
        case 22: return "6"
        case 23: return "5"
        case 24: return "="
        case 25: return "9"
        case 26: return "7"
        case 27: return "-"
        case 28: return "8"
        case 29: return "0"
        case 30: return "]"
        case 31: return "O"
        case 32: return "U"
        case 33: return "["
        case 34: return "I"
        case 35: return "P"
        case 36: return "↩"
        case 37: return "L"
        case 38: return "J"
        case 39: return "'"
        case 40: return "K"
        case 41: return ";"
        case 42: return "\\"
        case 43: return ","
        case 44: return "/"
        case 45: return "N"
        case 46: return "M"
        case 47: return "."
        case 48: return "⇥"
        case 49: return "Space"
        case 50: return "`"
        case 51: return "⌫"
        case 53: return "⎋"
        default: return "Key(\(code))"
        }
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var toggleMainShortcut: KeyShortcut?
    public var automaticallyCheckAndInstallUpdates: Bool

    public init(
        toggleMainShortcut: KeyShortcut? = .defaultToggleMain,
        automaticallyCheckAndInstallUpdates: Bool = false
    ) {
        self.toggleMainShortcut = toggleMainShortcut
        self.automaticallyCheckAndInstallUpdates = automaticallyCheckAndInstallUpdates
    }

    private enum CodingKeys: String, CodingKey {
        case toggleMainShortcut
        case automaticallyCheckAndInstallUpdates
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if container.contains(.toggleMainShortcut) {
            self.toggleMainShortcut = try container.decodeIfPresent(KeyShortcut.self, forKey: .toggleMainShortcut)
        } else {
            self.toggleMainShortcut = .defaultToggleMain
        }
        self.automaticallyCheckAndInstallUpdates = try container.decodeIfPresent(Bool.self, forKey: .automaticallyCheckAndInstallUpdates) ?? false
    }
}
