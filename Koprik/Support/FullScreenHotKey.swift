import AppKit
import Carbon.HIToolbox
import KoprikKit

/// Control-Command-F, macOS's own full-screen shortcut, for Windows games.
///
/// Wine disables full screen for windows that cannot be resized, so a game
/// that dropped to a framed window had no way back (B39 in docs/SINOV.md).
/// The shortcut is held only while a Windows program is frontmost, so every
/// other app keeps its own Control-Command-F.
@MainActor
final class FullScreenHotKey {
    static let shared = FullScreenHotKey()

    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var action: ((pid_t) -> Void)?
    private var observer: NSObjectProtocol?

    /// Starts watching which app is frontmost; `action` gets the frontmost Windows process.
    func start(action: @escaping (pid_t) -> Void) {
        guard self.action == nil else { return }
        self.action = action
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            Task { @MainActor in FullScreenHotKey.shared.fire() }
            return noErr
        }, 1, &pressed, nil, &handler)
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { notification in
            let windows = Self.isWindowsProgram(notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
            MainActor.assumeIsolated { FullScreenHotKey.shared.hold(windows) }
        }
        hold(Self.isWindowsProgram(NSWorkspace.shared.frontmostApplication))
    }

    /// Whether the app is a Windows program. Those of an isolated bottle run
    /// in a sandbox and report no bundle identifier, so the path of the Game
    /// Mode bundle's loader decides as well.
    nonisolated static func isWindowsProgram(_ app: NSRunningApplication?) -> Bool {
        guard let app else { return false }
        return app.bundleIdentifier == GameBundle.identifier
            || app.executableURL?.path.contains("/\(GameBundle.name)/Contents/MacOS/") == true
    }

    private func hold(_ wanted: Bool) {
        if wanted, hotKey == nil {
            let id = EventHotKeyID(signature: OSType(0x4B4F_5052), id: 1) // "KOPR"
            RegisterEventHotKey(UInt32(kVK_ANSI_F), UInt32(cmdKey | controlKey), id, GetApplicationEventTarget(), 0, &hotKey)
        } else if !wanted, let hotKey {
            UnregisterEventHotKey(hotKey)
            self.hotKey = nil
        }
    }

    private func fire() {
        guard let app = NSWorkspace.shared.frontmostApplication, Self.isWindowsProgram(app) else { return }
        action?(app.processIdentifier)
    }
}
