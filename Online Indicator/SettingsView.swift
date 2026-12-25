import SwiftUI
import AppKit

struct SettingsView: View {

    private enum Tab: String, CaseIterable, Identifiable {
        case general = "General", menuBar = "Menu Bar", monitoring = "Monitoring"
        var id: Self { self }
    }

    @State private var tab: Tab = .general

    /// Invokes Sparkle’s update UI (same as automatic checks, but immediate).
    var checkForSparkleUpdates: () -> Void = {}

    @State private var interval: Double = {
        let v = UserDefaults.standard.double(for: .refreshInterval)
        return v == 0 ? 30 : v
    }()
    @State private var intervalText    = ""
    @State private var intervalSaved   = false
    @State private var intervalInvalid = false
    @State private var pingURL         = ""
    @State private var pingURLSaved    = false
    @State private var pingURLInvalid  = false
    @State private var isLaunchEnabled = false
    @State private var loginItemError: String?

    @State private var showIconSetPicker = false
    @State private var selectedIconSetID: UUID?

    @AppStorage(UserDefaults.Key.showInternalIPv4.rawValue) private var showInternalIPv4 = true
    @AppStorage(UserDefaults.Key.showInternalIPv6.rawValue) private var showInternalIPv6 = true
    @AppStorage(UserDefaults.Key.notifyOnStatusChange.rawValue) private var notifyOnStatusChange = false
    @AppStorage(UserDefaults.Key.fetchExternalInfo.rawValue) private var fetchExternalInfo = true
    @AppStorage(UserDefaults.Key.runSpeedTests.rawValue) private var runSpeedTests = true
    @AppStorage(UserDefaults.Key.globalShortcutEnabled.rawValue) private var globalShortcutEnabled = false
    @State private var outages: [Outage] = []

    // MARK: - Icon set helpers

    private var currentIconSetName: String {
        iconSets.first { $0.id == selectedIconSetID }?.name ?? "Custom"
    }

    private func resolveSelectedSet() {
        let c = IconPreferences.slot(for: .connected).symbolName
        let b = IconPreferences.slot(for: .blocked).symbolName
        let n = IconPreferences.slot(for: .noNetwork).symbolName
        selectedIconSetID = iconSets.first {
            $0.connectedSymbol == c && $0.blockedSymbol == b && $0.noNetworkSymbol == n
        }?.id
    }

    private func applyIconSet(_ set: IconSet) {
        let (c, b, n) = set.toSlots()
        IconPreferences.save(c, for: .connected)
        IconPreferences.save(b, for: .blocked)
        IconPreferences.save(n, for: .noNetwork)
        selectedIconSetID = set.id
    }

    // MARK: - Body

