//
//  SettingsView.swift
//  Dynamite
//
//  Created by Richard Kunkli on 07/08/2024.
//

import Defaults
import EventKit
import KeyboardShortcuts
import LaunchAtLogin
import Sparkle
import SwiftUI
import SwiftUIIntrospect

enum SettingsFont {
    static let rowSize = NSFont.systemFontSize
    static let row = Font.body
    static let header = Font.system(size: 14, weight: .semibold)
    static let value = Font.body
}

enum SettingsPage: String, CaseIterable {
    case general = "General"
    case appearance = "Appearance"
    case spaces = "Spaces"
    case widgets = "Widgets"
    case usage = "Usage"
    case about = "About"

    var systemImage: String? {
        switch self {
        case .general: "gearshape"
        case .appearance: "paintbrush"
        case .spaces: "square.stack"
        case .widgets: "rectangle.grid.2x2"
        case .usage: nil
        case .about: "info.circle"
        }
    }
}

final class SettingsNavigation: ObservableObject {
    @Published var page: SettingsPage = .general
}

struct SettingsView: View {
    @ObservedObject private var spaces = SpacesStore.shared
    @ObservedObject var navigation: SettingsNavigation
    @ObservedObject private var language = LanguageManager.shared
    @ObservedObject private var accentColor = AccentColorStore.shared

    let updaterController: SPUStandardUpdaterController?

    var body: some View {
        let _ = accentColor.revision

        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(SettingsPage.allCases, id: \.self) { page in
                    let selected = navigation.page == page
                    Button {
                        navigation.page = page
                    } label: {
                        VStack(spacing: 3) {
                            Group {
                                if let symbol = page.systemImage {
                                    Image(systemName: symbol).font(.system(size: 18))
                                } else {
                                    SpaceIconView(
                                        icon: spaces.icon(for: .usage),
                                        size: 22,
                                        tint: selected ? Color.effectiveAccent : Color.secondary
                                    )
                                }
                            }
                            .frame(height: page == .usage ? 24 : 21)
                            Text(L(page.rawValue))
                                .font(.system(size: 13, weight: selected ? .medium : .regular))
                                .lineLimit(1)
                                .minimumScaleFactor(0.93)
                        }
                        .foregroundStyle(selected ? Color.effectiveAccent : Color.secondary)
                        .frame(maxWidth: 108)
                        .padding(.vertical, 5)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color.primary.opacity(0.08))
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L(page.rawValue))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("settings-page-" + page.rawValue.lowercased())
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(Color(nsColor: .windowBackgroundColor))

            Divider()

            detail
                .scrollContentBackground(.hidden)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    Color(nsColor: .windowBackgroundColor)
                    Color.primary.opacity(0.035)
                }
        }
        .formStyle(.grouped)
        .frame(minWidth: 700, minHeight: 490)
        .background(Color(nsColor: .windowBackgroundColor))
        .tint(.effectiveAccent)
        .id(language.revision)
    }

    @ViewBuilder
    private var detail: some View {
        switch navigation.page {
        case .general:
            GeneralSettings()
        case .appearance:
            Appearance()
        case .spaces:
            SettingsPageGroup(pages: SpaceSettingsPage.allCases, label: \.rawValue) { page in
                switch page {
                case .order: SpacesSettingsView()
                case .shelf: Shelf()
                case .clipboard: ClipboardSettings()
                }
            }
        case .widgets:
            SettingsPageGroup(pages: WidgetSettingsPage.allCases, label: \.rawValue) { page in
                switch page {
                case .media: Media()
                case .calendar: CalendarSettings()
                case .hud: HUD()
                case .battery: Charge()
                }
            }
        case .usage:
            UsageSettingsView()
        case .about:
            if let updaterController {
                About(updaterController: updaterController)
            }
        }
    }
}

private enum SpaceSettingsPage: String, CaseIterable {
    case order = "Tab order"
    case shelf = "Shelf"
    case clipboard = "Clipboard"
}

private enum WidgetSettingsPage: String, CaseIterable {
    case media = "Media"
    case calendar = "Calendar"
    case hud = "HUDs"
    case battery = "Battery"
}

private struct SettingsPageGroup<Page: Hashable, Detail: View>: View {
    let pages: [Page]
    let label: KeyPath<Page, String>
    @ViewBuilder let detail: (Page) -> Detail
    @State private var selection: Page?

