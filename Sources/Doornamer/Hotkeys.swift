import AppKit
import Carbon
import SwiftUI

final class Hotkeys {
    var fire: ((String) -> Void)?
    private var handler: EventHandlerRef?
    private var registrations: [EventHotKeyRef] = []
    private var actions: [UInt32: String] = [:]
    private let signature: UInt32 = 0x444E4D52

    init() {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let context, let event else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                          EventParamType(typeEventHotKeyID), nil, MemoryLayout.size(ofValue: id), nil, &id)
            let me = Unmanaged<Hotkeys>.fromOpaque(context).takeUnretainedValue()
            guard status == noErr, id.signature == me.signature, let action = me.actions[id.id] else {
                return OSStatus(eventNotHandledErr)
            }
            me.fire?(action)
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }
    func install(_ bindings: [String: KeyBinding]) -> [String] {
        for ref in registrations { UnregisterEventHotKey(ref) }
        registrations.removeAll(); actions.removeAll()
        var rejected: [String] = []
        for (i, pair) in bindings.sorted(by: { $0.key < $1.key }).enumerated() {
            let id = EventHotKeyID(signature: signature, id: UInt32(i + 1))
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(pair.value.code, pair.value.modifiers, id,
                                             GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref {
                registrations.append(ref); actions[id.id] = pair.key
            } else { rejected.append(pair.value.label) }
        }
        return rejected
    }
    deinit {
        for ref in registrations { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
    }
}

struct ShortcutRecorder: NSViewRepresentable {
    let binding: KeyBinding?
    let update: (KeyBinding?) -> Void
    func makeNSView(context: Context) -> CaptureButton {
        let button = CaptureButton(title: "", target: nil, action: nil)
        button.bezelStyle = .rounded
        button.target = button; button.action = #selector(CaptureButton.beginCapture)
        return button
    }
    func updateNSView(_ button: CaptureButton, context: Context) {
        button.saved = binding?.label ?? "录制快捷键"
        if !button.capturing { button.title = button.saved }
        button.update = update
    }

    final class CaptureButton: NSButton {
        var capturing = false
        var saved = ""
        var update: ((KeyBinding?) -> Void)?
        override var acceptsFirstResponder: Bool { true }
        @objc func beginCapture() {
            capturing = true; title = "按下组合键…"; window?.makeFirstResponder(self)
        }
        override func resignFirstResponder() -> Bool {
            capturing = false; title = saved; return super.resignFirstResponder()
        }
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if capturing && event.type == .keyDown { keyDown(with: event); return true }
            return super.performKeyEquivalent(with: event)
        }
        override func keyDown(with event: NSEvent) {
            guard capturing else { super.keyDown(with: event); return }
            if event.keyCode == 53 { capturing = false; title = saved; return }
            if [51, 117].contains(event.keyCode) { capturing = false; update?(nil); return }
            let flags = event.modifierFlags
            guard !flags.intersection([.command, .control, .option]).isEmpty else { NSSound.beep(); return }
            var mask: UInt32 = 0, label = ""
            for (flag, bit, glyph) in [(NSEvent.ModifierFlags.control, controlKey, "⌃"), (.option, optionKey, "⌥"),
                                       (.shift, shiftKey, "⇧"), (.command, cmdKey, "⌘")] where flags.contains(flag) {
                mask |= UInt32(bit); label += glyph
            }
            let keys: [UInt16: String] = [49: "空格", 36: "↩", 123: "←", 124: "→", 125: "↓", 126: "↑"]
            label += keys[event.keyCode] ?? event.charactersIgnoringModifiers?.uppercased() ?? "#\(event.keyCode)"
            capturing = false
            update?(.init(code: UInt32(event.keyCode), modifiers: mask, label: label))
        }
    }
}
