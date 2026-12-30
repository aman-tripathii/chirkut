import AppKit
import MediaKit
import NotchShell
import SwiftUI

/// Paired headphones: the connected ones with their batteries, the others a click away.
struct HomeHeadphones: View {
    let store: Headphones

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if store.devices.isEmpty {
                Image(systemName: "headphones").font(.island(20)).foregroundStyle(.white.opacity(0.45))
                Text(store.isLoaded ? "No headphones" : "Looking…").font(.island(14, weight: .semibold)).foregroundStyle(.white)
                if store.isLoaded { Text("Pair some in Bluetooth settings and they show here.").font(.island(12)).foregroundStyle(.white.opacity(0.5)) }
            } else {
                ScrollView {
                    VStack(spacing: 4) { ForEach(store.devices) { row($0) } }
                }
                .scrollIndicators(.never)
                if let note = store.note {
                    Button { if store.needsPermission { openBluetoothPrivacy() } } label: {
                        Text(note).font(.island(11)).foregroundStyle(.orange).lineLimit(1).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).disabled(!store.needsPermission)
                    .help(store.needsPermission ? "Open System Settings" : note)
                    .accessibilityIdentifier("home-headphones-note")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: store.devices.isEmpty ? .leading : .topLeading)
        .task {
            while !Task.isCancelled {
                await store.refresh()
                try? await Task.sleep(for: .seconds(20))
            }
        }
        .accessibilityIdentifier("home-headphones")
    }

    private func row(_ device: BluetoothDevice) -> some View {
        let waiting = store.connecting == device.id
        return Button { Task { await store.choose(device.id) } } label: {
            HStack(spacing: 9) {
                Image(systemName: device.symbol).font(.island(16, weight: .medium)).foregroundStyle(.white.opacity(device.connected ? 1 : 0.5))
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(device.name).font(.island(13, weight: .semibold)).foregroundStyle(.white.opacity(device.connected ? 1 : 0.65)).lineLimit(1)
                    if !device.parts.isEmpty {
                        HStack(spacing: 8) { ForEach(device.parts, id: \.label) { level($0.percent, $0.label) } }
                    }
                }
                Spacer(minLength: 4)
                if waiting {
                    ProgressView().controlSize(.mini).tint(.white)
                } else if !device.connected {
                    Text("Connect").font(.island(11, weight: .semibold)).foregroundStyle(Color.agentAccent)
                        .padding(.horizontal, 9).frame(height: 22).background(Capsule().fill(Color.agentAccent.opacity(0.18))).fixedSize()
                } else if device.parts.isEmpty, let main = device.main {
                    level(main, nil)
                }
            }
            .frame(height: device.parts.isEmpty ? 30 : 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .disabled(!device.isAudio || store.connecting != nil)
        .help(!device.isAudio ? device.name : device.connected ? "Play the sound on \(device.name)" : "Connect \(device.name)")
        .accessibilityLabel(spoken(device))
        .accessibilityIdentifier("home-headphones-device")
    }

    private func level(_ percent: Int, _ label: String?) -> some View {
        HStack(spacing: 3) {
            if let label { Text(label).foregroundStyle(.white.opacity(0.45)) }
            Text("\(percent)%").foregroundStyle(percent < 20 ? Color.orange : .white.opacity(0.85)).monospacedDigit()
        }
        .font(.island(11, weight: .semibold, design: .rounded)).lineLimit(1).fixedSize()
    }

    private func spoken(_ device: BluetoothDevice) -> String {
        guard device.connected else { return "Connect \(device.name)" }
        let names = ["L": "left", "R": "right", "Case": "case"]
        let levels = device.parts.isEmpty ? device.main.map { ["battery \($0) percent"] } ?? [] : device.parts.map { "\(names[$0.label] ?? $0.label) \($0.percent) percent" }
        return ([device.name, "connected"] + levels).joined(separator: ", ")
    }

    private func openBluetoothPrivacy() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth") { NSWorkspace.shared.open(url) }
    }
}
