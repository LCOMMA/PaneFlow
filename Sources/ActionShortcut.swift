#if !LOCAL_ONLY
import Carbon
import Foundation

/// Only receives notifications for a single system-registered combination.
/// No raw key stream, event tap, fallback monitor, or input monitoring permission.
@MainActor final class ActionShortcut {
  private var registration: EventHotKeyRef?
  private var handler: EventHandlerRef?
  private var selection = 0
  private var perform: (() -> Void)?
  private static let signature: OSType = 0x50464C57
  func stop() {
    if let registration { UnregisterEventHotKey(registration) }
    if let handler { RemoveEventHandler(handler) }
    handler = nil
    registration = nil
    perform = nil
    selection = 0
  }
  @discardableResult
  func configure(_ value: Int, action: @escaping () -> Void) -> Bool {
    if selection == value { return true }
    stop()
    guard value != 0 else { return true }
    let key: UInt32
    let mods: UInt32
    switch value {
    case 1: key = UInt32(kVK_Space); mods = UInt32(controlKey | optionKey)
    case 2: key = UInt32(kVK_ANSI_P); mods = UInt32(controlKey | optionKey)
    case 3: key = UInt32(kVK_ANSI_P); mods = UInt32(cmdKey | controlKey | optionKey)
    default: return false
    }
    var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    let target = GetApplicationEventTarget()
    let result = InstallEventHandler(target, { _, event, context in
      guard let event, let context else { return OSStatus(eventNotHandledErr) }
      var id = EventHotKeyID()
      guard GetEventParameter(event, EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr
      else { return OSStatus(eventNotHandledErr) }
      return MainActor.assumeIsolated {
        let owner = Unmanaged<ActionShortcut>.fromOpaque(context).takeUnretainedValue()
        guard id.signature == ActionShortcut.signature, id.id == UInt32(owner.selection),
          owner.registration != nil else { return OSStatus(eventNotHandledErr) }
        owner.perform?()
        return noErr
      }
    }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
    guard result == noErr else { stop(); return false }
    let id = EventHotKeyID(signature: Self.signature, id: UInt32(value))
    guard RegisterEventHotKey(key, mods, id, target, 0, &registration) == noErr else {
      stop()
      return false
    }
    perform = action
    selection = value
    return true
  }
}
#endif