    var body: some View {
        if let first = pages.first {
            VStack(spacing: 0) {
                Picker(L("Settings section"), selection: Binding(
                    get: { selection ?? first },
                    set: { selection = $0 }
                )) {
                    ForEach(pages, id: \.self) { page in
                        Text(L(page[keyPath: label])).tag(page)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                Divider()
                detail(selection ?? first)
            }
        }
    }
}

struct GeneralSettings: View {
    @State private var screens: [(uuid: String, name: String)] = NSScreen.screens.compactMap { screen in
        guard let uuid = screen.displayUUID else { return nil }
        return (uuid, screen.localizedName)
    }
    @ObservedObject var coordinator = BoringViewCoordinator.shared
    @ObservedObject private var language = LanguageManager.shared
    @Default(.appLanguage) private var appLanguage

    @Default(.showEmojis) var showEmojis
    @Default(.gestureSensitivity) var gestureSensitivity
    @Default(.minimumHoverDuration) var minimumHoverDuration
    @Default(.showOnAllDisplays) var showOnAllDisplays
    @Default(.automaticallySwitchDisplay) var automaticallySwitchDisplay
    @Default(.enableGestures) var enableGestures
    @Default(.openNotchOnHover) var openNotchOnHover
    

    var body: some View {
        Form {
            Section {
                Picker(L("Language"), selection: $appLanguage) {
                    ForEach(AppLanguage.allCases) { lang in
                        Text(lang.displayName).tag(lang)
                    }
                }
                .onChange(of: appLanguage) { _, newValue in
                    LanguageManager.shared.setLanguage(newValue)
                }
            } header: {
                Text(L("Language")).font(SettingsFont.header)
            }

            Section {
                Toggle(isOn: Binding(
                    get: { Defaults[.menubarIcon] },
                    set: { Defaults[.menubarIcon] = $0 }
                )) {
                    Text(L("Show menu bar icon"))
                }
                .tint(.effectiveAccent)
                LaunchAtLogin.Toggle(L("Launch at login"))
                Defaults.Toggle(key: .showOnAllDisplays) {
                    Text(L("Show on all displays"))
                }
                .onChange(of: showOnAllDisplays) {
                    NotificationCenter.default.post(
                        name: Notification.Name.showOnAllDisplaysChanged, object: nil)
                }
                Picker(L("Preferred display"), selection: $coordinator.preferredScreenUUID) {
                    ForEach(screens, id: \.uuid) { screen in
                        Text(screen.name).tag(screen.uuid as String?)
                    }
                }
                .onChange(of: NSScreen.screens) {
                    screens = NSScreen.screens.compactMap { screen in
                        guard let uuid = screen.displayUUID else { return nil }
                        return (uuid, screen.localizedName)
                    }
                }
                .disabled(showOnAllDisplays)
                
                Defaults.Toggle(key: .automaticallySwitchDisplay) {
                    Text(L("Automatically switch displays"))
                }
                    .onChange(of: automaticallySwitchDisplay) {
                        NotificationCenter.default.post(
                            name: Notification.Name.automaticallySwitchDisplayChanged, object: nil)
                    }
                    .disabled(showOnAllDisplays)
            } header: {
                Text(L("System features")).font(SettingsFont.header)
            }


            NotchBehaviour()

            gestureControls()

            ShortcutSettingsSection()
        }
        .accentColor(.effectiveAccent)
        .onChange(of: openNotchOnHover) {
            if !openNotchOnHover {
                enableGestures = true
            }
        }
    }

    @ViewBuilder
    func gestureControls() -> some View {
        Section {
            Defaults.Toggle(key: .enableGestures) {
                Text(L("Enable gestures"))
            }
            .help(L("Two-finger swipe up on notch to close, two-finger swipe down on notch to open when **Open notch on hover** option is disabled"))
            .disabled(!openNotchOnHover)
            if enableGestures {
                Defaults.Toggle(key: .closeGestureEnabled) {
                    Text(L("Close gesture"))
                }
                Slider(value: $gestureSensitivity, in: 100...300, step: 100) {
                    HStack {
                        Text(L("Gesture sensitivity"))
                        Spacer()
                        Text(
                            Defaults[.gestureSensitivity] == 100
                                ? "High" : Defaults[.gestureSensitivity] == 200 ? "Medium" : "Low"
                        )
                        .foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            HStack {
                Text(L("Gesture control")).font(SettingsFont.header)
                customBadge(text: "Beta")
            }
        }
    }

    @ViewBuilder
    func NotchBehaviour() -> some View {
        Section {
            Defaults.Toggle(key: .openNotchOnHover) {
                Text(L("Open notch on hover"))
            }
            Defaults.Toggle(key: .enableHaptics) {
                    Text(L("Enable haptic feedback"))
            }
            Toggle(L("Remember last tab"), isOn: $coordinator.openLastTabByDefault)
            if openNotchOnHover {
                Slider(value: $minimumHoverDuration, in: 0...1, step: 0.1) {
                    HStack {
                        Text(L("Hover delay"))
                        Spacer()
                        Text(String(format: L("%.1fs"), minimumHoverDuration))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text(L("Notch behavior")).font(SettingsFont.header)
        }
    }
}

struct Charge: View {
    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .showBatteryIndicator) {
                    Text(L("Show battery indicator"))
                }
                Defaults.Toggle(key: .showPowerStatusNotifications) {
                    Text(L("Show power status notifications"))
                }
            } header: {
                Text(L("General")).font(SettingsFont.header)
            }
            Section {
                Defaults.Toggle(key: .showBatteryPercentage) {
                    Text(L("Show battery percentage"))
                }
                Defaults.Toggle(key: .showPowerStatusIcons) {
                    Text(L("Show power status icons"))
                }
            } header: {
                Text(L("Battery Information")).font(SettingsFont.header)
            }
        }
        .onAppear {
            Task { @MainActor in
                await XPCHelperClient.shared.isAccessibilityAuthorized()
            }
        }
        .accentColor(.effectiveAccent)
    }
}

//struct Downloads: View {
//    @Default(.selectedDownloadIndicatorStyle) var selectedDownloadIndicatorStyle
//    @Default(.selectedDownloadIconStyle) var selectedDownloadIconStyle
//    var body: some View {
//        Form {
//            warningBadge("We don't support downloads yet", "It will be supported later on.")
//            Section {
//                Defaults.Toggle(key: .enableDownloadListener) {
//                    Text(L("Show download progress"))
//                }
//                    .disabled(true)
//                Defaults.Toggle(key: .enableSafariDownloads) {
//                    Text(L("Enable Safari Downloads"))
//                }
//                    .disabled(!Defaults[.enableDownloadListener])
//                Picker(L("Download indicator style"), selection: $selectedDownloadIndicatorStyle) {
//                    Text(L("Progress bar"))
//                        .tag(DownloadIndicatorStyle.progress)
//                    Text(L("Percentage"))
//                        .tag(DownloadIndicatorStyle.percentage)
//                }
//                Picker(L("Download icon style"), selection: $selectedDownloadIconStyle) {
//                    Text(L("Only app icon"))
//                        .tag(DownloadIconStyle.onlyAppIcon)
//                    Text(L("Only download icon"))
//                        .tag(DownloadIconStyle.onlyIcon)
//                    Text(L("Both"))
//                        .tag(DownloadIconStyle.iconAndAppIcon)
//                }
//
//            } header: {
//                HStack {
//                    Text(L("Download indicators"))
//                    comingSoonTag()
//                }
//            }
//            Section {
//                List {
//                    ForEach([].indices, id: \.self) { index in
//                        Text("\(index)")
//                    }
//                }
//                .frame(minHeight: 96)
//                .overlay {
//                    if true {
//                        Text(L("No excluded apps"))
//                            .foregroundStyle(Color(.secondaryLabelColor))
//                    }
//                }
//                .actionBar(padding: 0) {
//                    Group {
//                        Button {
//                        } label: {
//                            Image(systemName: "plus")
//                                .frame(width: 25, height: 16, alignment: .center)
//                                .contentShape(Rectangle())
//                                .foregroundStyle(.secondary)
//                        }
//
//                        Divider()
//                        Button {
//                        } label: {
//                            Image(systemName: "minus")
//                                .frame(width: 20, height: 16, alignment: .center)
//                                .contentShape(Rectangle())
//                                .foregroundStyle(.secondary)
//                        }
//                    }
//                }
//            } header: {
//                HStack(spacing: 4) {
//                    Text(L("Exclude apps"))
//                    comingSoonTag()
//                }
//            }
//        }
//        .navigationTitle(L("Downloads"))
//    }
//}

struct HUD: View {
    @Default(.inlineHUD) var inlineHUD
    @Default(.enableGradient) var enableGradient
    @Default(.optionKeyAction) var optionKeyAction
    @Default(.hudReplacement) var hudReplacement
    @ObservedObject var coordinator = BoringViewCoordinator.shared
    @State private var accessibilityAuthorized = false
    
    var body: some View {
        Form {
            Section {
                HStack {
                    Text(L("Replace system HUD"))
                    Spacer(minLength: 40)
                    Defaults.Toggle(key: .hudReplacement) {
                        Text(L("Replace system HUD"))
                    }
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .disabled(!accessibilityAuthorized)
                        .help(L("Replaces the standard macOS volume, display brightness, and keyboard brightness HUDs with a custom design."))
                }
                
                if !accessibilityAuthorized {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L("Accessibility access is required to replace the system HUD."))
                            .font(SettingsFont.value)

                        HStack(spacing: 12) {
                            Button(L("Request Accessibility")) {
                                XPCHelperClient.shared.requestAccessibilityAuthorization()
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                    .padding(.top, 6)
                }
            }
            
            Section {
                Picker(L("Option key behaviour"), selection: $optionKeyAction) {
                    ForEach(OptionKeyAction.allCases) { opt in
                        Text(opt.rawValue).tag(opt)
                    }
                }
                
                Picker(L("Progress bar style"), selection: $enableGradient) {
                    Text(L("Hierarchical"))
                        .tag(false)
                    Text(L("Gradient"))
                        .tag(true)
                }
                Defaults.Toggle(key: .systemEventIndicatorShadow) {
                    Text(L("Enable glowing effect"))
                }
                Defaults.Toggle(key: .systemEventIndicatorUseAccent) {
                    Text(L("Tint progress bar with accent color"))
                }
            } header: {
                Text(L("General")).font(SettingsFont.header)
            }
            .disabled(!hudReplacement)
            
            Section {
                Defaults.Toggle(key: .showOpenNotchHUD) {
                    Text(L("Show HUD in open notch"))
                }
                Defaults.Toggle(key: .showOpenNotchHUDPercentage) {
                    Text(L("Show percentage"))
                }
                .disabled(!Defaults[.showOpenNotchHUD])
            } header: {
                HStack {
                    Text(L("Open Notch")).font(SettingsFont.header)
                    customBadge(text: "Beta")
                }
            }
            .disabled(!hudReplacement)
            
            Section {
                Picker(L("HUD style"), selection: $inlineHUD) {
                    Text(L("Default"))
                        .tag(false)
                    Text(L("Inline"))
                        .tag(true)
                }
                .onChange(of: inlineHUD) { _, isInline in
                    if isInline {
                        withAnimation {
                            Defaults[.systemEventIndicatorShadow] = false
                            Defaults[.enableGradient] = false
                        }
                    }
                }
                
                Defaults.Toggle(key: .showClosedNotchHUDPercentage) {
                    Text(L("Show percentage"))
                }
            } header: {
                Text(L("Closed Notch")).font(SettingsFont.header)
            }
            .disabled(!Defaults[.hudReplacement])
        }
        .accentColor(.effectiveAccent)
        .task {
            accessibilityAuthorized = await XPCHelperClient.shared.isAccessibilityAuthorized()
        }
        .onAppear {
            XPCHelperClient.shared.startMonitoringAccessibilityAuthorization()
        }
        .onDisappear {
            XPCHelperClient.shared.stopMonitoringAccessibilityAuthorization()
        }
        .onReceive(NotificationCenter.default.publisher(for: .accessibilityAuthorizationChanged)) { notification in
            if let granted = notification.userInfo?["granted"] as? Bool {
                accessibilityAuthorized = granted
            }
        }
    }
}

struct Media: View {
    @Default(.waitInterval) var waitInterval
    @Default(.mediaController) var mediaController
    @ObservedObject var coordinator = BoringViewCoordinator.shared
    @Default(.hideNotchOption) var hideNotchOption
    @Default(.enableSneakPeek) private var enableSneakPeek
    @Default(.sneakPeekStyles) var sneakPeekStyles


    var body: some View {
        Form {
            Section {
                Picker(L("Music Source"), selection: $mediaController) {
                    ForEach(availableMediaControllers) { controller in
                        Text(controller.rawValue).tag(controller)
                    }
                }
                .onChange(of: mediaController) { _, _ in
                    NotificationCenter.default.post(
                        name: Notification.Name.mediaControllerChanged,
                        object: nil
                    )
                }
                if MusicManager.shared.isNowPlayingDeprecated {
                    Link("YouTube Music · Pear Desktop", destination: URL(string: "https://github.com/pear-devs/pear-desktop")!)
                        .help(L("YouTube Music requires this third-party app to be installed: ") + "Pear Desktop")
                }
            } header: {
                Text(L("Media Source")).font(SettingsFont.header)
            }
            
            Section {
                Toggle(L("Show music live activity"),
                    isOn: $coordinator.musicLiveActivityEnabled.animation()
                )
                Toggle(L("Show sneak peek on playback changes"), isOn: $enableSneakPeek)
                Picker(L("Sneak Peek Style"), selection: $sneakPeekStyles) {
                    ForEach(SneakPeekStyle.allCases) { style in
                        Text(style.rawValue).tag(style)
                    }
                }
                HStack {
                    Stepper(value: $waitInterval, in: 0...10, step: 1) {
                        HStack {
                            Text(L("Media inactivity timeout"))
                            Spacer()
                            Text(String(format: L("%.0f seconds"), Defaults[.waitInterval]))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Picker(
                    selection: $hideNotchOption,
                    label:
                        HStack {
                            Text(L("Full screen behavior"))
                            customBadge(text: "Beta")
                        }
                ) {
                    Text(L("Hide for all apps")).tag(HideNotchOption.always)
                    Text(L("Hide for media app only")).tag(
                        HideNotchOption.nowPlayingOnly)
                    Text(L("Never hide")).tag(HideNotchOption.never)
                }
            } header: {
                Text(L("Media playback live activity")).font(SettingsFont.header)
            }
        }
        .accentColor(.effectiveAccent)
    }

    // Only show controller options that are available on this macOS version
    private var availableMediaControllers: [MediaControllerType] {
        if MusicManager.shared.isNowPlayingDeprecated {
            return MediaControllerType.allCases.filter { $0 != .nowPlaying }
        } else {
            return MediaControllerType.allCases
        }
    }
}

struct CalendarSettings: View {
    @ObservedObject private var calendarManager = CalendarManager.shared
    @Default(.showCalendar) var showCalendar: Bool
    @Default(.hideCompletedReminders) var hideCompletedReminders
    @Default(.hideAllDayEvents) var hideAllDayEvents
    @Default(.autoScrollToNextEvent) var autoScrollToNextEvent

    var body: some View {
        Form {
            Defaults.Toggle(key: .showCalendar) {
                Text(L("Show calendar"))
            }
            Defaults.Toggle(key: .hideCompletedReminders) {
                Text(L("Hide completed reminders"))
            }
            Defaults.Toggle(key: .hideAllDayEvents) {
                Text(L("Hide all-day events"))
            }
            Defaults.Toggle(key: .autoScrollToNextEvent) {
                Text(L("Auto-scroll to next event"))
            }
            Defaults.Toggle(key: .showFullEventTitles) {
                Text(L("Always show full event titles"))
            }
            Section(header: Text(L("Calendars")).font(SettingsFont.header)) {
                if calendarManager.calendarAuthorizationStatus != .fullAccess {
                    Text(L("Calendar access is denied. Please enable it in System Settings."))
                        .foregroundColor(.red)
                        .multilineTextAlignment(.center)
                        .padding()
                    Button(L("Open Calendar Settings")) {
                        if let settingsURL = URL(
                            string:
                                "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars"
                        ) {
                            NSWorkspace.shared.open(settingsURL)
                        }
                    }
                } else {
                    List {
                        ForEach(calendarManager.eventCalendars, id: \.id) { calendar in
                            Toggle(
                                isOn: Binding(
                                    get: { calendarManager.getCalendarSelected(calendar) },
                                    set: { isSelected in
                                        Task {
                                            await calendarManager.setCalendarSelected(
                                                calendar, isSelected: isSelected)
                                        }
                                    }
                                )
                            ) {
                                Text(calendar.title)
                            }
                            .accentColor(lighterColor(from: calendar.color))
                            .disabled(!showCalendar)
                        }
                    }
                }
            }
            Section(header: Text(L("Reminders")).font(SettingsFont.header)) {
                if calendarManager.reminderAuthorizationStatus != .fullAccess {
                    Text(L("Reminder access is denied. Please enable it in System Settings."))
                        .foregroundColor(.red)
                        .multilineTextAlignment(.center)
                        .padding()
                    Button(L("Open Reminder Settings")) {
                        if let settingsURL = URL(
                            string:
                                "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders"
                        ) {
                            NSWorkspace.shared.open(settingsURL)
                        }
                    }
                } else {
                    List {
                        ForEach(calendarManager.reminderLists, id: \.id) { calendar in
                            Toggle(
                                isOn: Binding(
                                    get: { calendarManager.getCalendarSelected(calendar) },
                                    set: { isSelected in
                                        Task {
                                            await calendarManager.setCalendarSelected(
                                                calendar, isSelected: isSelected)
                                        }
                                    }
                                )
                            ) {
                                Text(calendar.title)
                            }
                            .accentColor(lighterColor(from: calendar.color))
                            .disabled(!showCalendar)
                        }
                    }
                }
            }
        }
        .accentColor(.effectiveAccent)
        .onAppear {
            Task {
                await calendarManager.checkCalendarAuthorization()
                await calendarManager.checkReminderAuthorization()
            }
        }
    }
}

func lighterColor(from nsColor: NSColor, amount: CGFloat = 0.14) -> Color {
    let srgb = nsColor.usingColorSpace(.sRGB) ?? nsColor
    var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (0,0,0,0)
    srgb.getRed(&r, green: &g, blue: &b, alpha: &a)

    func lighten(_ c: CGFloat) -> CGFloat {
        let increased = c + (1.0 - c) * amount
        return min(max(increased, 0), 1)
    }

    let nr = lighten(r)
    let ng = lighten(g)
    let nb = lighten(b)

    return Color(red: Double(nr), green: Double(ng), blue: Double(nb), opacity: Double(a))
}

struct About: View {
    @State private var showBuildNumber: Bool = false
    let updaterController: SPUStandardUpdaterController
    @Environment(\.openWindow) var openWindow
    var body: some View {
        VStack {
            Form {
                Section {
                    HStack {
                        Text(L("Release name"))
                        Spacer()
                        Text(Defaults[.releaseName])
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text(L("Version"))
                        Spacer()
                        if showBuildNumber {
                            Text(String(format: L("(%@)"), Bundle.main.buildVersionNumber ?? ""))
                                .foregroundStyle(.secondary)
                        }
                        Text(Bundle.main.releaseVersionNumber ?? "—")
                            .foregroundStyle(.secondary)
                    }
                    .onTapGesture {
                        withAnimation {
                            showBuildNumber.toggle()
                        }
                    }
                } header: {
                    Text(L("Version info")).font(SettingsFont.header)
                }

                UpdaterSettingsView(updater: updaterController.updater)
                CheckForUpdatesView(updater: updaterController.updater)

                HStack(spacing: 30) {
                    Spacer(minLength: 0)
                    Button {
                        if let url = URL(string: "https://github.com/poinncare/Dynamite") {
                            NSWorkspace.shared.open(url)
                        }
                    } label: {
                        VStack(spacing: 5) {
                            Image("Github")
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(width: 18)
                            Text(L("GitHub"))
                        }
                        .contentShape(Rectangle())
                    }
                    Spacer(minLength: 0)
                }
                .buttonStyle(PlainButtonStyle())
            }
        }

    }
}

struct Shelf: View {
    
    @Default(.shelfTapToOpen) var shelfTapToOpen: Bool
    @Default(.quickShareProvider) var quickShareProvider
    @Default(.expandedDragDetection) var expandedDragDetection: Bool
    @StateObject private var quickShareService = QuickShareService.shared

    private var selectedProvider: QuickShareProvider? {
        quickShareService.availableProviders.first(where: { $0.id == quickShareProvider })
    }
    
    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .boringShelf) {
                    Text(L("Enable shelf"))
                }
                Defaults.Toggle(key: .openShelfByDefault) {
                    Text(L("Open shelf by default if items are present"))
                }
                Defaults.Toggle(key: .expandedDragDetection) {
                    Text(L("Expanded drag detection area"))
                }
                .onChange(of: expandedDragDetection) {
                    NotificationCenter.default.post(
                        name: Notification.Name.expandedDragDetectionChanged,
                        object: nil
                    )
                }
                Defaults.Toggle(key: .copyOnDrag) {
                    Text(L("Copy items on drag"))
                }
                Defaults.Toggle(key: .autoRemoveShelfItems) {
                    Text(L("Remove from shelf after dragging"))
                }

            } header: {
                HStack {
                    Text(L("General")).font(SettingsFont.header)
                }
            }
            
            Section {
                Picker(L("Quick Share Service"), selection: $quickShareProvider) {
                    ForEach(quickShareService.availableProviders, id: \.id) { provider in
                        HStack {
                            Group {
                                if let icon = provider.icon {
                                    Image(decorative: icon, scale: 2)
                                        .resizable()
                                        .aspectRatio(contentMode: .fit)
                                } else {
                                    Image(systemName: "square.and.arrow.up")
                                }
                            }
                            .frame(width: 16, height: 16)
                            .foregroundColor(.accentColor)
                            Text(provider.id)
                        }
                        .tag(provider.id)
                    }
                }
                .pickerStyle(.menu)
                
                if let selectedProvider = selectedProvider {
                    HStack {
                        Group {
                            if let icon = selectedProvider.icon {
                                Image(decorative: icon, scale: 2)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                            } else {
                                Image(systemName: "square.and.arrow.up")
                            }
                        }
                        .frame(width: 16, height: 16)
                        .foregroundColor(.accentColor)
                        Text(String(format: L("Currently selected: %@"), selectedProvider.id))
                    }
                    .padding(.vertical, 4)
                }
                // Providers are always enabled; user can pick default service above.
                
            } header: {
                HStack {
                    Text(L("Quick Share")).font(SettingsFont.header)
                        .help(L("Choose which service to use when sharing files from the shelf. Click the shelf button to select files, or drag files onto it to share immediately."))
                }
            }
        }
        .task { await quickShareService.discoverAvailableProviders(refresh: true) }
        .accentColor(.effectiveAccent)
    }
}

//struct Extensions: View {
//    @State private var effectTrigger: Bool = false
//    var body: some View {
//        Form {
//            Section {
//                List {
//                    ForEach(extensionManager.installedExtensions.indices, id: \.self) { index in
//                        let item = extensionManager.installedExtensions[index]
//                        HStack {
//                            AppIcon(for: item.bundleIdentifier)
//                                .resizable()
//                                .frame(width: 24, height: 24)
//                            Text(item.name)
//                            ListItemPopover {
//                                Text(L("Description"))
//                            }
//                            Spacer(minLength: 0)
//                            HStack(spacing: 6) {
//                                Circle()
//                                    .frame(width: 6, height: 6)
//                                    .foregroundColor(
//                                        isExtensionRunning(item.bundleIdentifier)
//                                            ? .green : item.status == .disabled ? .gray : .red
//                                    )
//                                    .conditionalModifier(isExtensionRunning(item.bundleIdentifier))
//                                { view in
//                                    view
//                                        .shadow(color: .green, radius: 3)
//                                }
//                                Text(
//                                    isExtensionRunning(item.bundleIdentifier)
//                                        ? "Running"
//                                        : item.status == .disabled ? "Disabled" : "Stopped"
//                                )
//                                .contentTransition(.numericText())
//                                .foregroundStyle(.secondary)
//                                .font(.footnote)
//                            }
//                            .frame(width: 60, alignment: .leading)
//
//                            Menu(
//                                content: {
//                                    Button(L("Restart")) {
//                                        let ws = NSWorkspace.shared
//
//                                        if let ext = ws.runningApplications.first(where: {
//                                            $0.bundleIdentifier == item.bundleIdentifier
//                                        }) {
//                                            ext.terminate()
//                                        }
//
//                                        if let appURL = ws.urlForApplication(
//                                            withBundleIdentifier: item.bundleIdentifier)
//                                        {
//                                            ws.openApplication(
//                                                at: appURL, configuration: .init(),
//                                                completionHandler: nil)
//                                        }
//                                    }
//                                    .keyboardShortcut("R", modifiers: .command)
//                                    Button(L("Disable")) {
//                                        if let ext = NSWorkspace.shared.runningApplications.first(
//                                            where: { $0.bundleIdentifier == item.bundleIdentifier })
//                                        {
//                                            ext.terminate()
//                                        }
//                                        extensionManager.installedExtensions[index].status =
//                                            .disabled
//                                    }
//                                    .keyboardShortcut("D", modifiers: .command)
//                                    Divider()
//                                    Button(L("Uninstall"), role: .destructive) {
//                                        //
//                                    }
//                                },
//                                label: {
//                                    Image(systemName: "ellipsis.circle")
//                                        .foregroundStyle(.secondary)
//                                }
//                            )
//                            .controlSize(.regular)
//                        }
//                        .buttonStyle(PlainButtonStyle())
//                        .padding(.vertical, 5)
//                    }
//                }
//                .frame(minHeight: 120)
//                .actionBar {
//                    Button {
//                    } label: {
//                        HStack(spacing: 3) {
//                            Image(systemName: "plus")
//                            Text(L("Add manually"))
//                        }
//                        .foregroundStyle(.secondary)
//                    }
//                    .disabled(true)
//                    Spacer()
//                    Button {
//                        withAnimation(.linear(duration: 1)) {
//                            effectTrigger.toggle()
//                        } completion: {
//                            effectTrigger.toggle()
//                        }
//                        extensionManager.checkIfExtensionsAreInstalled()
//                    } label: {
//                        HStack(spacing: 3) {
//                            Image(systemName: "arrow.triangle.2.circlepath")
//                                .rotationEffect(effectTrigger ? .degrees(360) : .zero)
//                        }
//                        .foregroundStyle(.secondary)
//                    }
//                }
//                .controlSize(.small)
//                .buttonStyle(PlainButtonStyle())
//                .overlay {
//                    if extensionManager.installedExtensions.isEmpty {
//                        Text(L("No extension installed"))
//                            .foregroundStyle(Color(.secondaryLabelColor))
//                            .padding(.bottom, 22)
//                    }
//                }
//            } header: {
//                HStack(spacing: 0) {
//                    Text(L("Installed extensions"))
//                    if !extensionManager.installedExtensions.isEmpty {
//                        Text(" – \(extensionManager.installedExtensions.count)")
//                            .foregroundStyle(.secondary)
//                    }
//                }
//            }
//        }
//        .accentColor(.effectiveAccent)
//        .navigationTitle(L("Extensions"))
//        // TipsView()
//        // .padding(.horizontal, 19)
//    }
//}

private struct Appearance: View {
    var body: some View {
        SettingsPageGroup(pages: AppearanceSettingsPage.allCases, label: \.rawValue) { page in
            switch page {
            case .style: AppearanceStyleSettings()
            case .window: NotchWindowSettings()
            case .media: PlayerAppearanceSettings()
            }
        }
    }
}

private enum AppearanceSettingsPage: String, CaseIterable {
    case style = "Style"
    case window = "Window"
    case media = "Media"
}

private struct NotchWindowSettings: View {
    @Default(.nonNotchHeight) private var nonNotchHeight
    @Default(.nonNotchHeightMode) private var nonNotchHeightMode
    @Default(.notchHeight) private var notchHeight
    @Default(.notchHeightMode) private var notchHeightMode

    var body: some View {
        Form {
            Section {
                Picker(
                    selection: $notchHeightMode,
                    label:
                        Text(L("Notch height on notch displays"))
                ) {
                    Text(L("Match real notch height"))
                        .tag(WindowHeightMode.matchRealNotchSize)
                    Text(L("Match menu bar height"))
                        .tag(WindowHeightMode.matchMenuBar)
                    Text(L("Custom height"))
                        .tag(WindowHeightMode.custom)
                }
                .onChange(of: notchHeightMode) {
                    switch notchHeightMode {
                    case .matchRealNotchSize:
                        notchHeight = 38
                    case .matchMenuBar:
                        notchHeight = 44
                    case .custom:
                        notchHeight = 38
                    }
                    NotificationCenter.default.post(
                        name: Notification.Name.notchHeightChanged, object: nil)
                }
                if notchHeightMode == .custom {
                    Slider(value: $notchHeight, in: 15...45, step: 1) {
                        Text(String(format: L("Custom notch size - %.0f"), notchHeight))
                    }
                    .onChange(of: notchHeight) {
                        NotificationCenter.default.post(
                            name: Notification.Name.notchHeightChanged, object: nil)
                    }
                }
                Picker(L("Notch height on non-notch displays"), selection: $nonNotchHeightMode) {
                    Text(L("Match menubar height"))
                        .tag(WindowHeightMode.matchMenuBar)
                    Text(L("Match real notch height"))
                        .tag(WindowHeightMode.matchRealNotchSize)
                    Text(L("Custom height"))
                        .tag(WindowHeightMode.custom)
                }
                .onChange(of: nonNotchHeightMode) {
                    switch nonNotchHeightMode {
                    case .matchMenuBar:
                        nonNotchHeight = 24
                    case .matchRealNotchSize:
                        nonNotchHeight = 32
                    case .custom:
                        nonNotchHeight = 32
                    }
                    NotificationCenter.default.post(
                        name: Notification.Name.notchHeightChanged, object: nil)
                }
                if nonNotchHeightMode == .custom {
                    Slider(value: $nonNotchHeight, in: 0...40, step: 1) {
                        Text(String(format: L("Custom notch size - %.0f"), nonNotchHeight))
                    }
                    .onChange(of: nonNotchHeight) {
                        NotificationCenter.default.post(
                            name: Notification.Name.notchHeightChanged, object: nil)
                    }
                }
            } header: {
                Text(L("Notch sizing")).font(SettingsFont.header)
            }

            Section {
                Defaults.Toggle(key: .enableShadow) {
                    Text(L("Enable window shadow"))
                }
                Defaults.Toggle(key: .cornerRadiusScaling) {
                    Text(L("Corner radius scaling"))
                }
            } header: {
                Text(L("Window Appearance")).font(SettingsFont.header)
            }

            Section {
                Defaults.Toggle(key: .extendHoverArea) {
                    Text(L("Extend hover area"))
                }
                Defaults.Toggle(key: .hideTitleBar) {
                    Text(L("Hide title bar"))
                }
                Defaults.Toggle(key: .showOnLockScreen) {
                    Text(L("Show notch on lock screen"))
                }
                Defaults.Toggle(key: .hideFromScreenRecording) {
                    Text(L("Hide from screen recording"))
                }
            } header: {
                Text(L("Window Behavior")).font(SettingsFont.header)
            }
        }
    }
}

private struct AppearanceStyleSettings: View {
    @ObservedObject private var coordinator = BoringViewCoordinator.shared

    var body: some View {
        Form {
            Section {
                Toggle(L("Always show tabs"), isOn: $coordinator.alwaysShowTabs)
                Defaults.Toggle(key: .settingsIconInNotch) {
                    Text(L("Show settings icon in notch"))
                }
            } header: {
                Text(L("General")).font(SettingsFont.header)
            }

            AccentColorSettingsSection()

            Section {
                NotchFontFamilyPicker()
            } header: {
                Text(L("Typography")).font(SettingsFont.header)
            }
        }
    }
}

private struct PlayerAppearanceSettings: View {
    @Default(.sliderColor) private var sliderColor
    @Default(.useMusicVisualizer) private var useMusicVisualizer
    @Default(.customVisualizers) private var customVisualizers
    @Default(.selectedVisualizer) private var selectedVisualizer

    @State private var selectedListVisualizer: CustomVisualizer?
    @State private var isPresented = false
    @State private var name = ""
    @State private var url = ""
    @State private var speed: CGFloat = 1.0

    private var validVisualizerURL: URL? {
        guard let address = URL(string: url.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = address.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              address.host != nil else { return nil }
        return address
    }

    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .coloredSpectrogram) {
                    Text(L("Colored spectrogram"))
                }
                Defaults
                    .Toggle(L("Player tinting"), key: .playerColorTinting)
                Defaults.Toggle(key: .lightingEffect) {
                    Text(L("Enable blur effect behind album art"))
                }
                Picker(L("Slider color"), selection: $sliderColor) {
                    ForEach(SliderColorEnum.allCases, id: \.self) { option in
                        Text(option.rawValue)
                    }
                }
            } header: {
                Text(L("Media")).font(SettingsFont.header)
            }

            Section {
                Toggle(L("Use music visualizer spectrogram"),
                    isOn: $useMusicVisualizer.animation()
                )
                .disabled(true)
                if !useMusicVisualizer {
                    if customVisualizers.count > 0 {
                        Picker(L("Selected animation"),
                            selection: $selectedVisualizer
                        ) {
                            ForEach(
                                customVisualizers,
                                id: \.self
                            ) { visualizer in
                                Text(visualizer.name)
                                    .tag(visualizer)
                            }
                        }
                    } else {
                        HStack {
                            Text(L("Selected animation"))
                            Spacer()
                            Text(L("No custom animation available"))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                HStack {
                    Text(L("Custom music live activity animation")).font(SettingsFont.header)
                    customBadge(text: "Coming soon")
                }
            }

            Section {
                List {
                    ForEach(customVisualizers, id: \.self) { visualizer in
                        HStack {
                            LottieView(
                                url: visualizer.url, speed: visualizer.speed,
                                loopMode: .loop
                            )
                            .frame(width: 30, height: 30, alignment: .center)
                            Text(visualizer.name)
                            Spacer(minLength: 0)
                            if selectedVisualizer == visualizer {
                                Text(L("selected"))
                                    .font(SettingsFont.value)
                                    .fontWeight(.medium)
                                    .foregroundStyle(.secondary)
                                    .padding(.trailing, 8)
                            }
                        }
                        .buttonStyle(PlainButtonStyle())
                        .padding(.vertical, 2)
                        .background(
                            selectedListVisualizer != nil
                                ? selectedListVisualizer == visualizer
                                    ? Color.effectiveAccent : Color.clear : Color.clear,
                            in: RoundedRectangle(cornerRadius: 5)
                        )
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if selectedListVisualizer == visualizer {
                                selectedListVisualizer = nil
                                return
                            }
                            selectedListVisualizer = visualizer
                        }
                    }
                }
                .safeAreaPadding(
                    EdgeInsets(top: 5, leading: 0, bottom: 5, trailing: 0)
                )
                .frame(minHeight: 120)
                .actionBar {
                    HStack(spacing: 5) {
                        Button {
                            name = ""
                            url = ""
                            speed = 1.0
                            isPresented.toggle()
                        } label: {
                            Image(systemName: "plus")
                                .foregroundStyle(.secondary)
                                .contentShape(Rectangle())
                        }
                        Divider()
                        Button {
                            if let visualizer = selectedListVisualizer {
                                selectedListVisualizer = nil
                                customVisualizers.removeAll { $0 == visualizer }
                                if visualizer == selectedVisualizer, let first = customVisualizers.first {
                                    selectedVisualizer = first
                                }
                            }
                        } label: {
                            Image(systemName: "minus")
                                .foregroundStyle(.secondary)
                                .contentShape(Rectangle())
                        }
                    }
                }
                .controlSize(.regular)
                .buttonStyle(PlainButtonStyle())
                .overlay {
                    if customVisualizers.isEmpty {
                        Text(L("No custom visualizer"))
                            .foregroundStyle(Color(.secondaryLabelColor))
                            .padding(.bottom, 22)
                    }
                }
                .sheet(isPresented: $isPresented) {
                    VStack(alignment: .leading) {
                        Text(L("Add new visualizer"))
                            .font(SettingsFont.header)
                            .padding(.vertical)
                        TextField("Name", text: $name)
                        TextField("Lottie JSON URL", text: $url)
                        HStack {
                            Text(L("Speed"))
                            Spacer(minLength: 80)
                            Text(String(format: L("%.1fs"), speed))
                                .multilineTextAlignment(.trailing)
                                .foregroundStyle(.secondary)
                            Slider(value: $speed, in: 0...2, step: 0.1)
                        }
                        .padding(.vertical)
                        HStack {
                            Button {
                                isPresented.toggle()
                            } label: {
                                Text(L("Cancel"))
                                    .frame(maxWidth: .infinity, alignment: .center)
                            }

                            Button {
                                guard let validVisualizerURL else { return }
                                let visualizer = CustomVisualizer(
                                    UUID: UUID(),
                                    name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                    url: validVisualizerURL,
                                    speed: speed
                                )

                                if !customVisualizers.contains(visualizer) {
                                    customVisualizers.append(visualizer)
                                }

                                isPresented.toggle()
                            } label: {
                                Text(L("Add"))
                                    .frame(maxWidth: .infinity, alignment: .center)
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(validVisualizerURL == nil || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                    .textFieldStyle(RoundedBorderTextFieldStyle())
                    .padding()
                }
            } header: {
                HStack(spacing: 0) {
                    Text(L("Custom vizualizers (Lottie)")).font(SettingsFont.header)
                    if !Defaults[.customVisualizers].isEmpty {
                        Text(String(format: L(" – %d"), Defaults[.customVisualizers].count))
                            .foregroundStyle(.secondary)
                    }
                }
            }

        }
    }
}

private struct AccentColorSettingsSection: View {
    @Default(.useCustomAccentColor) private var useCustomAccentColor
    @Default(.customAccentColorData) private var customAccentColorData
    @State private var customAccentColor: Color = .accentColor
    @State private var selectedPresetColor: PresetAccentColor?

    // macOS accent colors
    enum PresetAccentColor: String, CaseIterable, Identifiable {
        case blue = "Blue"
        case purple = "Purple"
        case pink = "Pink"
        case red = "Red"
        case orange = "Orange"
        case yellow = "Yellow"
        case green = "Green"
        case graphite = "Graphite"
        
        var id: String { self.rawValue }
        
        var color: Color {
            switch self {
            case .blue: return Color(red: 0.0, green: 0.478, blue: 1.0)
            case .purple: return Color(red: 0.686, green: 0.322, blue: 0.871)
            case .pink: return Color(red: 1.0, green: 0.176, blue: 0.333)
            case .red: return Color(red: 1.0, green: 0.271, blue: 0.227)
            case .orange: return Color(red: 1.0, green: 0.584, blue: 0.0)
            case .yellow: return Color(red: 1.0, green: 0.8, blue: 0.0)
            case .green: return Color(red: 0.4, green: 0.824, blue: 0.176)
            case .graphite: return Color(red: 0.557, green: 0.557, blue: 0.576)
            }
        }
    }
    
    var body: some View {
        Section {
            Picker(L("Accent color"), selection: $useCustomAccentColor) {
                Text(L("System")).tag(false)
                Text(L("Custom")).tag(true)
            }
            .pickerStyle(.segmented)
            .onChange(of: useCustomAccentColor) { _, _ in
                notifyAccentChange()
            }

            if useCustomAccentColor {
                HStack(spacing: 10) {
                    ForEach(PresetAccentColor.allCases) { preset in
                        AccentCircleButton(
                            isSelected: selectedPresetColor == preset,
                            color: preset.color
                        ) {
                            selectedPresetColor = preset
                            applyColor(preset.color)
                        }
                        .accessibilityLabel(L(preset.rawValue))
                        .help(L(preset.rawValue))
                    }

                    Spacer()
                    ColorPicker(L("Pick a Color"), selection: Binding(
                        get: { customAccentColor },
                        set: { color in
                            selectedPresetColor = nil
                            applyColor(color)
                        }
                    ), supportsOpacity: false)
                    .labelsHidden()
                }
            }
        } header: {
            Text(L("Accent color")).font(SettingsFont.header)
        }
        .onAppear { loadCustomColor() }
    }

    private func notifyAccentChange() {
        NotificationCenter.default.post(name: Notification.Name("AccentColorChanged"), object: nil)
    }

    private func applyColor(_ color: Color) {
        customAccentColor = color
        if let data = try? NSKeyedArchiver.archivedData(withRootObject: NSColor(color), requiringSecureCoding: false) {
            customAccentColorData = data
            notifyAccentChange()
        }
    }

    private func loadCustomColor() {
        if let colorData = Defaults[.customAccentColorData],
           let nsColor = try? NSKeyedUnarchiver.unarchivedObject(ofClass: NSColor.self, from: colorData) {
            customAccentColor = Color(nsColor: nsColor)
            
            // Check if loaded color matches a preset
            selectedPresetColor = nil
            for preset in PresetAccentColor.allCases {
                if colorsAreEqual(Color(nsColor: nsColor), preset.color) {
                    selectedPresetColor = preset
                    break
                }
            }
        }
    }
    
    private func colorsAreEqual(_ color1: Color, _ color2: Color) -> Bool {
        let nsColor1 = NSColor(color1).usingColorSpace(.sRGB) ?? NSColor(color1)
        let nsColor2 = NSColor(color2).usingColorSpace(.sRGB) ?? NSColor(color2)
        
        return abs(nsColor1.redComponent - nsColor2.redComponent) < 0.01 &&
               abs(nsColor1.greenComponent - nsColor2.greenComponent) < 0.01 &&
               abs(nsColor1.blueComponent - nsColor2.blueComponent) < 0.01
    }
    

}

// MARK: - Accent Circle Button Component
struct AccentCircleButton: View {
    let isSelected: Bool
    let color: Color
    var isSystemDefault: Bool = false
    var isMulticolor: Bool = false
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            ZStack {
                // Color circle
                Circle()
                    .fill(color)
                    .frame(width: 32, height: 32)
                
                // Subtle border
                Circle()
                    .strokeBorder(Color.primary.opacity(0.15), lineWidth: 1)
                    .frame(width: 32, height: 32)
                
                // Apple-style highlight ring around the middle when selected
                if isSelected {
                    Circle()
                        .strokeBorder(
                            Color.white.opacity(0.5),
                            lineWidth: 2
                        )
                        .frame(width: 28, height: 28)
                }
            }
        }
        .buttonStyle(.plain)
        .help(isSystemDefault ? "Use your macOS system accent color" : "")
    }
}

struct ClipboardSettings: View {
    @Default(.clipboardEnabled) var clipboardEnabled
    @Default(.clipboardCheckInterval) var clipboardCheckInterval
    @Default(.clipboardHistorySize) var clipboardHistorySize
    @Default(.clipboardPasteAutomatically) var clipboardPasteAutomatically
    @Default(.clipboardIgnoreEvents) var clipboardIgnoreEvents

    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .clipboardEnabled) {
                    Text(L("Enable clipboard history"))
                }
                .onChange(of: clipboardEnabled) { _, enabled in
                    if enabled {
                        ClipboardHistoryManager.shared.start()
                        ClipboardService.shared.start()
                    } else {
                        ClipboardService.shared.stop()
                    }
                }

                Defaults.Toggle(key: .clipboardPasteAutomatically) {
                    Text(L("Paste on single click"))
                }
                .help(L("When “Paste on single click” is off, clicking copies and Enter or the context menu pastes. History is stored in Application Support/Dynamite/ClipboardHistory.sqlite"))

                HStack {
                    Text(L("History size"))
                    Spacer()
                    Stepper(value: $clipboardHistorySize, in: 1...9) {
                        Text("\(clipboardHistorySize)")
                            .monospacedDigit()
                            .frame(minWidth: 24, alignment: .trailing)
                    }
                    .onChange(of: clipboardHistorySize) { _, newValue in
                        let clamped = min(max(newValue, 1), 9)
                        if clamped != newValue {
                            clipboardHistorySize = clamped
                        }
                    }
                }

                HStack {
                    Text(L("Check interval (s)"))
                    Spacer()
                    TextField("", value: $clipboardCheckInterval, format: .number)
                        .frame(width: 60)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: clipboardCheckInterval) { _, newValue in
                            let clamped = min(max(newValue, 0.25), 60)
                            if clamped != newValue {
                                clipboardCheckInterval = clamped
                            }
                            if Defaults[.clipboardEnabled] {
                                ClipboardService.shared.restart()
                            }
                        }
                }
            } header: {
                Text(L("General")).font(SettingsFont.header)
            }

            Section {
                Defaults.Toggle(key: .clipboardIgnoreEvents) {
                    Text(L("Ignore clipboard events"))
                }
                Defaults.Toggle(key: .clipboardIgnoreOnlyNextEvent) {
                    Text(L("Ignore only next event"))
                }
                .disabled(!clipboardIgnoreEvents)
                Defaults.Toggle(key: .clipboardIgnoreAllAppsExceptListed) {
                    Text(L("Only keep copies from listed apps (whitelist)"))
                }
                .help(L("Whitelist uses the ignored-apps list as an allow list. “Ignore only next event” turns off ignore after one skipped copy."))
            } header: {
                Text(L("Ignore")).font(SettingsFont.header)
            }

            Section {
                Button(L("Clear unpinned history"), role: .destructive) {
                    ClipboardHistoryManager.shared.clearUnpinned()
                }
            }
        }
        .formStyle(.grouped)
        .accentColor(.effectiveAccent)
    }
}

