import Foundation

/// A single hotkey: a Carbon key code + modifier mask that, when pressed, drives one or more apps.
///
/// `bundleIdentifiers` is an ordered, non-empty list of target apps:
/// - One app: press to bring it forward, press again to cycle its windows (the original behaviour).
/// - Two or more apps (an "app group"): press to cycle between the apps in this order, giving up
///   per-window cycling. See `AppGroupCycle` for the pure decision logic.
///
/// `keyCode` is a Carbon virtual key (kVK_*). `modifiers` is a Carbon modifier mask (the value
/// `HotkeyManager.hyper` produces for ⌃⌥⇧⌘). Storing raw Carbon values keeps the config in the
/// same vocabulary the hotkey registration uses, so there's no NSEvent<->Carbon translation here.
public struct AppBinding: Codable, Equatable, Sendable {
    public var keyCode: Int
    public var modifiers: UInt32
    public var bundleIdentifiers: [String]

    /// Convenience for a single-app binding (the common case, and what existing call sites use).
    public init(keyCode: Int, modifiers: UInt32, bundleIdentifier: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.bundleIdentifiers = [bundleIdentifier]
    }

    /// Multi-app (or single-app) binding. `bundleIdentifiers` must be non-empty.
    public init(keyCode: Int, modifiers: UInt32, bundleIdentifiers: [String]) {
        precondition(!bundleIdentifiers.isEmpty, "bundleIdentifiers must not be empty")
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.bundleIdentifiers = bundleIdentifiers
    }

    /// The first target — the app a single-app binding drives, or a group's first member.
    public var bundleIdentifier: String { bundleIdentifiers[0] }

    /// Two or more apps means "cycle between apps" instead of "cycle one app's windows".
    public var isGroup: Bool { bundleIdentifiers.count > 1 }

    // MARK: - Codable

    // Canonical on-disk shape is `bundleIdentifiers: [String]`. Legacy files wrote a single
    // `bundleIdentifier: String`; we still decode those, but always re-encode the array shape.
    private enum CodingKeys: String, CodingKey {
        case keyCode, modifiers, bundleIdentifiers, bundleIdentifier
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        keyCode = try c.decode(Int.self, forKey: .keyCode)
        modifiers = try c.decode(UInt32.self, forKey: .modifiers)
        if let ids = try c.decodeIfPresent([String].self, forKey: .bundleIdentifiers) {
            guard !ids.isEmpty else {
                throw DecodingError.dataCorruptedError(
                    forKey: .bundleIdentifiers, in: c,
                    debugDescription: "bundleIdentifiers must not be empty")
            }
            bundleIdentifiers = ids
        } else if let legacy = try c.decodeIfPresent(String.self, forKey: .bundleIdentifier) {
            bundleIdentifiers = [legacy]
        } else {
            throw DecodingError.dataCorruptedError(
                forKey: .bundleIdentifiers, in: c,
                debugDescription: "a binding needs bundleIdentifiers (or legacy bundleIdentifier)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(keyCode, forKey: .keyCode)
        try c.encode(modifiers, forKey: .modifiers)
        try c.encode(bundleIdentifiers, forKey: .bundleIdentifiers)
    }
}

/// Which physical key, when held, Cycler turns into Hyper.
///
/// Caps Lock needs an OS-level remap (Cycler maps it to F18 via `hidutil`) because macOS otherwise
/// swallows it as a lock toggle. The physical function keys are already ordinary keys, so Cycler
/// can grab them straight from its event tap with no remap. F18-F20 remain decode-only legacy cases
/// so old config files load safely; they are never presented as choices.
public enum TriggerKey: String, Codable, Equatable, Hashable, Sendable, CaseIterable {
    case capsLock
    case leftControl
    case leftShift
    case leftOption
    case leftCommand
    case rightControl
    case rightShift
    case rightOption
    case rightCommand
    case f1
    case f2
    case f3
    case f4
    case f5
    case f6
    case f7
    case f8
    case f9
    case f10
    case f11
    case f12
    case f18
    case f19
    case f20

    /// Keys that exist on a standard Mac keyboard and are valid user-facing choices.
    public static let pickerCases: [TriggerKey] = [
        .capsLock,
        .leftControl, .leftShift, .leftOption, .leftCommand,
        .rightControl, .rightShift, .rightOption, .rightCommand,
        .f1, .f2, .f3, .f4, .f5, .f6,
        .f7, .f8, .f9, .f10, .f11, .f12,
    ]

    /// Human label for the trigger picker. Pure text (no AppKit), so it stays in CyclerCore.
    public var displayName: String {
        switch self {
        case .capsLock: return "Caps Lock"
        case .leftControl: return "Left Control (⌃)"
        case .leftShift: return "Left Shift (⇧)"
        case .leftOption: return "Left Option (⌥)"
        case .leftCommand: return "Left Command (⌘)"
        case .rightControl: return "Right Control (⌃)"
        case .rightShift: return "Right Shift (⇧)"
        case .rightOption: return "Right Option (⌥)"
        case .rightCommand: return "Right Command (⌘)"
        case .f1: return "F1"
        case .f2: return "F2"
        case .f3: return "F3"
        case .f4: return "F4"
        case .f5: return "F5"
        case .f6: return "F6"
        case .f7: return "F7"
        case .f8: return "F8"
        case .f9: return "F9"
        case .f10: return "F10"
        case .f11: return "F11"
        case .f12: return "F12"
        case .f18: return "F18"
        case .f19: return "F19"
        case .f20: return "F20"
        }
    }

