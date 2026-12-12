import AppKit
import OmniHistoryCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var coordinator: SyncCoordinator
    let indexer: SpotlightIndexer
    @Binding var launchAtLogin: Bool

    var body: some View {
        TabView {
            GeneralSettingsTab(coordinator: coordinator, launchAtLogin: $launchAtLogin)
                .tabItem {
                    Label(
                        L10n.string("settings.tab.general", fallback: "General"),
                        systemImage: "gearshape"
                    )
                }

            SourceListTab(category: .editor, coordinator: coordinator, indexer: indexer)
                .tabItem {
                    Label(SourceCategory.editor.localizedTitle, systemImage: SourceCategory.editor.symbolName)
                }

            SourceListTab(category: .codingAgent, coordinator: coordinator, indexer: indexer)
                .tabItem {
                    Label(SourceCategory.codingAgent.localizedTitle, systemImage: SourceCategory.codingAgent.symbolName)
                }

            SourceListTab(category: .sshHost, coordinator: coordinator, indexer: indexer)
                .tabItem {
                    Label(SourceCategory.sshHost.localizedTitle, systemImage: SourceCategory.sshHost.symbolName)
                }
        }
        .padding(14)
        .frame(width: 580, height: 460)
    }
}

private struct GeneralSettingsTab: View {
    @ObservedObject var coordinator: SyncCoordinator
    @Binding var launchAtLogin: Bool

    var body: some View {
        Form {
            Section(L10n.string("settings.general.terminal_section", fallback: "CLI & SSH Launch")) {
                Picker(
                    L10n.string("settings.general.preferred_terminal", fallback: "Preferred Terminal"),
                    selection: Binding(
                        get: { coordinator.activeTerminal.id },
                        set: { coordinator.setPreferredTerminal(id: $0) }
                    )
                ) {
                    ForEach(coordinator.terminals.filter(\.isInstalled)) { terminal in
                        Text(terminal.displayName).tag(terminal.id)
                    }
                }
                Text(L10n.string(
                    "settings.general.terminal_help",
                    fallback: "Used when resuming CLI coding agents or connecting to SSH hosts from Spotlight."
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Section(L10n.string("settings.general.limits_section", fallback: "Max Indexed Items per Source")) {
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

            Section(L10n.string("settings.general.app_section", fallback: "Application")) {
                Toggle(
                    L10n.string("menu.action.launch_at_login", fallback: "Launch at Login"),
                    isOn: $launchAtLogin
                )

                HStack {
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

                    if coordinator.isSyncing {
                        ProgressView().controlSize(.small)
                    } else {
                        Text(L10n.format(
                            "settings.general.total_indexed",
                            fallback: "%d items indexed",
                            coordinator.totalIndexedCount
                        ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct SourceListTab: View {
    let category: SourceCategory
    @ObservedObject var coordinator: SyncCoordinator
    let indexer: SpotlightIndexer

    var body: some View {
        let items = coordinator.statuses(for: category)
        let availableItems = items.filter { $0.availability.canIndex }
        let unavailableItems = items.filter { !$0.availability.canIndex }

        List {
            if !availableItems.isEmpty {
                Section(L10n.string("settings.sources.detected", fallback: "Detected")) {
                    ForEach(availableItems) { status in
                        SourceRow(status: status, coordinator: coordinator, indexer: indexer)
                    }
                }
            }

            if !unavailableItems.isEmpty {
                Section(L10n.string("settings.sources.not_installed", fallback: "Not Installed")) {
                    ForEach(unavailableItems) { status in
                        SourceRow(status: status, coordinator: coordinator, indexer: indexer)
                    }
                }
            }
        }
        .listStyle(.inset(alternatesRowBackgrounds: true))
    }
}

private struct SourceRow: View {
    let status: SourceStatus
    @ObservedObject var coordinator: SyncCoordinator
    let indexer: SpotlightIndexer

    var body: some View {
        HStack(spacing: 10) {
            if let nsImage = indexer.resolveIconImage(
                appURL: status.availability.appURL,
                bundledIconName: status.bundledIconName
            ) {
                Image(nsImage: nsImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 24, height: 24)
                    .opacity(status.availability.canIndex ? 1.0 : 0.45)
            } else {
                Image(systemName: status.category.symbolName)
                    .frame(width: 24, height: 24)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(status.displayName)
                        .fontWeight(.medium)
                        .foregroundStyle(status.availability.canIndex ? .primary : .secondary)

                    if status.availability.isMissingBinary {
                        Text(L10n.string("spotlight.missing_binary_badge", fallback: "App/CLI Missing"))
                            .font(.caption2)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.orange.opacity(0.18))
                            .foregroundStyle(.orange)
                            .clipShape(Capsule())
                    }
                }

                Text(statusSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer()

            if status.availability.canIndex {
                if status.isEnabled {
                    Text("\(status.indexedCount)")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }

                Toggle("", isOn: Binding(
                    get: { status.isEnabled },
                    set: { coordinator.setSourceEnabled(status.id, enabled: $0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            } else {
                Text(L10n.string("settings.source.unavailable", fallback: "Not Installed"))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 3)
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
        case .unavailable:
            return L10n.string(
                "settings.source.not_detected",
                fallback: "Not detected on this Mac"
            )
        }
    }
}
