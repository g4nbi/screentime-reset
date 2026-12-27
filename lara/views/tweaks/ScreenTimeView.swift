import SwiftUI

struct ScreenTimeView: View {
    @ObservedObject var mgr: laramgr
    @AppStorage("lara.screentime.disabled") private var screenTimeDisabled: Bool = false
    @State private var killScreenTimeAgent: Bool = true
    @State private var killUsageTrackingAgent: Bool = true
    @State private var killHomed: Bool = false
    @State private var killFamilycircled: Bool = false
    @State private var isWorking: Bool = false
    @State private var lastResult: String? = nil

    private var backupExists: Bool {
        FileManager.default.fileExists(atPath: "/var/mobile/Library/Preferences/com.apple.ScreenTimeAgent.plist.bak")
    }

    var body: some View {
        List {
            Section(header: HeaderLabel(text: "Status", icon: "hourglass")) {
                HStack {
                    Text("Screen Time")
                    Spacer()
                    Text(screenTimeDisabled ? "Disabled" : "Enabled")
                        .foregroundColor(screenTimeDisabled ? .red : .green)
                        .monospaced()
                }
                HStack {
                    Text("Preferences backup")
                    Spacer()
                    Text(backupExists ? "Found" : "Not found")
                        .foregroundColor(backupExists ? .green : .secondary)
                        .monospaced()
                }
            }

            Section(
                header: HeaderLabel(text: "Daemons", icon: "gearshape.2"),
                footer: Text("Select which daemons to disable. ScreenTimeAgent and UsageTrackingAgent are the minimum required to fully disable Screen Time.")
            ) {
                Toggle("ScreenTimeAgent", isOn: $killScreenTimeAgent)
                    .disabled(isWorking || screenTimeDisabled)
                Toggle("UsageTrackingAgent", isOn: $killUsageTrackingAgent)
                    .disabled(isWorking || screenTimeDisabled)
                Toggle("Homed", isOn: $killHomed)
                    .disabled(isWorking || screenTimeDisabled)
                Toggle("Familycircled", isOn: $killFamilycircled)
                    .disabled(isWorking || screenTimeDisabled)
            }

            Section(
                header: HeaderLabel(text: "Actions", icon: "wrench.and.screwdriver"),
                footer: Text("Kills selected daemons, removes Screen Time preferences, and marks them as disabled in launchd's disabled.plist. A reboot is required for changes to take effect.")
            ) {
                Button {
                    applyDisable()
                } label: {
                    if isWorking && !screenTimeDisabled {
                        HStack {
                            Text("Disabling…")
                            Spacer()
                            ProgressView()
                        }
                    } else {
                        Text("Disable Screen Time")
                    }
                }
                .disabled(isWorking || screenTimeDisabled)

                Button {
                    applyEnable()
                } label: {
                    if isWorking && screenTimeDisabled {
                        HStack {
                            Text("Enabling…")
                            Spacer()
                            ProgressView()
                        }
                    } else {
                        Text("Enable Screen Time")
                    }
                }
                .disabled(isWorking || !screenTimeDisabled)
            }
        }
        .navigationTitle("Screen Time")
        .onAppear {
            if !screenTimeDisabled {
                syncStateFromPlist()
            }
        }
        .alert("Result", isPresented: .constant(lastResult != nil)) {
            Button("OK") { lastResult = nil }
        } message: {
            Text(lastResult ?? "")
        }
    }

    private func syncStateFromPlist() {
        DispatchQueue.global(qos: .userInitiated).async {
            let plistPath = "/private/var/db/com.apple.xpc.launchd/disabled.plist"
            let daemonLabels = [
                "com.apple.ScreenTimeAgent",
                "com.apple.UsageTrackingAgent",
            ]
            guard let data = NSData(contentsOfFile: plistPath) as Data?,
                  let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
                return
            }
            let allDisabled = daemonLabels.allSatisfy { (plist[$0] as? Bool) == true }
            if allDisabled {
                DispatchQueue.main.async {
                    screenTimeDisabled = true
                }
            }
        }
    }

    private func applyDisable() {
        isWorking = true
        let agent = killScreenTimeAgent
        let usage = killUsageTrackingAgent
        let homed = killHomed
        let family = killFamilycircled
        DispatchQueue.global(qos: .userInitiated).async {
            let ok = screentime_disable(agent, usage, homed, family)
            DispatchQueue.main.async {
                isWorking = false
                if ok {
                    screenTimeDisabled = true
                    lastResult = "Screen Time disabled. Reboot to apply."
                } else {
                    lastResult = "Operation failed. Check logs for details."
                }
            }
        }
    }

    private func applyEnable() {
        isWorking = true
        DispatchQueue.global(qos: .userInitiated).async {
            let ok = screentime_enable()
            DispatchQueue.main.async {
                isWorking = false
                if ok {
                    screenTimeDisabled = false
                    lastResult = "Screen Time enabled. Reboot to apply."
                } else {
                    lastResult = "Operation failed. Check logs for details."
                }
            }
        }
    }
}

// MARK: - Screen Time Reset (main screen of this fork)