    /// Whether engaging this trigger requires Cycler's `hidutil` remap. Only Caps Lock does; the
    /// function keys are caught directly by the event tap.
    public var needsCapsLockRemap: Bool { self == .capsLock }

    /// Modifier triggers arrive as `flagsChanged` events rather than key-down/key-up events.
    public var isModifier: Bool {
        switch self {
        case .leftControl, .leftShift, .leftOption, .leftCommand,
             .rightControl, .rightShift, .rightOption, .rightCommand:
            return true
        default:
            return false
        }
    }

    /// Side-specific device bit carried by a macOS flags-changed event for this modifier.
    public var deviceModifierRawBit: UInt64? {
        switch self {
        case .leftControl: return 0x0000_0001
        case .leftShift: return 0x0000_0002
        case .rightShift: return 0x0000_0004
        case .leftCommand: return 0x0000_0008
        case .rightCommand: return 0x0000_0010
        case .leftOption: return 0x0000_0020
        case .rightOption: return 0x0000_0040
        case .rightControl: return 0x0000_2000
        default: return nil
        }
    }
}

/// Optional, off-by-default built-in HyperKey. When `enabled`, Cycler itself makes the `triggerKey`
/// behave as Hyper system-wide, so users don't need Raycast/Karabiner. This is pure persisted
/// settings only; the actual key remapping lives in the AppKit target (Sources/cycler), never here.
public struct HyperKeySettings: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var triggerKey: TriggerKey
    /// `true` means Cycler's default Hyper (control+option+shift+command); `false` excludes Shift.
    public var includeShift: Bool

    public init(enabled: Bool = false, triggerKey: TriggerKey = .capsLock, includeShift: Bool = true) {
        self.enabled = enabled
        self.triggerKey = triggerKey
        self.includeShift = includeShift
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, triggerKey, includeShift
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        let decodedTrigger = try container.decodeIfPresent(TriggerKey.self, forKey: .triggerKey) ?? .capsLock
        triggerKey = TriggerKey.pickerCases.contains(decodedTrigger) ? decodedTrigger : .capsLock
        includeShift = try container.decodeIfPresent(Bool.self, forKey: .includeShift) ?? true
    }

    /// The default for a config that has never enabled HyperKey: off, Caps Lock, full Hyper.
    public static let disabled = HyperKeySettings()
}

/// The on-disk config: the user's per-app bindings. Loaded from
/// `~/.config/cycler/bindings.json`. A missing or empty file is valid (no shortcuts bound yet).
public struct CyclerConfig: Codable, Equatable, Sendable {
    public var bindings: [AppBinding]
    public var hyperKey: HyperKeySettings
    public var showMenuBarIcon: Bool

    public init(bindings: [AppBinding] = [],
                hyperKey: HyperKeySettings = .disabled,
                showMenuBarIcon: Bool = true) {
        self.bindings = bindings
        self.hyperKey = hyperKey
        self.showMenuBarIcon = showMenuBarIcon
    }

    // Settings added after the original binding format are optional so existing files keep their
    // established behavior instead of failing to load.
    private enum CodingKeys: String, CodingKey {
        case bindings, hyperKey, showMenuBarIcon
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bindings = try c.decode([AppBinding].self, forKey: .bindings)
        hyperKey = try c.decodeIfPresent(HyperKeySettings.self, forKey: .hyperKey) ?? .disabled
        showMenuBarIcon = try c.decodeIfPresent(Bool.self, forKey: .showMenuBarIcon) ?? true
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(bindings, forKey: .bindings)
        try c.encode(hyperKey, forKey: .hyperKey)
        try c.encode(showMenuBarIcon, forKey: .showMenuBarIcon)
    }

    /// Decode from raw JSON bytes. Throws on malformed JSON (the caller surfaces it and keeps an
    /// empty config rather than clobbering the file — see Sources/cycler/main.swift).
    public static func decode(_ data: Data) throws -> CyclerConfig {
        try JSONDecoder().decode(CyclerConfig.self, from: data)
    }

    /// Encode to pretty, stable JSON for writing back to disk.
    public func encoded() throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(self)
    }

    /// Coalesce repeated shortcut combos into app groups. The first binding for a shortcut keeps
    /// its position and app order; later duplicates append any new apps to that group.
    public func coalescingDuplicateShortcuts() -> CyclerConfig {
        var indexByShortcut: [BindingShortcut: Int] = [:]
        var merged: [AppBinding] = []

        for binding in bindings {
            let shortcut = BindingShortcut(keyCode: binding.keyCode, modifiers: binding.modifiers)
            guard let existingIndex = indexByShortcut[shortcut] else {
                indexByShortcut[shortcut] = merged.count
                merged.append(binding)
                continue
            }

            var existing = merged[existingIndex]
            var seen = Set(existing.bundleIdentifiers)
            for bundleIdentifier in binding.bundleIdentifiers where !seen.contains(bundleIdentifier) {
                existing.bundleIdentifiers.append(bundleIdentifier)
                seen.insert(bundleIdentifier)
            }
            merged[existingIndex] = existing
        }

        return CyclerConfig(bindings: merged, hyperKey: hyperKey, showMenuBarIcon: showMenuBarIcon)
    }
}

private struct BindingShortcut: Hashable {
    var keyCode: Int
    var modifiers: UInt32
}
