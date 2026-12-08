#if os(macOS)
import AppKit
import Carbon
import Combine
import SwiftUI

@MainActor
final class QuickEntryController: NSObject, ObservableObject, NSWindowDelegate {
    @Published private(set) var isGlobalShortcutAvailable = false

    private weak var store: AppStore?
    private var didRegisterShortcut = false
    private var shortcut: QuickEntryShortcut?
    private var demoObservation: AnyCancellable?
    private var panel: NSPanel?

    func start(store: AppStore) {
        if self.store !== store {
            panel?.close()
            self.store = store
            demoObservation = store.$isDemo.dropFirst().sink { [weak self] _ in
                self?.panel?.close()
            }
        }

        guard !didRegisterShortcut else { return }
        didRegisterShortcut = true
        shortcut = QuickEntryShortcut { [weak self] in
            guard let self, let store = self.store else { return }
            self.show(store: store)
        }
        isGlobalShortcutAvailable = shortcut != nil
    }

    func show(store: AppStore) {
        start(store: store)

        if let panel {
            raise(panel)
            return
        }

        let panel = QuickEntryPanel(
            contentRect: NSRect(x: 0, y: 0, width: 562, height: 140),
            styleMask: [.titled, .closable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.title = "Быстрая операция"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.collectionBehavior = [.moveToActiveSpace, .canJoinAllApplications]
        panel.delegate = self
        self.panel = panel

        let view = QuickEntryView(store: store, onClose: { [weak panel] in panel?.close() })
        display(view, in: panel)
        raise(panel)
    }

    func windowWillClose(_ notification: Notification) {
        guard let closingPanel = notification.object as? NSPanel, panel === closingPanel else { return }
        self.panel = nil
    }

    private func display(_ view: QuickEntryView, in panel: NSPanel) {
        let host = QuickEntryHostingController(rootView: AnyView(view))
        host.sizingOptions = [.preferredContentSize]
        host.contentSizeDidChange = { [weak self, weak host, weak panel] in
            DispatchQueue.main.async {
                guard let self, let host, let panel, self.panel === panel,
                      panel.contentViewController === host else { return }
                self.resize(panel, to: host.preferredContentSize, initial: false)
            }
        }
        panel.contentViewController = host
        host.view.layoutSubtreeIfNeeded()
        let ideal = host.preferredContentSize
        let size = ideal.width > 0 && ideal.height > 0 ? ideal : host.view.fittingSize
        resize(panel, to: size, initial: true)
    }

    private func resize(_ panel: NSPanel, to contentSize: NSSize, initial: Bool) {
        guard contentSize.width.isFinite, contentSize.height.isFinite,
              contentSize.width > 0, contentSize.height > 0 else { return }
        let pointer = NSEvent.mouseLocation
        let pointerScreen = NSScreen.screens.first { $0.frame.contains(pointer) }
        guard let screen = (initial ? pointerScreen : panel.screen) ?? NSScreen.main else {
            panel.setContentSize(contentSize)
            panel.center()
            return
        }

        let area = screen.visibleFrame.insetBy(dx: 12, dy: 12)
        let idealFrame = panel.frameRect(forContentRect: NSRect(origin: .zero, size: contentSize))
        let width = min(area.width, idealFrame.width.rounded(.up))
        let height = min(area.height, idealFrame.height.rounded(.up))
        let center = initial ? area.midX : panel.frame.midX
        let top = initial ? area.maxY - area.height * 0.21 : panel.frame.maxY
        let origin = NSPoint(
            x: min(max(center - width / 2, area.minX), area.maxX - width),
            y: min(max(top - height, area.minY), area.maxY - height)
        )
        let frame = NSRect(origin: origin, size: NSSize(width: width, height: height))
        if panel.frame != frame {
            panel.setFrame(frame, display: panel.isVisible)
        }
    }

    private func raise(_ panel: NSPanel) {
        // The panel borrows keyboard focus without becoming the frontmost application.
        panel.orderFrontRegardless()
        panel.makeKey()
    }
}
@MainActor
private final class QuickEntryPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.isARepeat,
           event.keyCode == kVK_Return || event.keyCode == kVK_ANSI_KeypadEnter {
            return
        }
        super.sendEvent(event)
    }
}

@MainActor
private final class QuickEntryHostingController: NSHostingController<AnyView> {
    var contentSizeDidChange: (() -> Void)?

    override var preferredContentSize: NSSize {
        didSet {
            if oldValue != preferredContentSize {
                contentSizeDidChange?()
            }
        }
    }
}

private final class QuickEntryShortcut {
    private static let signature: OSType = 0x466E5151
    private static let identifier: UInt32 = 1

    private let action: Action
    private let handler: EventHandlerRef
    private let key: EventHotKeyRef

    @MainActor
    init?(onPress: @escaping @MainActor () -> Void) {
        let action = Action(onPress: onPress)
        let target = GetApplicationEventTarget()
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        var installed: EventHandlerRef?
        let handlerStatus = InstallEventHandler(
            target, Self.handle, 1, &type, Unmanaged.passUnretained(action).toOpaque(), &installed
        )
        guard handlerStatus == noErr, let installed else {
            NSLog("Финансы: не удалось подключить обработчик горячей клавиши (OSStatus %d).", handlerStatus)
            return nil
        }

        var registered: EventHotKeyRef?
        let keyStatus = RegisterEventHotKey(
            UInt32(kVK_Space),
            UInt32(controlKey | shiftKey),
            EventHotKeyID(signature: Self.signature, id: Self.identifier),
            target,
            UInt32(kEventHotKeyNoOptions),
            &registered
        )
        guard keyStatus == noErr, let registered else {
            RemoveEventHandler(installed)
            NSLog("Финансы: глобальная клавиша недоступна (OSStatus %d).", keyStatus)
            return nil
        }
        self.action = action
        handler = installed
        key = registered
    }

    deinit {
        UnregisterEventHotKey(key)
        RemoveEventHandler(handler)
    }

    private static let handle: EventHandlerUPP = { _, event, userData in
        guard let event, let userData else { return OSStatus(eventNotHandledErr) }
        var keyID = EventHotKeyID()
        let status = GetEventParameter(
            event,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &keyID
        )
        guard status == noErr, keyID.signature == signature, keyID.id == identifier else {
            return OSStatus(eventNotHandledErr)
        }
        let action = Unmanaged<Action>.fromOpaque(userData).takeUnretainedValue()
        Task { @MainActor in action.onPress() }
        return noErr
    }

    @MainActor
    private final class Action {
        let onPress: @MainActor () -> Void

        init(onPress: @escaping @MainActor () -> Void) {
            self.onPress = onPress
        }
    }
}
#endif
