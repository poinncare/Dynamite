//
//  SettingsWindowController.swift
//  Dynamite
//
//  Created by Alexander on 2025-06-14.
//

import AppKit
import Combine
import SwiftUI
import Sparkle

class SettingsWindowController: NSWindowController {
    static let shared = SettingsWindowController()
    private var updaterController: SPUStandardUpdaterController?
    private let navigation = SettingsNavigation()
    private var titleUpdates: AnyCancellable?
    
    private init() {
        super.init(window: nil)

        titleUpdates = Publishers.CombineLatest(navigation.$page, LanguageManager.shared.$revision)
            .sink { [weak self] page, _ in
                self?.window?.title = L(page.rawValue)
            }
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    func setUpdaterController(_ controller: SPUStandardUpdaterController) {
        guard updaterController !== controller else { return }
        updaterController = controller
        if let window {
            setupContent(in: window)
        }
    }
    
    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 700, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        window.title = L(navigation.page.rawValue)
        window.titlebarAppearsTransparent = false
        window.titleVisibility = .visible
        window.toolbarStyle = .unified
        window.isMovableByWindowBackground = true
        
        // Make it behave like a regular app window with proper Spaces support
        window.collectionBehavior = [.managed, .participatesInCycle, .fullScreenAuxiliary]
        
        // Ensure proper window behavior
        window.hidesOnDeactivate = false
        window.isExcludedFromWindowsMenu = false
        
        // Configure window to be a standard document-style window
        window.isReleasedWhenClosed = false
        window.identifier = NSUserInterfaceItemIdentifier("DynamiteSettingsWindow")
        window.contentMinSize = NSSize(width: 700, height: 490)
        
        setupContent(in: window)
        window.delegate = self
        return window
    }

    private func setupContent(in window: NSWindow) {
        let settingsView = SettingsView(navigation: navigation, updaterController: updaterController)
        window.contentView = NSHostingView(rootView: settingsView)
    }
    
    func showWindow() {
        if window == nil {
            window = makeWindow()
        }
        NSApp.setActivationPolicy(.regular)
        if window?.isMiniaturized == true {
            window?.deminiaturize(nil)
        } else if window?.isVisible == false {
            window?.center()
        }
        super.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func showUsageSettings() {
        navigation.page = .usage
        showWindow()
    }
}

extension SettingsWindowController: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}