struct STResetView: View {
    @EnvironmentObject private var mgr: laramgr
    @State private var isWorking = false
    @State private var stage = ""
    @State private var confirmReset = false
    @State private var resultTitle = ""
    @State private var resultMessage: String? = nil
    @State private var showResult = false

    var body: some View {
        NavigationStack {
            List {
                Section(
                    header: HeaderLabel(text: "Prerequisites", icon: "checklist"),
                    footer: Text("The reset needs kernel read/write and the sandbox escape so the app can delete Screen Time's database. Tap Run Exploit / Escape Sandbox, or just tap Reset and the app will do it for you.")
                ) {
                    statusRow("Kernel R/W", ok: mgr.dsready, running: mgr.dsrunning)
                    statusRow("Sandbox escape", ok: mgr.sbxready, running: mgr.sbxrunning)
                    if !mgr.dsready {
                        Button("Run Exploit") {
                            offsets_init()
                            mgr.run()
                        }
                        .disabled(mgr.dsrunning || isWorking)
                    }
                    if mgr.dsready && !mgr.sbxready {
                        Button("Escape Sandbox") {
                            mgr.sbxescape()
                        }
                        .disabled(mgr.sbxrunning || isWorking)
                    }
                }

                Section(
                    header: HeaderLabel(text: "Reset Screen Time", icon: "clock.arrow.circlepath"),
                    footer: Text("Deletes the Screen Time usage database (all history, limits, downtime and Screen Time settings), the Screen Time agent preferences and caches. Reboot is required. This is permanent — there is no backup.")
                ) {
                    Button(role: .destructive) {
                        confirmReset = true
                    } label: {
                        HStack {
                            Text("Reset Screen Time Data")
                            Spacer()
                            if isWorking { ProgressView() }
                        }
                    }
                    .disabled(isWorking || mgr.dsrunning || mgr.sbxrunning)
                }

                if isWorking || !stage.isEmpty {
                    Section(header: HeaderLabel(text: "Status", icon: "info.circle")) {
                        Text(stage.isEmpty ? "Working…" : stage)
                            .font(.footnote)
                            .monospaced()
                            .foregroundColor(.secondary)
                    }
                }

                Section(header: HeaderLabel(text: "Notes", icon: "exclamationmark.triangle")) {
                    Text("1. Turn OFF Settings → Screen Time → Share Across Devices before resetting, otherwise the history can come back from iCloud.")
                    Text("2. After the reset succeeds, reboot the iPhone (power off → on). Screen Time rebuilds a fresh store on boot.")
                    Text("3. Re-enable App & Website Activity in Settings → Screen Time if it is off.")
                }
                .font(.footnote)
                .foregroundColor(.secondary)
            }
            .navigationTitle("ST Reset")
            .confirmationDialog("Reset Screen Time data?", isPresented: $confirmReset, titleVisibility: .visible) {
                Button("Reset Now", role: .destructive) { runReset() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This permanently deletes all Screen Time history and settings on this device. Reboot is required afterwards.")
            }
            .alert(resultTitle, isPresented: $showResult) {
                Button("OK") {}
            } message: {
                Text(resultMessage ?? "")
            }
        }
    }

    private func statusRow(_ title: String, ok: Bool, running: Bool) -> some View {
        HStack {
            Text(title)
            Spacer()
            if ok {
                Image(systemName: "checkmark.circle").foregroundColor(.green)
            } else if running {
                ProgressView()
            } else {
                Image(systemName: "xmark.circle").foregroundColor(.secondary)
            }
        }
    }

    private func finish(_ title: String, _ message: String) {
        isWorking = false
        stage = ""
        resultTitle = title
        resultMessage = message
        showResult = true
    }

    private func runReset() {
        isWorking = true
        stage = "Preparing…"
        if !mgr.dsready {
            stage = "Running exploit… (this can take a minute)"
            offsets_init()
            mgr.run { ok in
                guard ok else {
                    finish("Reset failed", "The exploit did not succeed. Open the Logs tab, check the error, and try again.")
                    return
                }
                continueAfterExploit()
            }
        } else {
            continueAfterExploit()
        }
    }

    private func continueAfterExploit() {
        if mgr.sbxready {
            performReset()
            return
        }
        stage = "Escaping sandbox…"
        mgr.sbxescape { ok in
            guard ok else {
                finish("Reset failed", "Sandbox escape failed. Open the Logs tab, check the (sbx) lines, and try again.")
                return
            }
            performReset()
        }
    }

    private func performReset() {
        stage = "Deleting Screen Time data…"
        DispatchQueue.global(qos: .userInitiated).async {
            let ok = streset_run()
            DispatchQueue.main.async {
                if ok {
                    finish("Reset done", "Screen Time data was deleted. Reboot the iPhone now (power off → on). After boot, open Settings → Screen Time and turn App & Website Activity back on if needed.")
                } else {
                    finish("Reset incomplete", "Some Screen Time files could not be deleted or were recreated by a running agent. Reboot the iPhone now and run the reset again if Screen Time still shows old data. See the Logs tab for the [ST-RESET] lines.")
                }
            }
        }
    }
}
