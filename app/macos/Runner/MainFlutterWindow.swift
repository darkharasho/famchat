import Cocoa
import FlutterMacOS

/// The window's content: a desktop blur under the Flutter view, which paints clear where it wants
/// the blur to show through (the chat list's sidebar, at the alpha lib/screens/chats/chats_shell.dart
/// picks for a translucent window). AppKit can only blur behind a view, not behind arbitrary
/// rectangles as KDE does, so the blur covers the whole window and the opaque panes cover it back.
private class BlurContainerViewController: NSViewController {
  let flutterViewController: FlutterViewController

  init(flutterViewController: FlutterViewController) {
    self.flutterViewController = flutterViewController
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) {
    fatalError("MainFlutterWindow builds this itself")
  }

  override func loadView() {
    let blur = NSVisualEffectView()
    blur.autoresizingMask = [.width, .height]
    // Behind the window, so it blurs the desktop and not the app. Always on, not only while the
    // window is key: the sidebar would otherwise go flat whenever focus left. With "Reduce
    // transparency" on, AppKit draws the material as a solid colour by itself.
    blur.blendingMode = .behindWindow
    blur.state = .active
    blur.material = .sidebar
    view = blur
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    addChild(flutterViewController)
    flutterViewController.view.frame = view.bounds
    flutterViewController.view.autoresizingMask = [.width, .height]
    view.addSubview(flutterViewController.view)
  }
}

class MainFlutterWindow: NSWindow, NSWindowDelegate {
  // famchat/window: the in-app title bar's requests (lib/window/window_controls.dart).
  private var windowChannel: FlutterMethodChannel?
  // "Keep running in the menu bar": closing hides the window (setCloseToTray from Dart).
  private var closeToTray = false
  private var hiddenToTray = false
  // The menu bar item while the setting is on: the glyph, and the unread count as its title.
  private var statusItem: NSStatusItem?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = BlurContainerViewController(flutterViewController: flutterViewController)
    self.setFrame(windowFrame, display: true)

    // See-through, so the blur under the Flutter view shows wherever the app leaves its background
    // unpainted. Only the sidebar does; every other pane paints an opaque colour over it.
    flutterViewController.backgroundColor = .clear
    self.isOpaque = false
    self.backgroundColor = .clear

    // The traffic lights stay; the title and the title bar's own background go, and the app runs
    // up underneath them. The app keeps a blank band there (lib/window/title_bar.dart).
    self.titleVisibility = .hidden
    self.titlebarAppearsTransparent = true
    self.styleMask.insert(.fullSizeContentView)
    // The smallest window the phone layout still fits in.
    self.contentMinSize = NSSize(width: 380, height: 500)

    // Open where and at the size it was last time: AppKit saves the frame to the user defaults as
    // the window moves and resizes, and the autosave name restores it. After the setFrame above,
    // so the saved frame wins over the nib's; setFrameUsingName makes the restore explicit and
    // keeps the default frame when nothing is saved yet. AppKit keeps the frame on screen.
    let autosaveName = "FamChatMainWindow"
    self.setFrameUsingName(autosaveName)
    self.setFrameAutosaveName(autosaveName)

