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
    @ObservedObject var store: SettingsStore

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
                        SourceEntriesDetailView(sourceID: sourceID, store: store)
                    }
                    .toolbar {
                        ToolbarItem(placement: .primaryAction) {
                            Button {
                                store.requestRefresh()
                            } label: {
                                Label(
                                    L10n.string("menu.action.refresh", fallback: "Refresh"),
                                    systemImage: "arrow.clockwise"
                                )
                            }
                            .disabled(store.isSyncing || !store.daemonStatus.isRunning)
                            .help(L10n.string("menu.action.refresh", fallback: "Refresh"))
                        }
                    }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .onChange(of: selection) { _ in
            navigationPath = NavigationPath()
        }
        .environment(\.locale, store.activeLocale)
        .frame(minWidth: 680, idealWidth: 740, minHeight: 460, idealHeight: 520)
    }

    // MARK: - Sidebar

    private var sidebarContent: some View {
        List(selection: $selection) {
            Section {
                sidebarRow(for: .general, count: nil)
                sidebarRow(for: .category(.editor), count: store.indexedCount(for: .editor))
                sidebarRow(for: .category(.codingAgent), count: store.indexedCount(for: .codingAgent))
                sidebarRow(for: .category(.sshHost), count: store.indexedCount(for: .sshHost))
            } header: {
                HStack(spacing: 9) {
                    if let appImg = store.indexer.resolveIconImage(appURL: nil, bundledIconName: "omnihistory") {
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
                    .fill(sidebarStatusColor)
                    .frame(width: 7, height: 7)

                Text(sidebarStatusText)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
        }
    }

    private var sidebarStatusColor: Color {
        if store.isSyncing {
            return .orange
        }
        return store.daemonStatus.isRunning ? .green : Color.secondary.opacity(0.45)
    }

    private var sidebarStatusText: String {
        if store.isSyncing {
            return L10n.string("settings.sidebar.syncing", fallback: "Syncing...")
        }
        if !store.daemonStatus.isRunning {
            return L10n.format("settings.sidebar.stale_cached", fallback: "Paused · %d cached", store.totalIndexedCount)
        }
        return L10n.format("settings.general.total_indexed", fallback: "%d indexed", store.totalIndexedCount)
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
            GeneralSettingsPane(store: store)
        case .category(let cat):
            CategorySourcesPane(category: cat, store: store)
        }
    }

    private var appVersionString: String {
        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "2.3.1"
        return "v\(ver)"
    }
}

// MARK: - General Pane

private struct GeneralSettingsPane: View {
    @ObservedObject var store: SettingsStore
    @State private var launchAtLogin: Bool = SMAppService.mainApp.status == .enabled

    var body: some View {
        Form {
            Section {
                Picker(
                    L10n.string("settings.general.terminal", fallback: "Terminal"),
                    selection: Binding(
                        get: { store.activeTerminal.id },
                        set: { store.setPreferredTerminal(id: $0) }
                    )
                ) {
                    ForEach(store.installedTerminals) { terminal in
                        Text(terminal.displayName).tag(terminal.id)
                    }
                }

                Picker(
                    L10n.string("settings.general.open_mode", fallback: "Open In"),
                    selection: Binding(
                        get: { store.terminalOpenMode },
                        set: { store.setTerminalOpenMode($0) }
                    )
                ) {
                    Text(L10n.string("settings.general.open_mode.new_tab", fallback: "New Tab"))
                        .tag(TerminalOpenMode.newTab)
                    Text(L10n.string("settings.general.open_mode.new_window", fallback: "New Window"))
                        .tag(TerminalOpenMode.newWindow)
                }
                .pickerStyle(.segmented)
                .disabled(!store.activeTerminal.supportsTabs)
            } footer: {
                if !store.activeTerminal.supportsTabs {
                    Text(L10n.format(
                        "settings.general.tabs_unsupported_hint",
                        fallback: "%@ opens in a new window",
                        store.activeTerminal.displayName
                    ))
                } else if let note = optionalL10n("note.general.terminal_footer") {
                    Text(note)
                }
            }

            Section {
                ForEach(SourceCategory.allCases) { category in
                    Stepper(
                        value: Binding(
                            get: { store.itemLimit(for: category) },
                            set: { store.setItemLimit($0, for: category) }
                        ),
                        in: 5...150,
                        step: 5
                    ) {
                        HStack {
                            Text(category.localizedTitle)
                            Spacer()
                            Text("\(store.itemLimit(for: category))")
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
                        get: { store.appLanguage },
                        set: { store.setAppLanguage($0) }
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
            } footer: {
                if let note = optionalL10n("note.general.app_footer") {
                    Text(note)
                }
            }

            Section {
                let status = store.daemonStatus

                LabeledContent(L10n.string("settings.daemon.status", fallback: "Status")) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(status.isRunning ? Color.green : Color.secondary.opacity(0.45))
                            .frame(width: 8, height: 8)
                        Text(status.isRunning
                            ? L10n.string("settings.daemon.status.running", fallback: "Running")
                            : L10n.string("settings.daemon.status.stopped", fallback: "Stopped"))
                            .foregroundStyle(status.isRunning ? .primary : .secondary)
                    }
                }

                if let pid = status.pid {
                    LabeledContent(L10n.string("settings.daemon.pid", fallback: "PID")) {
                        Text("\(pid)")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }

                if let bytes = status.memoryFootprintBytes {
                    LabeledContent(L10n.string("settings.daemon.memory", fallback: "Memory")) {
                        Text(Self.formatMemory(bytes))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }

                LabeledContent(L10n.string("settings.daemon.watched_paths", fallback: "Watched Paths")) {
                    Text("\(status.watchedPathCount)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }

                if let lastSync = store.lastSyncDate {
                    LabeledContent(L10n.string("settings.daemon.last_sync", fallback: "Last Sync")) {
                        Text(lastSync, style: .time)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }

                if let errorMsg = store.lastErrorMessage {
                    LabeledContent(L10n.string("settings.daemon.error", fallback: "Error")) {
                        Text(errorMsg)
                            .foregroundStyle(.orange)
                            .lineLimit(2)
                            .multilineTextAlignment(.trailing)
                    }
                }

                if status.isRunning {
                    Button(role: .destructive) {
                        store.stopDaemon()
                    } label: {
                        Text(L10n.string("settings.daemon.stop", fallback: "Stop Daemon"))
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                } else {
                    Button {
                        store.startDaemon()
                    } label: {
                        Text(L10n.string("settings.daemon.start", fallback: "Start Daemon"))
                            .foregroundStyle(Color.accentColor)
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                }
            } header: {
                Text(L10n.string("settings.general.daemon_section", fallback: "Daemon"))
            } footer: {
                if let note = optionalL10n("note.daemon.footer") {
                    Text(note)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            launchAtLogin = SMAppService.mainApp.status == .enabled
            store.reloadFromDisk()
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                store.refreshDaemonStatus()
            }
        }
    }

    private static func formatMemory(_ bytes: UInt64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useKB]
        formatter.countStyle = .memory
        return formatter.string(fromByteCount: Int64(bytes))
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
    @ObservedObject var store: SettingsStore

    var body: some View {
        let all = store.statuses(for: category)
        let active = all.filter { $0.availability.canIndex }
        let limited = all.filter { $0.availability.isDisabledByLimitation }
        let missing = all.filter { $0.availability.state == .unavailable }

        Form {
            if !active.isEmpty {
                Section {
                    ForEach(active) { status in
                        SourceFormRow(status: status, store: store)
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
                        SourceFormRow(status: status, store: store)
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
                        SourceFormRow(status: status, store: store)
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
    @ObservedObject var store: SettingsStore

    var body: some View {
        HStack(spacing: 11) {
            if status.availability.canIndex {
                NavigationLink(value: status.id) {
                    HStack(spacing: 11) {
                        rowContent
                        Spacer()
                        if status.indexedCount > 0 || status.isEnabled {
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
                    set: { store.setSourceEnabled(status.id, enabled: $0) }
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
        if let nsImage = store.indexer.resolveIconImage(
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
    @ObservedObject var store: SettingsStore

    @State private var searchText = ""

    private var status: SourceStatus? {
        store.status(forSource: sourceID)
    }

    private var entries: [HistoryEntry] {
        let all = store.cachedEntries(forSource: sourceID)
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
                        locale: store.activeLocale,
                        onOpen: {
                            _ = store.openEntry(uniqueIdentifier: entry.id)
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
                    store.requestRefresh()
                } label: {
                    Label(
                        L10n.string("menu.action.refresh", fallback: "Refresh"),
                        systemImage: "arrow.clockwise"
                    )
                }
                .disabled(store.isSyncing || !store.daemonStatus.isRunning)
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
