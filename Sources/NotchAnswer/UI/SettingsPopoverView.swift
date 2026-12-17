import AppKit
import NotchAnswerCore
import Observation
import ServiceManagement
import SwiftUI

/// Transient popover state. Kept in an `@Observable` model rather than
/// `@State` so the app builds with either Xcode or the Command Line Tools
/// (recent SDKs implement `@State` as a macro whose plugin only ships in Xcode).
@MainActor
@Observable
final class SettingsViewState {
    var keyDraft = ""
    var keyMessage: String?
    /// `nil` while checking with ScreenCaptureKit.
    var hasScreenAccess: Bool?

    func refreshScreenAccess() {
        Task { hasScreenAccess = await SilentCaptureService.checkAccess() }
    }

    // Launch at login (SMAppService, macOS 13+): the system owns the state.
    var launchAtLogin = SMAppService.mainApp.status == .enabled
    var loginItemNeedsApproval = SMAppService.mainApp.status == .requiresApproval
    var loginItemError: String?

    func refreshLoginItem() {
        launchAtLogin = SMAppService.mainApp.status == .enabled
        loginItemNeedsApproval = SMAppService.mainApp.status == .requiresApproval
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        loginItemError = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            loginItemError = AppLocation.isInApplicationsFolder
                ? "Couldn't change login item"
                : "Move NotchAnswer to Applications first"
        }
        refreshLoginItem()
    }
}

struct SettingsPopoverView: View {
    @Bindable var settings: AppSettings
    @Bindable var state: SettingsViewState
    let actions: SettingsActions

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            Divider()
            providerSection
            Divider()
            behaviourSection
            Divider()
            permissionRow
            footer
        }
        // Compact, menu-bar-extra density: small system controls throughout.
        .controlSize(.small)
        .font(.callout)
        .padding(10)
        .frame(width: 272)
        .onChange(of: settings.isActive) { actions.applyHotKey() }
        .onChange(of: settings.hotKey) { actions.applyHotKey() }
        .onChange(of: settings.provider) {
            state.keyDraft = ""
            state.keyMessage = nil
            Task { await settings.loadAPIKeys() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            state.refreshScreenAccess()
        }
        .onAppear {
            state.refreshScreenAccess()
            state.refreshLoginItem()
            // Opening Settings is user-initiated, so a one-time Keychain prompt
            // here is fine; the hot key itself never reads the Keychain.
            if settings.provider.usesAPIKey && !settings.isAPIKeyReady(for: settings.provider) {
                Task { await settings.loadAPIKeys() }
            }
        }
    }

    // MARK: Sections

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("NotchAnswer").font(.callout.weight(.semibold))
                Text(settings.isActive ? "Press \(settings.hotKey.displayName) to answer" : "Paused")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let last = settings.lastAnswer {
                    Text("Last answer: \(last.text) · \(last.date.formatted(date: .omitted, time: .shortened))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .help("Kept in memory only; cleared when NotchAnswer quits")
                }
            }
            Spacer()
            Toggle("Active", isOn: $settings.isActive)
                .toggleStyle(.switch)
                .labelsHidden()
        }
    }

    private var providerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Provider", selection: $settings.provider) {
                ForEach(ProviderKind.allCases) { kind in
                    Text(kind.displayName).tag(kind)
                }
            }

            LabeledContent("Model") {
                TextField("Model ID", text: $settings.currentModel)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.caption, design: .monospaced))
            }

            if settings.provider.hasEditableEndpoint {
                LabeledContent("Endpoint") {
                    TextField("http://…/v1/chat/completions", text: $settings.currentEndpoint)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.caption, design: .monospaced))
                }
            }

            if settings.provider.usesAPIKey {
                apiKeyRow
            } else {
                Text("Diagram questions need a vision model (e.g. gemma3:4b).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var apiKeyRow: some View {
        let stored = settings.hasAPIKey(for: settings.provider)
        let ready = settings.isAPIKeyReady(for: settings.provider)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                SecureField(stored ? "Saved in Keychain" : "API key", text: $state.keyDraft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(saveKey)
                Button("Save", action: saveKey)
                    .disabled(state.keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if stored {
                    Button(role: .destructive) {
                        do {
                            try settings.removeAPIKey(for: settings.provider)
                            state.keyMessage = "Key removed"
                        } catch {
                            state.keyMessage = "Keychain error"
                        }
                    } label: {
                        Image(systemName: "trash")
                    }
                    .help("Remove key from Keychain")
                }
            }
            HStack(spacing: 6) {
                Text(state.keyMessage ?? keyStatus(stored: stored, ready: ready))
                    .font(.caption)
                    .foregroundStyle(ready ? Color.green : (stored ? Color.orange : Color.secondary))
                if stored && !ready {
                    Button("Unlock") { Task { await settings.loadAPIKeys() } }
                        .controlSize(.small)
                        .help("Allow NotchAnswer to read its key from the Keychain (choose Always Allow)")
                }
                if !stored, let link = settings.provider.apiKeyPage {
                    Spacer()
                    Link("Get a key ↗", destination: link).font(.caption)
                }
            }
        }
    }

    private var behaviourSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Hotkey", selection: $settings.hotKey) {
                ForEach(HotKeyPreset.allCases) { preset in
                    Text(preset.displayName).tag(preset)
                }
            }
            Picker("Auto-hide", selection: $settings.autoHideSeconds) {
                ForEach(AppSettings.autoHideChoices, id: \.self) { seconds in
                    Text("\(Int(seconds)) s").tag(seconds)
                }
            }
            Toggle("Open at login", isOn: Binding(
                get: { state.launchAtLogin },
                set: { state.setLaunchAtLogin($0) }
            ))
            if state.loginItemNeedsApproval {
                HStack(spacing: 6) {
                    Text("Allow it in Login Items").font(.caption).foregroundStyle(.secondary)
                    Button("Open…") { SMAppService.openSystemSettingsLoginItems() }
                        .controlSize(.small)
                }
            } else if let error = state.loginItemError {
                Text(error).font(.caption).foregroundStyle(.orange)
            }
        }
    }

    private var permissionRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                switch state.hasScreenAccess {
                case .some(true):
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.green)
                    Text("Screen Recording allowed")
                case .some(false):
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.orange)
                    Text("Screen Recording needed")
                case .none:
                    ProgressView().controlSize(.small)
                    Text("Checking Screen Recording…")
                }
                Spacer()
                if state.hasScreenAccess == false {
                    Button("Fix…") { actions.fixScreenAccess() }
                        .help("Clear the old permission record and ask macOS again")
                    Button("Restart") { actions.restart() }
                        .help("Quit and reopen NotchAnswer so a new permission applies")
                }
            }
            if state.hasScreenAccess == false {
                Text("Click Fix…, turn NotchAnswer on in the list that opens, then click Restart.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var footer: some View {
        HStack {
            Button("Test HUD") { actions.testHUD() }
            Spacer()
            Button("Quit") { actions.quit() }
                .keyboardShortcut("q")
                .help("Quit NotchAnswer")
        }
    }

    private func keyStatus(stored: Bool, ready: Bool) -> String {
        if ready { return "Key stored in macOS Keychain · ready" }
        if stored { return "Key stored · needs Keychain access (choose Always Allow)" }
        return "No key stored"
    }

    // MARK: Actions

    private func saveKey() {
        let value = state.keyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        do {
            try settings.setAPIKey(value, for: settings.provider)
            state.keyDraft = ""
            state.keyMessage = "Saved to Keychain ✓"
        } catch {
            state.keyMessage = "Keychain error"
        }
    }
}
