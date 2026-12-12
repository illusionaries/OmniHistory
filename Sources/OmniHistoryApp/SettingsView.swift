import AppKit
import OmniHistoryCore
import ServiceManagement
import SwiftUI

private enum SettingsSection: Hashable, Identifiable {
    case general
    case category(SourceCategory)

    var id: String {
        switch self {
        case .general: return "general"
        case .category(let c): return c.rawValue
        }
    }

    var title: String {
        switch self {
        case .general: return L10n.string("settings.tab.general", fallback: "General")
        case .category(let c): return c.localizedTitle
        }
    }

    var optionalSubtitle: String? {
        let key: String
        switch self {
        case .general: key = "note.general.subtitle"
        case .category(.editor): key = "note.category.editor.subtitle"
        case .category(.codingAgent): key = "note.category.agent.subtitle"
        case .category(.sshHost): key = "note.category.ssh.subtitle"
        }
        return optionalL10n(key)
    }

    var iconName: String {
        switch self {
        case .general: return "gearshape.fill"
        case .category(.editor): return "chevron.left.forwardslash.chevron.right"
        case .category(.codingAgent): return "sparkles"
        case .category(.sshHost): return "terminal.fill"
        }
    }

    var badgeColor: Color {
        switch self {
        case .general: return Color(nsColor: .systemGray)
        case .category(.editor): return Color(nsColor: .systemBlue)
        case .category(.codingAgent): return Color(nsColor: .systemIndigo)
        case .category(.sshHost): return Color(nsColor: .systemTeal)
        }
    }
}

struct SettingsView: View {
    @ObservedObject var coordinator: SyncCoordinator
    let indexer: SpotlightIndexer

    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var selection: SettingsSection? = .general
    @State private var navigationPath = NavigationPath()