private struct ShortcutSettingsSection: View {
    var body: some View {
        Section {
            KeyboardShortcuts.Recorder(L("Toggle Notch Open:"), name: .toggleNotchOpen)
            KeyboardShortcuts.Recorder(L("Open Clipboard History:"), name: .clipboardHistoryPanel)
            KeyboardShortcuts.Recorder(L("Toggle Sneak Peek:"), name: .toggleSneakPeek)
        } header: {
            Text(L("Shortcuts")).font(SettingsFont.header)
        }
    }
}

func proFeatureBadge() -> some View {
    Text(L("Upgrade to Pro"))
        .foregroundStyle(Color(red: 0.545, green: 0.196, blue: 0.98))
        .font(SettingsFont.value.bold())
        .padding(.vertical, 3)
        .padding(.horizontal, 6)
        .background(
            RoundedRectangle(cornerRadius: 4).stroke(
                Color(red: 0.545, green: 0.196, blue: 0.98), lineWidth: 1))
}

func comingSoonTag() -> some View {
    Text(L("Coming soon"))
        .foregroundStyle(.secondary)
        .font(SettingsFont.value.bold())
        .padding(.vertical, 3)
        .padding(.horizontal, 6)
        .background(Color(nsColor: .secondarySystemFill))
        .clipShape(.capsule)
}

func customBadge(text: String) -> some View {
    Text(text)
        .foregroundStyle(.secondary)
        .font(SettingsFont.value.bold())
        .padding(.vertical, 3)
        .padding(.horizontal, 6)
        .background(Color(nsColor: .secondarySystemFill))
        .clipShape(.capsule)
}

func warningBadge(_ text: String, _ description: String) -> some View {
    Section {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 22))
                .foregroundStyle(.yellow)
            VStack(alignment: .leading) {
                Text(text)
                    .font(SettingsFont.header)
                    .help(description)
            }
            Spacer()
        }
    }
}

#Preview {
    HUD()
}