    var body: some View {
        VStack(spacing: 0) {
        Picker("", selection: $tab) {
            ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .padding(.horizontal, 20)
        .padding(.top, 16)

        ScrollView {
            VStack(spacing: 24) {

                if tab == .general {
                    SettingsSection(title: "General") {
                        SettingsRow(
                            icon: "arrow.clockwise.circle.fill",
                            iconColor: .red,
                            title: "Launch at Login",
                            subtitle: "Opens automatically when your Mac starts up",
                            onTap: { isLaunchEnabled.toggle() }
                        ) {
                            Toggle("", isOn: $isLaunchEnabled)
                                .labelsHidden()
                                .onChange(of: isLaunchEnabled) { _, newValue in
                                    // Also fires when onAppear syncs the toggle or a failure reverts it;
                                    // only act on a real change, or a revert would retry the opposite call.
                                    guard newValue != LoginItemManager.shared.isEnabled() else { return }
                                    if let error = LoginItemManager.shared.setEnabled(newValue) {
                                        isLaunchEnabled = !newValue
                                        loginItemError = error.localizedDescription
                                    }
                                }
                        }

                        Divider().padding(.leading, 56)

                        SettingsRow(
                            icon: "arrow.down.circle.fill",
                            iconColor: .blue,
                            title: "Software Update",
                            subtitle: "Current: \(AppInfo.fullVersionString)"
                        ) {
                            Button("Check for Updates…") { checkForSparkleUpdates() }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }

                        Divider().padding(.leading, 56)

                        SettingsRow(
                            icon: "keyboard.fill",
                            iconColor: .gray,
                            title: "Keyboard Shortcut",
                            subtitle: "Press \(HotKey.openMenuDisplay) anywhere to open the menu",
                            onTap: { globalShortcutEnabled.toggle() }
                        ) {
                            Toggle("", isOn: $globalShortcutEnabled).labelsHidden()
                        }
                    }
                }

                if tab == .menuBar {
                    SettingsSection(title: "Menu Bar Icon") {
                        SettingsRow(
                            icon: "square.grid.2x2.fill",
                            iconColor: .purple,
                            title: "Icon Set",
                            subtitle: currentIconSetName
                        ) {
                            Button("Choose") { showIconSetPicker = true }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                        .sheet(isPresented: $showIconSetPicker) {
                            IconSetPickerView(selectedID: selectedIconSetID) { set in
                                applyIconSet(set)
                            }
                        }
                    }

                    SettingsSection(title: "Menu Options") {
                        SettingsRow(
                            icon: "network",
                            iconColor: .blue,
                            title: "Show Internal IPv4",
                            subtitle: "Display the internal IPv4 address in the menu",
                            onTap: { showInternalIPv4.toggle() }
                        ) {
                            Toggle("", isOn: $showInternalIPv4).labelsHidden()
                        }

                        Divider().padding(.leading, 56)

                        SettingsRow(
                            icon: "network",
                            iconColor: .indigo,
                            title: "Show Internal IPv6",
                            subtitle: "Display the internal IPv6 address in the menu",
                            onTap: { showInternalIPv6.toggle() }
                        ) {
                            Toggle("", isOn: $showInternalIPv6).labelsHidden()
                        }
                    }
                }

                if tab == .monitoring {
                    SettingsSection(title: "Alerts") {
                        SettingsRow(
                            icon: "bell.fill",
                            iconColor: .pink,
                            title: "Notify on Changes",
                            subtitle: "Alert when you go offline, come back online, or the VPN drops",
                            onTap: { notifyOnStatusChange.toggle() }
                        ) {
                            Toggle("", isOn: $notifyOnStatusChange)
                                .labelsHidden()
                                .onChange(of: notifyOnStatusChange) { _, on in
                                    if on { StatusNotifier.requestAuthorization() }
                                }
                        }
                }

                SettingsSection(title: "Connection Checks") {
                        SettingsRow(
                            icon: "clock.fill",
                            iconColor: .orange,
                            title: "Check Interval",
                            subtitle: "How often the app checks if you're connected"
                        ) {
                            HStack(spacing: 8) {
                                TextField("", text: $intervalText)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 56)
                                    .multilineTextAlignment(.trailing)
                                    .onChange(of: intervalText) { _, newValue in
                                        let digitsOnly = newValue.filter { $0.isNumber }
                                        if digitsOnly != newValue { intervalText = digitsOnly }
                                        if intervalInvalid { intervalInvalid = false }
                                    }

                                Text("sec")
                                    .foregroundStyle(.secondary)
                                    .font(.system(size: 12))

                                if intervalSaved {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.green)
                                        .font(.system(size: 16))
                                        .transition(.scale.combined(with: .opacity))
                                } else {
                                    Button("Apply") { applyInterval() }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                        .transition(.opacity.combined(with: .scale))
                                }
                            }
                            .animation(.easeInOut(duration: 0.18), value: intervalSaved)
                        }

                        if intervalInvalid {
                            HStack(spacing: 0) {
                                Spacer().frame(width: 56)
                                HStack(spacing: 4) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .font(.system(size: 9))
                                    Text("Minimum interval is 30 seconds")
                                        .font(.system(size: 10))
                                }
                                .foregroundStyle(.red)
                                .transition(.opacity.combined(with: .move(edge: .top)))
                                Spacer()
                            }
                            .padding(.bottom, 4)
                            .animation(.easeInOut(duration: 0.18), value: intervalInvalid)
                        }

                        HStack(spacing: 0) {
                            Spacer().frame(width: 56)
                            HStack(spacing: 6) {
                                ForEach([("30s", 30.0), ("1m", 60.0), ("2m", 120.0), ("5m", 300.0)], id: \.1) { lbl, val in
                                    Button {
                                        withAnimation(.easeInOut(duration: 0.15)) {
                                            interval        = val
                                            intervalText    = formatInterval(val)
                                            intervalInvalid = false
                                        }
                                    } label: {
                                        Text(lbl)
                                            .font(.system(size: 11, weight: .medium))
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 4)
                                            .background(
                                                RoundedRectangle(cornerRadius: 6)
                                                    .fill(interval == val
                                                          ? Color.accentColor.opacity(0.15)
                                                          : Color.primary.opacity(0.07))
                                            )
                                            .foregroundStyle(interval == val ? Color.accentColor : .secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            Spacer()
                        }
                        .padding(.vertical, 10)

                        Divider().padding(.leading, 56)

                        SettingsRow(
                            icon: "target",
                            iconColor: .green,
                            title: "Ping URL",
                            subtitle: "Addresses the app visits to test your connection. Separate up to \(ConnectivityChecker.maxTargets) with commas"
                        ) {
                            EmptyView()
                        }

                        HStack(spacing: 0) {
                            Spacer().frame(width: 56)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 8) {
                                    TextField(ConnectivityChecker.defaultURLString, text: $pingURL)
                                        .textFieldStyle(.roundedBorder)
                                        .font(.system(size: 12, design: .monospaced))
                                        .onChange(of: pingURL) { _, _ in pingURLInvalid = false }

                                    if pingURLSaved {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(.green)
                                            .font(.system(size: 16))
                                            .transition(.scale.combined(with: .opacity))
                                    } else {
                                        Button("Apply") { applyPingURL() }
                                            .buttonStyle(.bordered)
                                            .controlSize(.small)
                                            .transition(.opacity.combined(with: .scale))
                                    }
                                }
                                .animation(.easeInOut(duration: 0.18), value: pingURLSaved)

                                if pingURLInvalid {
                                    HStack(spacing: 4) {
                                        Image(systemName: "exclamationmark.triangle.fill")
                                            .font(.system(size: 9))
                                        Text("Enter valid http(s) URLs, up to \(ConnectivityChecker.maxTargets)")
                                            .font(.system(size: 10))
                                    }
                                    .foregroundStyle(.red)
                                    .transition(.opacity.combined(with: .move(edge: .top)))
                                }
                            }
                            .padding(.trailing, 18)
                            .animation(.easeInOut(duration: 0.18), value: pingURLInvalid)
                        }
                        .padding(.bottom, 4)

                        HStack(spacing: 0) {
                            Spacer().frame(width: 56)
                            Button("Restore Default") { restoreDefaultPingURL() }
                                .buttonStyle(.plain)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .disabled(pingURL.isEmpty)
                                .opacity(pingURL.isEmpty ? 0.4 : 1)
                            Spacer()
                        }
                        .padding(.bottom, 12)
                    }

                    SettingsSection(title: "Online Lookups") {
                        SettingsRow(
                            icon: "globe",
                            iconColor: .blue,
                            title: "External IP & ISP",
                            subtitle: "Ask ipify.org and ipinfo.io for your public IP and provider when the menu opens",
                            onTap: { fetchExternalInfo.toggle() }
                        ) {
                            Toggle("", isOn: $fetchExternalInfo)
                                .labelsHidden()
                        }

                        Divider().padding(.leading, 56)

                        SettingsRow(
                            icon: "speedometer",
                            iconColor: .purple,
                            title: "Speed Tests",
                            subtitle: "Download and upload tests against Cloudflare, about 30 MB per run. Skipped automatically on hotspots and Low Data Mode",
                            onTap: { runSpeedTests.toggle() }
                        ) {
                            Toggle("", isOn: $runSpeedTests)
                                .labelsHidden()
                                .onChange(of: runSpeedTests) { _, on in
                                    if !on { AppState.shared.stopSpeedTests() }
                                }
                        }
                    }

                    SettingsSection(title: "Outage History") {
                        if outages.isEmpty {
                            Text("No outages recorded yet")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(14)
                        } else {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(Array(outages.enumerated()), id: \.offset) { _, outage in
                                    Text(ConnectionHistory.describe(outage))
                                        .font(.system(size: 12, design: .monospaced))
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)

                            Divider()

                            HStack {
                                Text("Outages of \(Int(ConnectionHistory.minimumOutage)) s or more; the last \(ConnectionHistory.maxOutages) are kept")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button("Clear") {
                                    ConnectionHistory.shared.clear()
                                    outages = []
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                        }
                    }
                }

                footerView
            }
            .padding(20)
        }
        }
        .frame(width: 440)
        .scrollContentBackground(.hidden)
        .background(Color(.windowBackgroundColor))
        .onAppear {
            isLaunchEnabled = LoginItemManager.shared.isEnabled()
            intervalText    = formatInterval(interval)
            pingURL         = UserDefaults.standard.string(for: .pingURL) ?? ""
            outages         = ConnectionHistory.shared.outages
            resolveSelectedSet()
        }
        .onReceive(NotificationCenter.default.publisher(for: .settingsWindowDidBecomeKey)) { _ in
            isLaunchEnabled = LoginItemManager.shared.isEnabled()
            outages         = ConnectionHistory.shared.outages
            resolveSelectedSet()
        }
        .alert("Launch at Login Failed", isPresented: Binding(
            get: { loginItemError != nil },
            set: { if !$0 { loginItemError = nil } }
        )) {
            Button("OK", role: .cancel) { loginItemError = nil }
        } message: {
            if let msg = loginItemError { Text(msg) }
        }
    }

    // MARK: - Shared footer

    private var footerView: some View {
        HStack(spacing: 4) {
            Text(AppInfo.appName)
            Text("·")
            Text(AppInfo.fullVersionString)
        }
        .font(.system(size: 11))
        .foregroundStyle(.tertiary)
        .padding(.bottom, 4)
    }

    // MARK: - Saved feedback helper

    /// Briefly shows a ✓ confirmation by flipping `binding` to true, then back to false after `duration` seconds.
    private func showSavedFeedback(_ binding: Binding<Bool>, duration: Double = 2) {
        withAnimation { binding.wrappedValue = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
            withAnimation { binding.wrappedValue = false }
        }
    }

    // MARK: - Interval helpers

    private func formatInterval(_ v: Double) -> String {
        v.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(v)) : String(v)
    }

    private func applyInterval() {
        let value = Double(intervalText) ?? 0
        guard value >= 30 else {
            withAnimation { intervalInvalid = true }
            return
        }
        intervalInvalid = false
        interval        = value
        UserDefaults.standard.set(value, for: .refreshInterval)
        AppState.shared.restart()
        showSavedFeedback($intervalSaved)
    }

    // MARK: - Ping URL helpers

    private func applyPingURL() {
        let targets = ConnectivityChecker.parseTargets(pingURL)
        if !targets.allSatisfy({ ConnectivityChecker.isValidTarget($0) }) || targets.count > ConnectivityChecker.maxTargets {
            withAnimation { pingURLInvalid = true }
            return
        }
        pingURLInvalid = false
        if targets.isEmpty {
            UserDefaults.standard.removeObject(for: .pingURL)
        } else {
            let joined = targets.joined(separator: ", ")
            UserDefaults.standard.set(joined, for: .pingURL)
            pingURL = joined
        }
        AppState.shared.restart()
        showSavedFeedback($pingURLSaved)
    }

    private func restoreDefaultPingURL() {
        UserDefaults.standard.removeObject(for: .pingURL)
        AppState.shared.restart()
        withAnimation { pingURL = "" }
        showSavedFeedback($pingURLSaved)
    }

}

// MARK: - Section container

private struct SettingsSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                content
            }
            .background(Color(.quaternarySystemFill))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
            )
        }
    }
}

// MARK: - Reusable row

private struct SettingsRow<Control: View>: View {
    let icon: String
    let iconColor: Color
    let title: String
    let subtitle: String
    var onTap: (() -> Void)? = nil
    @ViewBuilder let control: Control

    @State private var isHovered = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 7)
                    .fill(iconColor)
                    .frame(width: 30, height: 30)
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            control
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(onTap != nil && isHovered ? Color.primary.opacity(0.04) : Color.clear)
        .contentShape(Rectangle())
        .onHover { hovering in
            if onTap != nil { isHovered = hovering }
        }
        .onTapGesture { onTap?() }
    }
}