    private var activeSection: SettingsSection {
        selection ?? .general
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebarContent
                .navigationSplitViewColumnWidth(min: 215, ideal: 230, max: 270)
        } detail: {
            NavigationStack(path: $navigationPath) {
                detailContent
                    .navigationTitle(activeSection.title)
                    .optionalNavigationSubtitle(activeSection.optionalSubtitle)
                    .navigationDestination(for: String.self) { sourceID in
                        SourceEntriesDetailView(
                            sourceID: sourceID,
                            coordinator: coordinator,
                            indexer: indexer
                        )
                    }
                    .toolbar {
                        ToolbarItem(placement: .primaryAction) {
                            Button {
                                coordinator.detectAll(refreshShellPath: true)
                                Task { await coordinator.syncAll() }
                            } label: {
                                Label(
                                    L10n.string("menu.action.refresh", fallback: "Refresh"),
                                    systemImage: "arrow.clockwise"
                                )
                            }
                            .disabled(coordinator.isSyncing)
                            .help(L10n.string("menu.action.refresh", fallback: "Refresh"))
                        }
                    }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .onChange(of: selection) { _ in
            navigationPath = NavigationPath()
        }
        .environment(\.locale, coordinator.activeLocale)
        .frame(minWidth: 680, idealWidth: 740, minHeight: 460, idealHeight: 520)
    }

    // MARK: - Sidebar

    private var sidebarContent: some View {
        List(selection: $selection) {
            Section {
                sidebarRow(for: .general, count: nil)
                sidebarRow(for: .category(.editor), count: coordinator.indexedCount(for: .editor))
                sidebarRow(for: .category(.codingAgent), count: coordinator.indexedCount(for: .codingAgent))
                sidebarRow(for: .category(.sshHost), count: coordinator.indexedCount(for: .sshHost))
            } header: {
                HStack(spacing: 9) {
                    if let appImg = indexer.resolveIconImage(appURL: nil, bundledIconName: "omnihistory") {
                        Image(nsImage: appImg)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 28, height: 28)
                            .shadow(color: .black.opacity(0.15), radius: 1.5, y: 0.5)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text("OmniHistory")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text(appVersionString)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                }
                .textCase(nil)
                .padding(.bottom, 6)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 7) {
                Circle()
                    .fill(coordinator.isSyncing ? Color.orange : Color.green)
                    .frame(width: 7, height: 7)

                if coordinator.isSyncing {
                    Text(L10n.string("settings.sidebar.syncing", fallback: "Syncing..."))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                } else {
                    Text(L10n.format("settings.general.total_indexed", fallback: "%d indexed", coordinator.totalIndexedCount))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
        }
    }

    private func sidebarRow(for section: SettingsSection, count: Int?) -> some View {
        HStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(section.badgeColor.gradient)
                    .frame(width: 22, height: 22)
                Image(systemName: section.iconName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
            }

            Text(section.title)
                .font(.system(size: 13))
                .lineLimit(1)
                .layoutPriority(1)

            Spacer(minLength: 6)

            if let count, count > 0 {
                Text("\(count)")
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(.quaternary)
                    .clipShape(Capsule())
            }
        }
        .padding(.vertical, 2)
        .tag(section)
    }

    // MARK: - Detail Pane

    @ViewBuilder
    private var detailContent: some View {
        switch activeSection {
        case .general:
            GeneralSettingsPane(coordinator: coordinator)
        case .category(let cat):
            CategorySourcesPane(category: cat, coordinator: coordinator, indexer: indexer)
        }
    }

    private var appVersionString: String {
        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "2.2.0"
        return "v\(ver)"
    }
}

// MARK: - General Pane

private struct GeneralSettingsPane: View {
    @ObservedObject var coordinator: SyncCoordinator
    @State private var launchAtLogin: Bool = SMAppService.mainApp.status == .enabled

    var body: some View {
        Form {
            Section {
                Picker(
                    L10n.string("settings.general.terminal", fallback: "Terminal"),
                    selection: Binding(
                        get: { coordinator.activeTerminal.id },
                        set: { coordinator.setPreferredTerminal(id: $0) }
                    )
                ) {
                    ForEach(coordinator.terminals.filter(\.isInstalled)) { terminal in
                        Text(terminal.displayName).tag(terminal.id)
                    }
                }

                Picker(
                    L10n.string("settings.general.open_mode", fallback: "Open In"),
                    selection: Binding(
                        get: { coordinator.terminalOpenMode },
                        set: { coordinator.setTerminalOpenMode($0) }
                    )
                ) {
                    Text(L10n.string("settings.general.open_mode.new_tab", fallback: "New Tab"))
                        .tag(TerminalOpenMode.newTab)
                    Text(L10n.string("settings.general.open_mode.new_window", fallback: "New Window"))
                        .tag(TerminalOpenMode.newWindow)
                }
                .pickerStyle(.segmented)
                .disabled(!coordinator.activeTerminal.supportsTabs)
            } footer: {
                if !coordinator.activeTerminal.supportsTabs {
                    Text(L10n.format(
                        "settings.general.tabs_unsupported_hint",
                        fallback: "%@ opens in a new window",
                        coordinator.activeTerminal.displayName
                    ))
                } else if let note = optionalL10n("note.general.terminal_footer") {
                    Text(note)
                }
            }

            Section {
                ForEach(SourceCategory.allCases) { category in
                    Stepper(
                        value: Binding(
                            get: { coordinator.itemLimit(for: category) },
                            set: { coordinator.setItemLimit($0, for: category) }
                        ),
                        in: 5...150,
                        step: 5
                    ) {
                        HStack {
                            Text(category.localizedTitle)
                            Spacer()
                            Text("\(coordinator.itemLimit(for: category))")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text(L10n.string("settings.general.limits_section", fallback: "Items per Source"))
            } footer: {
                if let note = optionalL10n("note.general.limits_footer") {
                    Text(note)
                }
            }

            Section {
                Picker(
                    L10n.string("settings.general.language", fallback: "Language"),
                    selection: Binding(
                        get: { coordinator.appLanguage },
                        set: { coordinator.setAppLanguage($0) }
                    )
                ) {
                    ForEach(AppLanguage.allCases) { language in
                        Text(language.displayName).tag(language)
                    }
                }

                Toggle(
                    L10n.string("menu.action.launch_at_login", fallback: "Launch at Login"),
                    isOn: Binding(
                        get: { launchAtLogin },
                        set: { enabled in
                            updateLaunchAtLogin(enabled)
                            launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    )
                )

                Toggle(
                    L10n.string("settings.general.show_menu_bar_icon", fallback: "Show Menu Bar Icon"),
                    isOn: Binding(
                        get: { coordinator.showMenuBarIcon },
                        set: { coordinator.setShowMenuBarIcon($0) }
                    )
                )
            } footer: {
                if !coordinator.showMenuBarIcon {
                    Text(L10n.string(
                        "settings.general.menu_bar_hidden_hint",
                        fallback: "Launch OmniHistory again to reopen Settings."
                    ))
                } else if let note = optionalL10n("note.general.app_footer") {
                    Text(note)
                }
            }

            Section {
                Button(role: .destructive) {
                    NSApplication.shared.terminate(nil)
                } label: {
                    Text(L10n.string("menu.action.quit", fallback: "Quit OmniHistory"))
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
            } footer: {
                if let note = optionalL10n("note.general.quit_footer") {
                    Text(note)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }

    private func updateLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else {
                if SMAppService.mainApp.status == .enabled {
                    try SMAppService.mainApp.unregister()
                }
            }
        } catch {
            NSLog("[OmniHistory] Failed to update Launch at Login: %@", error.localizedDescription)
        }
    }
}

// MARK: - Category Sources Pane

private struct CategorySourcesPane: View {
    let category: SourceCategory
    @ObservedObject var coordinator: SyncCoordinator
    let indexer: SpotlightIndexer

    var body: some View {
        let all = coordinator.statuses(for: category)
        let active = all.filter { $0.availability.canIndex }
        let limited = all.filter { $0.availability.isDisabledByLimitation }
        let missing = all.filter { $0.availability.state == .unavailable }

        Form {
            if !active.isEmpty {
                Section {
                    ForEach(active) { status in
                        SourceFormRow(status: status, coordinator: coordinator, indexer: indexer)
                    }
                } footer: {
                    if let note = optionalL10n("note.sources.active_footer") {
                        Text(note)
                    }
                }
            }

            if !limited.isEmpty {
                Section {
                    ForEach(limited) { status in
                        SourceFormRow(status: status, coordinator: coordinator, indexer: indexer)
                    }
                } header: {
                    Text(L10n.string("settings.sources.limitations", fallback: "Current Limitations"))
                } footer: {
                    if let note = optionalL10n("note.sources.limitations_footer") {
                        Text(note)
                    }
                }
            }

            if !missing.isEmpty {
                Section {
                    ForEach(missing) { status in
                        SourceFormRow(status: status, coordinator: coordinator, indexer: indexer)
                    }
                } header: {
                    Text(L10n.string("settings.sources.not_installed", fallback: "Not Installed"))
                } footer: {
                    if let note = optionalL10n("note.sources.not_installed_footer") {
                        Text(note)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct SourceFormRow: View {
    let status: SourceStatus
    @ObservedObject var coordinator: SyncCoordinator
    let indexer: SpotlightIndexer

    var body: some View {
        HStack(spacing: 11) {
            if status.availability.canIndex {
                NavigationLink(value: status.id) {
                    HStack(spacing: 11) {
                        rowContent
                        Spacer()
                        if status.isEnabled {
                            Text("\(status.indexedCount)")
                                .font(.system(size: 11, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(.quaternary)
                                .clipShape(Capsule())
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Toggle("", isOn: Binding(
                    get: { status.isEnabled },
                    set: { coordinator.setSourceEnabled(status.id, enabled: $0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            } else {
                rowContent
                Spacer()
            }
        }
        .padding(.vertical, 1)
    }

    @ViewBuilder
    private var rowContent: some View {
        if let nsImage = indexer.resolveIconImage(
            appURL: status.availability.appURL,
            bundledIconName: status.bundledIconName
        ) {
            Image(nsImage: nsImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 26, height: 26)
                .opacity(status.availability.canIndex ? 1.0 : 0.45)
        } else {
            Image(systemName: status.category.symbolName)
                .font(.system(size: 14))
                .frame(width: 26, height: 26)
                .foregroundStyle(.secondary)
        }

        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(status.displayName)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(status.availability.canIndex ? .primary : .secondary)

                if status.availability.isMissingBinary {
                    StatusPill(
                        text: L10n.string("spotlight.missing_binary_badge", fallback: "App/CLI Missing"),
                        color: .orange
                    )
                }
            }

            if let subtitle = rowSubtitle {
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(status.availability.isDisabledByLimitation ? 2 : 1)
                    .truncationMode(status.availability.isDisabledByLimitation ? .tail : .middle)
            }
        }
    }

    private var rowSubtitle: String? {
        switch status.availability.state {
        case .available:
            switch status.category {
            case .codingAgent:
                if let cli = status.availability.cliExecutablePath {
                    return PathUtilities.abbreviateHome(cli)
                }
                if let appURL = status.availability.appURL {
                    return PathUtilities.abbreviateHome(appURL.path)
                }
                return nil
            case .sshHost:
                return "~/.ssh/config"
            case .editor:
                return nil
            }
        case .unsupportedLimitation:
            let key = status.availability.limitationReasonKey ?? "limitation.resume_not_supported"
            return L10n.string(key, fallback: "Session resume not supported")
        case .historyOnlyMissingBinary, .unavailable:
            return nil
        }
    }
}

// MARK: - Indexed Entries Detail View

private struct SourceEntriesDetailView: View {
    let sourceID: String
    @ObservedObject var coordinator: SyncCoordinator
    let indexer: SpotlightIndexer

    @State private var searchText = ""

    private var status: SourceStatus? {
        coordinator.status(forSource: sourceID)
    }

    private var entries: [HistoryEntry] {
        let all = coordinator.cachedEntries(forSource: sourceID)
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return all }
        return all.filter {
            $0.title.localizedCaseInsensitiveContains(trimmed)
                || $0.subtitle.localizedCaseInsensitiveContains(trimmed)
        }
    }

    var body: some View {
        Group {
            if entries.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: status?.category.symbolName ?? "tray")
                        .font(.system(size: 28))
                        .foregroundStyle(.tertiary)
                    Text(L10n.string("settings.source.empty", fallback: "No indexed items"))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(entries) { entry in
                    IndexedEntryRow(
                        entry: entry,
                        locale: coordinator.activeLocale,
                        onOpen: {
                            _ = coordinator.openEntry(uniqueIdentifier: entry.id)
                        }
                    )
                }
                .listStyle(.inset(alternatesRowBackgrounds: false))
            }
        }
        .navigationTitle(status?.displayName ?? sourceID)
        .optionalNavigationSubtitle(optionalL10n("note.source.detail_subtitle"))
        .searchable(text: $searchText)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    coordinator.detectAll(refreshShellPath: true)
                    Task { await coordinator.syncAll() }
                } label: {
                    Label(
                        L10n.string("menu.action.refresh", fallback: "Refresh"),
                        systemImage: "arrow.clockwise"
                    )
                }
                .disabled(coordinator.isSyncing)
                .help(L10n.string("menu.action.refresh", fallback: "Refresh"))
            }
        }
    }
}

private struct IndexedEntryRow: View {
    let entry: HistoryEntry
    let locale: Locale
    let onOpen: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)

                if !entry.subtitle.isEmpty {
                    Text(entry.subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: 8)

            if let date = entry.lastOpened {
                Text(relativeDateString(date))
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: true, vertical: false)
            }

            Button(action: onOpen) {
                Image(systemName: "arrow.up.forward.app")
                    .font(.system(size: 12))
                    .foregroundStyle(isHovered ? .primary : .secondary)
            }
            .buttonStyle(.borderless)
            .help(L10n.string("settings.source.open", fallback: "Open"))
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(count: 2, perform: onOpen)
    }

    private func relativeDateString(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = locale
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}

private struct StatusPill: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(color.opacity(0.15))
            .foregroundStyle(color)
            .clipShape(Capsule())
    }
}

private func optionalL10n(_ key: String) -> String? {
    let value = L10n.string(key, fallback: "")
    return value.isEmpty ? nil : value
}

private extension View {
    func optionalNavigationSubtitle(_ subtitle: String?) -> some View {
        self.navigationSubtitle(subtitle ?? "")
    }
}