    let channel = FlutterMethodChannel(
      name: "famchat/window", binaryMessenger: flutterViewController.engine.binaryMessenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }
      switch call.method {
      case "state":
        result(self.windowState())
        return
      case "startDrag":
        if let event = NSApp.currentEvent,
          event.type == .leftMouseDown || event.type == .leftMouseDragged
        {
          self.performDrag(with: event)
        }
      case "toggleMaximize":
        // What "double-click a window's title bar to" says in System Settings.
        switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
        case "Minimize": self.miniaturize(nil)
        case "None": break
        default: self.zoom(nil)
        }
      case "minimize":
        self.miniaturize(nil)
      case "hide":
        self.hideToMenuBar()
      case "show":
        self.showAndFocus()
      case "quit":
        NSApp.terminate(nil)
      case "setCloseToTray":
        self.closeToTray = (call.arguments as? Bool) ?? false
        (NSApp.delegate as? AppDelegate)?.keepRunning = self.closeToTray
      case "setTray":
        self.setTray(call.arguments as? [String: Any] ?? [:])
      case "setBadge":
        // The Dock badge comes from app_badge_plus.
        break
      case "startResize", "showMenu":
        break
      case "setBlur":
        // The blur is the whole window's (BlurContainerViewController), not per-rectangle.
        break
      default:
        result(FlutterMethodNotImplemented)
        return
      }
      result(nil)
    }
    windowChannel = channel
    for name in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
      NotificationCenter.default.addObserver(forName: name, object: self, queue: .main) {
        [weak self] _ in
        guard let self = self else { return }
        self.windowChannel?.invokeMethod("stateChanged", arguments: self.windowState())
      }
    }

    // Closing asks windowShouldClose first, so "Keep running in the menu bar" can hide instead.
    self.delegate = self

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }

  private func windowState() -> [String: Bool] {
    return [
      "maximized": isZoomed, "fullScreen": styleMask.contains(.fullScreen),
      // The menu bar is always there.
      "trayAvailable": true, "hidden": hiddenToTray,
      // The window is see-through over a blur, so the sidebar draws translucent. AppKit rounds the
      // window's own corners, so the app leaves its (cornerRadius) square.
      "translucent": true,
    ]
  }

  private func sendState() {
    windowChannel?.invokeMethod("stateChanged", arguments: windowState())
  }

  // The red button and Cmd+W: hide while the setting is on; otherwise close, which quits.
  func windowShouldClose(_ sender: NSWindow) -> Bool {
    if closeToTray && statusItem != nil {
      hideToMenuBar()
      return false
    }
    return true
  }

  private func hideToMenuBar() {
    // Never hide without the menu bar item (or the Dock icon) to come back through.
    guard statusItem != nil else {
      NSApp.terminate(nil)
      return
    }
    if styleMask.contains(.fullScreen) {
      toggleFullScreen(nil)
    }
    orderOut(nil)
    hiddenToTray = true
    sendState()
  }

  func showAndFocus() {
    if isMiniaturized {
      deminiaturize(nil)
    }
    makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    if hiddenToTray {
      hiddenToTray = false
      sendState()
    }
  }

  // {visible, tooltip, title, icon (template PNG, 18 pt at 2x)} from lib/window/desktop_badges.dart.
  private func setTray(_ args: [String: Any]) {
    guard args["visible"] as? Bool == true else {
      if let item = statusItem {
        NSStatusBar.system.removeStatusItem(item)
        statusItem = nil
      }
      if hiddenToTray {
        showAndFocus()
      }
      return
    }
    let item = statusItem ?? makeStatusItem()
    statusItem = item
    guard let button = item.button else { return }
    if let png = args["icon"] as? FlutterStandardTypedData, let image = NSImage(data: png.data) {
      image.size = NSSize(width: 18, height: 18)
      image.isTemplate = true
      button.image = image
    }
    let title = args["title"] as? String ?? ""
    button.title = title
    button.imagePosition = title.isEmpty ? .imageOnly : .imageLeft
    button.toolTip = args["tooltip"] as? String
  }

  private func makeStatusItem() -> NSStatusItem {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let menu = NSMenu()
    let open = NSMenuItem(title: "Open FamChat", action: #selector(openFromMenu), keyEquivalent: "")
    open.target = self
    menu.addItem(open)
    menu.addItem(NSMenuItem.separator())
    let quit = NSMenuItem(title: "Quit FamChat", action: #selector(quitFromMenu), keyEquivalent: "q")
    quit.target = self
    menu.addItem(quit)
    item.menu = menu
    item.button?.setAccessibilityLabel("FamChat")
    return item
  }

  @objc private func openFromMenu() {
    showAndFocus()
  }

  @objc private func quitFromMenu() {
    NSApp.terminate(nil)
  }
}
