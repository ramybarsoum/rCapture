import AppKit
import Carbon
import SwiftUI

/// Customizable global keyboard shortcut backed by Carbon RegisterEventHotKey
/// (requires no Accessibility permission).
struct CustomShortcut: Equatable, Codable, Sendable {
    var keyCode: Int
    var carbonModifiers: UInt32
    var keyDisplay: String

    static let defaultToggleShelf = CustomShortcut(
        keyCode: kVK_ANSI_T,
        carbonModifiers: UInt32(controlKey | optionKey),
        keyDisplay: "T"
    )

    static let defaultSearchShelf = CustomShortcut(
        keyCode: kVK_ANSI_F,
        carbonModifiers: UInt32(controlKey | optionKey),
        keyDisplay: "F"
    )

    static var toggleShelf: CustomShortcut? {
        get { load(forKey: "shelfToggleShortcut", defaultValue: defaultToggleShelf) }
        set { save(newValue, forKey: "shelfToggleShortcut") }
    }

    static var searchShelf: CustomShortcut? {
        get { load(forKey: "shelfSearchShortcut", defaultValue: defaultSearchShelf) }
        set { save(newValue, forKey: "shelfSearchShortcut") }
    }

    /// Layout-aware Command-Z for Undo while hovering the shelf.
    static var putBackUndo: CustomShortcut {
        CustomShortcut(
            keyCode: keyCode(typing: "z") ?? kVK_ANSI_Z,
            carbonModifiers: UInt32(cmdKey),
            keyDisplay: "Z"
        )
    }

    var label: String {
        var out = ""
        if (carbonModifiers & UInt32(controlKey)) != 0 { out += "⌃" }
        if (carbonModifiers & UInt32(optionKey)) != 0 { out += "⌥" }
        if (carbonModifiers & UInt32(shiftKey)) != 0 { out += "⇧" }
        if (carbonModifiers & UInt32(cmdKey)) != 0 { out += "⌘" }
        out += keyDisplay.uppercased()
        return out
    }

    var modifierFlags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if (carbonModifiers & UInt32(controlKey)) != 0 { flags.insert(.control) }
        if (carbonModifiers & UInt32(optionKey)) != 0 { flags.insert(.option) }
        if (carbonModifiers & UInt32(shiftKey)) != 0 { flags.insert(.shift) }
        if (carbonModifiers & UInt32(cmdKey)) != 0 { flags.insert(.command) }
        return flags
    }

    static func carbonFlags(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var out: UInt32 = 0
        if flags.contains(.control) { out |= UInt32(controlKey) }
        if flags.contains(.option) { out |= UInt32(optionKey) }
        if flags.contains(.shift) { out |= UInt32(shiftKey) }
        if flags.contains(.command) { out |= UInt32(cmdKey) }
        return out
    }

    static func keyCode(typing letter: String) -> Int? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let data = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let layout = Unmanaged<CFData>.fromOpaque(data).takeUnretainedValue() as Data
        return layout.withUnsafeBytes { bytes -> Int? in
            guard let keys = bytes.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return nil }
            let command = UInt32((cmdKey >> 8) & 0xFF)
            for code in 0..<128 {
                var dead: UInt32 = 0
                var chars = [UniChar](repeating: 0, count: 4)
                var length = 0
                let status = UCKeyTranslate(
                    keys, UInt16(code), UInt16(kUCKeyActionDown), command,
                    UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit),
                    &dead, chars.count, &length, &chars
                )
                if status == noErr, String(utf16CodeUnits: chars, count: length).lowercased() == letter {
                    return code
                }
            }
            return nil
        }
    }

    private static let clearedSentinel = "NONE"

    private static func load(forKey key: String, defaultValue: CustomShortcut) -> CustomShortcut? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return defaultValue }
        if String(data: data, encoding: .utf8) == clearedSentinel { return nil }
        return (try? JSONDecoder().decode(CustomShortcut.self, from: data)) ?? defaultValue
    }

    private static func save(_ value: CustomShortcut?, forKey key: String) {
        if let value, let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: key)
        } else {
            UserDefaults.standard.set(Data(clearedSentinel.utf8), forKey: key)
        }
    }
}

/// Lifetime-managed Carbon hotkey registration.
@MainActor
final class ShelfHotKey {
    nonisolated(unsafe) private var ref: EventHotKeyRef?
    private let id: UInt32

    private static var actions: [UInt32: () -> Void] = [:]
    private static var nextID: UInt32 = 100
    private static var handlerInstalled = false
    private static let signature: OSType = 0x5243_4150 // "RCAP"

    init?(_ shortcut: CustomShortcut, action: @escaping () -> Void) {
        if !Self.handlerInstalled {
            var spec = EventTypeSpec(
                eventClass: OSType(kEventClassKeyboard),
                eventKind: UInt32(kEventHotKeyPressed)
            )
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                guard let event else { return OSStatus(eventNotHandledErr) }
                var pressed = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &pressed
                )
                guard status == noErr, pressed.signature == 0x5243_4150 else {
                    return OSStatus(eventNotHandledErr)
                }
                let pressedID = pressed.id
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { ShelfHotKey.actions[pressedID]?() }
                }
                return noErr
            }, 1, &spec, nil, nil)
            Self.handlerInstalled = true
        }

        id = Self.nextID
        Self.nextID += 1
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
        let status = RegisterEventHotKey(
            UInt32(shortcut.keyCode),
            shortcut.carbonModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        guard status == noErr, ref != nil else { return nil }
        Self.actions[id] = action
    }

    func unregister() {
        if let ref {
            UnregisterEventHotKey(ref)
            self.ref = nil
        }
        Self.actions[id] = nil
    }

    deinit {
        if let ref { UnregisterEventHotKey(ref) }
    }
}

/// Interactive SwiftUI shortcut recorder for Settings.
struct ShortcutRecorderButton: View {
    @Binding var shortcut: CustomShortcut?
    var onChanged: () -> Void
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 6) {
            Button {
                if recording { stopRecording() } else { startRecording() }
            } label: {
                Text(recording ? "Press shortcut…" : (shortcut?.label ?? "Not Set"))
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .frame(minWidth: 96)
            }
            .buttonStyle(.bordered)
            .tint(recording ? .accentColor : nil)

            if shortcut != nil {
                Button {
                    stopRecording()
                    shortcut = nil
                    onChanged()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear shortcut")
            }
        }
        .onDisappear { stopRecording() }
    }

    private func startRecording() {
        stopRecording()
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == UInt16(kVK_Escape) {
                stopRecording()
                return nil
            }
            let flags = event.modifierFlags.intersection([.control, .option, .shift, .command])
            let carbon = CustomShortcut.carbonFlags(from: flags)
            guard carbon != 0 else { return nil }
            let chars = (event.charactersIgnoringModifiers ?? "").uppercased()
            let display = chars.isEmpty ? "#\(event.keyCode)" : chars
            shortcut = CustomShortcut(keyCode: Int(event.keyCode), carbonModifiers: carbon, keyDisplay: display)
            stopRecording()
            onChanged()
            return nil
        }
    }

    private func stopRecording() {
        recording = false
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }
}
