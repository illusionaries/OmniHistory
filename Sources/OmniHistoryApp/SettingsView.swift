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

    private var activeSection: SettingsSection {
        selection ?? .general
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebarContent
                .navigationSplitViewColumnWidth(min: 215, ideal: 230, max: 270)
        } detail: {
            detailContent
                .navigationTitle(activeSection.title)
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
        .navigationSplitViewStyle(.balanced)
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
        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "2.1.0"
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
                }
            }

            Section(L10n.string("settings.general.limits_section", fallback: "Items per Source")) {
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
            }

            Section {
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
                }
            }

            if !limited.isEmpty {
                Section(L10n.string("settings.sources.limitations", fallback: "Current Limitations")) {
                    ForEach(limited) { status in
                        SourceFormRow(status: status, coordinator: coordinator, indexer: indexer)
                    }
                }
            }

            if !missing.isEmpty {
                Section(L10n.string("settings.sources.not_installed", fallback: "Not Installed")) {
                    ForEach(missing) { status in
                        SourceFormRow(status: status, coordinator: coordinator, indexer: indexer)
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
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer()

            if status.availability.canIndex {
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

                Toggle("", isOn: Binding(
                    get: { status.isEnabled },
                    set: { coordinator.setSourceEnabled(status.id, enabled: $0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }
        }
        .padding(.vertical, 1)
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
