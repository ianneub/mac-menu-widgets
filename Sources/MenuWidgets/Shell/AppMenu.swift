import AppKit
import Foundation
import UniformTypeIdentifiers
import WidgetsCore

/// The menu a right-click (or Control-click) on any of the widgets shows:
/// open the config file, open the project's GitHub page, or restart the app.
@MainActor
final class AppMenu: NSObject {
  static let shared = AppMenu()

  static let repoURL = URL(string: "https://github.com/ianneub/mac-menu-widgets")!
  private static let label = Bundle.main.bundleIdentifier ?? "com.ianneub.menu-widgets"
  /// The status item the menu is showing for, and what to do when it closes.
  private weak var shownFor: NSStatusItem?
  private var onClose: (() -> Void)?

  /// Shows the menu under a status item as the item's own menu, so the menu
  /// bar draws and runs it like its other menus (NSMenu.popUp from an app
  /// that isn't frontmost looked and behaved like a context menu in some
  /// other window). The item gives the menu back when it closes, or a
  /// left-click would open it instead of the popup; then `onClose` runs.
  func show(for statusItem: NSStatusItem, onClose: @escaping () -> Void) {
    let menu = NSMenu()
    menu.delegate = self
    menu.autoenablesItems = false
    menu.addItem(item("Open Config File", #selector(openConfig)))
    menu.addItem(item("Open GitHub Page", #selector(openRepo)))
    menu.addItem(.separator())
    menu.addItem(item("Restart MenuWidgets", #selector(restart)))
    shownFor = statusItem
    self.onClose = onClose
    statusItem.menu = menu
    statusItem.button?.performClick(nil)
  }

  private func item(_ title: String, _ action: Selector) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
    item.target = self
    return item
  }

  /// Opens config.json in the app macOS opens .json files with, or in the
  /// default text editor if there's none. A missing file is written first,
  /// with the defaults, so there's something to edit.
  @objc private func openConfig() {
    let file = WidgetsConfig.fileURL
    if !FileManager.default.fileExists(atPath: file.path) {
      do {
        try ConfigStore.shared.config.save()
      } catch {
        NSLog("menu: couldn't write \(file.path): \(error)")
      }
    }
    let workspace = NSWorkspace.shared
    guard let app = workspace.urlForApplication(toOpen: file) ?? workspace.urlForApplication(toOpen: .plainText) else {
      NSLog("menu: no app opens \(file.path)")
      return
    }
    workspace.open([file], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) { _, error in
      if let error { NSLog("menu: couldn't open \(file.path): \(error)") }
    }
  }

  @objc private func openRepo() {
    NSWorkspace.shared.open(Self.repoURL)
  }

  /// Under the LaunchAgent, launchd stops the app (SIGTERM, so widgets stop
  /// their child processes) and starts it again. Run by hand, a shell waits
  /// for this process to exit and then starts the same executable again,
  /// with the same arguments and environment.
  @objc private func restart() {
    let underLaunchd = ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] == Self.label
    let process = Process()
    if underLaunchd {
      process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
      process.arguments = ["kickstart", "-k", "gui/\(getuid())/\(Self.label)"]
    } else {
      // The executable's absolute path: argv[0] may be relative to the
      // folder it was started from.
      let exe = Bundle.main.executablePath ?? CommandLine.arguments[0]
      process.executableURL = URL(fileURLWithPath: "/bin/sh")
      process.arguments = ["-c", "while kill -0 \"$0\" 2>/dev/null; do sleep 0.1; done; exec \"$@\"",
                           String(getpid()), exe] + CommandLine.arguments.dropFirst()
    }
    do {
      try process.run()
    } catch {
      NSLog("menu: couldn't restart: \(error)")
      return
    }
    NSLog("menu: restarting")
    if !underLaunchd { NSApp.terminate(nil) }
  }
}

extension AppMenu: NSMenuDelegate {
  nonisolated func menuDidClose(_ menu: NSMenu) {
    MainActor.assumeIsolated {
      guard let item = shownFor, item.menu === menu else { return }
      item.menu = nil
      shownFor = nil
      let done = onClose
      onClose = nil
      done?()
    }
  }
}
