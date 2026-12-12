import AppKit
import OmniHistoryCore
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

    var subtitle: String {
        switch self {
        case .general:
            return L10n.string("settings.general.subtitle", fallback: "Terminal launch behavior, indexing limits, and startup preferences.")
        case .category(.editor):
            return L10n.string("settings.category.editor.subtitle", fallback: "Recent workspaces and projects from installed code editors.")
        case .category(.codingAgent):
            return L10n.string("settings.category.agent.subtitle", fallback: "Recent conversations from AI coding agents, resumable from Spotlight.")
        case .category(.sshHost):
            return L10n.string("settings.category.ssh.subtitle", fallback: "SSH hosts parsed from ~/.ssh/config to connect instantly.")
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
    @Binding var launchAtLogin: Bool

    @State private var selection: SettingsSection = .general

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 204)
                .background(VisualEffectSidebarBackground())

            Divider()

            detailPane
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(width: 680, height: 480)
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Top padding for transparent macOS traffic lights
            Spacer().frame(height: 30)

            // App header
            HStack(spacing: 10) {
                if let appImg = indexer.resolveIconImage(appURL: nil, bundledIconName: "omnihistory") {
                    Image(nsImage: appImg)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 32, height: 32)
                        .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("OmniHistory")
                        .font(.system(size: 14, weight: .semibold))
                    Text(appVersionString)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 16)

            // Navigation list
            VStack(spacing: 3) {
                sidebarButton(for: .general, count: nil)
                sidebarButton(for: .category(.editor), count: coordinator.indexedCount(for: .editor))
                sidebarButton(for: .category(.codingAgent), count: coordinator.indexedCount(for: .codingAgent))
                sidebarButton(for: .category(.sshHost), count: coordinator.indexedCount(for: .sshHost))
            }
            .padding(.horizontal, 10)

            Spacer()

            Divider().padding(.horizontal, 12)

            // Footer status bar
            HStack(spacing: 8) {
                Circle()
                    .fill(coordinator.isSyncing ? Color.orange : Color.green)
                    .frame(width: 7, height: 7)

                if coordinator.isSyncing {
                    Text(L10n.string("settings.sidebar.syncing", fallback: "Syncing..."))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                } else {
                    Text(L10n.format("settings.general.total_indexed", fallback: "%d items indexed", coordinator.totalIndexedCount))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                Button {
                    Task { await coordinator.syncAll() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.borderless)
                .disabled(coordinator.isSyncing)
                .help(L10n.string("menu.action.refresh", fallback: "Refresh Index Now"))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    private func sidebarButton(for section: SettingsSection, count: Int?) -> some View {
        let isSelected = selection == section
        return Button {
            selection = section
        } label: {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(section.badgeColor)
                        .frame(width: 22, height: 22)
                    Image(systemName: section.iconName)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                }

                Text(section.title)
                    .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.86))

                Spacer()

                if let count, count > 0 {
                    Text("\(count)")
                        .font(.system(size: 11, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(isSelected ? Color.primary.opacity(0.8) : Color.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Color.primary.opacity(isSelected ? 0.10 : 0.06))
                        .clipShape(Capsule())
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.18) : Color.clear)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Detail Pane

    private var detailPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            VStack(alignment: .leading, spacing: 3) {
                Text(selection.title)
                    .font(.system(size: 18, weight: .semibold))
                Text(selection.subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 22)
            .padding(.top, 22)
            .padding(.bottom, 14)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch selection {
                    case .general:
                        GeneralSettingsPane(coordinator: coordinator, launchAtLogin: $launchAtLogin)
                    case .category(let cat):
                        CategorySourcesPane(category: cat, coordinator: coordinator, indexer: indexer)
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 18)
            }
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
    @Binding var launchAtLogin: Bool

    var body: some View {
        SettingsCard(title: L10n.string("settings.general.terminal_section", fallback: "CLI & SSH Launch")) {
            VStack(spacing: 12) {
                HStack {
                    Text(L10n.string("settings.general.preferred_terminal", fallback: "Preferred Terminal"))
                        .font(.system(size: 13))
                    Spacer()
                    Picker("", selection: Binding(
                        get: { coordinator.activeTerminal.id },
                        set: { coordinator.setPreferredTerminal(id: $0) }
                    )) {
                        ForEach(coordinator.terminals.filter(\.isInstalled)) { terminal in
                            Text(terminal.displayName).tag(terminal.id)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 170)
                }

                Divider()

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.string("settings.general.open_mode", fallback: "Open Sessions In"))
                            .font(.system(size: 13))
                        if !coordinator.activeTerminal.supportsTabs {
                            Text(L10n.format(
                                "settings.general.tabs_unsupported_hint",
                                fallback: "%@ opens in a new window",
                                coordinator.activeTerminal.displayName
                            ))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Picker("", selection: Binding(
                        get: { coordinator.terminalOpenMode },
                        set: { coordinator.setTerminalOpenMode($0) }
                    )) {
                        Text(L10n.string("settings.general.open_mode.new_tab_short", fallback: "New Tab"))
                            .tag(TerminalOpenMode.newTab)
                        Text(L10n.string("settings.general.open_mode.new_window", fallback: "New Window"))
                            .tag(TerminalOpenMode.newWindow)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 190)
                    .disabled(!coordinator.activeTerminal.supportsTabs)
                }
            }
        }

        SettingsCard(title: L10n.string("settings.general.limits_section", fallback: "Max Indexed Items per Source")) {
            VStack(spacing: 10) {
                ForEach(Array(SourceCategory.allCases.enumerated()), id: \.element.id) { idx, category in
                    if idx > 0 { Divider() }
                    HStack {
                        Text(category.localizedTitle)
                            .font(.system(size: 13))
                        Spacer()
                        Text("\(coordinator.itemLimit(for: category))")
                            .font(.system(size: 12, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 30, alignment: .trailing)
                        Stepper("", value: Binding(
                            get: { coordinator.itemLimit(for: category) },
                            set: { coordinator.setItemLimit($0, for: category) }
                        ), in: 5...150, step: 5)
                        .labelsHidden()
                        .controlSize(.small)
                    }
                }
            }
        }

        SettingsCard(title: L10n.string("settings.general.app_section", fallback: "Application")) {
            VStack(spacing: 12) {
                HStack {
                    Text(L10n.string("menu.action.launch_at_login", fallback: "Launch at Login"))
                        .font(.system(size: 13))
                    Spacer()
                    Toggle("", isOn: $launchAtLogin)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }

                Divider()

                HStack(spacing: 10) {
                    Button(L10n.string("menu.action.refresh", fallback: "Refresh Index Now")) {
                        Task { await coordinator.syncAll() }
                    }
                    .disabled(coordinator.isSyncing)

                    Button(L10n.string("menu.action.redetect", fallback: "Re-detect Sources")) {
                        coordinator.detectAll(refreshShellPath: true)
                        Task { await coordinator.syncAll() }
                    }
                    .disabled(coordinator.isSyncing)

                    Spacer()
                }
            }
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

        if !active.isEmpty {
            SettingsCard(title: L10n.string("settings.sources.detected", fallback: "Detected")) {
                VStack(spacing: 0) {
                    ForEach(Array(active.enumerated()), id: \.element.id) { idx, status in
                        if idx > 0 { Divider().padding(.vertical, 6) }
                        SourceCardRow(status: status, coordinator: coordinator, indexer: indexer)
                    }
                }
            }
        }

        if !limited.isEmpty {
            SettingsCard(title: L10n.string("settings.sources.limitations", fallback: "Current Limitations")) {
                VStack(spacing: 0) {
                    ForEach(Array(limited.enumerated()), id: \.element.id) { idx, status in
                        if idx > 0 { Divider().padding(.vertical, 6) }
                        SourceCardRow(status: status, coordinator: coordinator, indexer: indexer)
                    }
                }
            }
        }

        if !missing.isEmpty {
            SettingsCard(title: L10n.string("settings.sources.not_installed", fallback: "Not Installed")) {
                VStack(spacing: 0) {
                    ForEach(Array(missing.enumerated()), id: \.element.id) { idx, status in
                        if idx > 0 { Divider().padding(.vertical, 6) }
                        SourceCardRow(status: status, coordinator: coordinator, indexer: indexer)
                    }
                }
            }
        }
    }
}

private struct SourceCardRow: View {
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
                    .frame(width: 28, height: 28)
                    .opacity(status.availability.canIndex ? 1.0 : 0.48)
            } else {
                Image(systemName: status.category.symbolName)
                    .font(.system(size: 15))
                    .frame(width: 28, height: 28)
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
                    } else if status.availability.isDisabledByLimitation {
                        StatusPill(
                            text: L10n.string("settings.source.limitation_badge", fallback: "Current Limitation"),
                            color: .secondary
                        )
                    }
                }

                Text(statusSubtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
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
                        .background(Color.primary.opacity(0.06))
                        .clipShape(Capsule())
                }

                Toggle("", isOn: Binding(
                    get: { status.isEnabled },
                    set: { coordinator.setSourceEnabled(status.id, enabled: $0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            } else if status.availability.isDisabledByLimitation {
                Toggle("", isOn: .constant(false))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(true)
            } else {
                Text(L10n.string("settings.source.unavailable", fallback: "Not Installed"))
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 2)
    }

    private var statusSubtitle: String {
        switch status.availability.state {
        case .available:
            if let appURL = status.availability.appURL {
                return PathUtilities.abbreviateHome(appURL.path)
            }
            if let cli = status.availability.cliExecutablePath {
                return PathUtilities.abbreviateHome(cli)
            }
            return L10n.string("settings.source.ready", fallback: "Ready")
        case .historyOnlyMissingBinary:
            return L10n.string(
                "settings.source.history_only",
                fallback: "Local history found, but App/CLI was not found in PATH"
            )
        case .unsupportedLimitation:
            if let key = status.availability.limitationReasonKey {
                return L10n.string(key, fallback: "Current limitation: session resume is not supported yet")
            }
            return L10n.string("limitation.resume_not_supported", fallback: "Current limitation: session resume is not supported yet")
        case .unavailable:
            return L10n.string("settings.source.not_detected", fallback: "Not detected on this Mac")
        }
    }
}

// MARK: - Reusable Chrome

private struct SettingsCard<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .padding(.leading, 4)

            content
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                )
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

private struct VisualEffectSidebarBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
