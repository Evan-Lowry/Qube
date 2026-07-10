//
//  ContentView.swift
//  Qube
//

import Combine
import SwiftUI

struct ContentView: View {
    @StateObject private var cube = QubeBluetoothManager()
    @State private var isRunning = false
    @State private var elapsed: TimeInterval = 0
    @State private var startedAt: Date?

    private let ticker = Timer.publish(every: 0.01, on: .main, in: .common).autoconnect()

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                connectionRow
                    .padding(.horizontal, 24)
                    .padding(.top, 16)

                Spacer()

                Text(isRunning ? "SOLVING" : "READY")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .tracking(1.2)

                Text(formattedTime)
                    .font(.system(size: 72, weight: .medium, design: .rounded).monospacedDigit())
                    .contentTransition(.numericText())
                    .minimumScaleFactor(0.6)
                    .padding(.top, 8)

                Text(cube.statusMessage)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.top, 16)

                Spacer()

                Button(action: toggleTimer) {
                    Text(isRunning ? "Stop solve" : "Start solve")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 18)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .tint(isRunning ? .red : .accentColor)
                .padding(.horizontal, 24)
                .padding(.bottom, 12)

                Button("Reset", action: resetTimer)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 24)
            }
            .navigationTitle("Qube")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button(cube.isScanning ? "Stop scanning" : "Find my cube") {
                            cube.isScanning ? cube.stopScanning() : cube.startScanning()
                        }

                        if cube.connectedCube != nil {
                            Button("Disconnect", role: .destructive) {
                                cube.disconnect()
                            }
                        }
                    } label: {
                        Image(systemName: cube.connectionSymbol)
                            .symbolRenderingMode(.hierarchical)
                    }
                    .accessibilityLabel("Cube connection")
                }
            }
            .sheet(item: $cube.presentedDevice) { device in
                DevicePicker(device: device, manager: cube)
                    .presentationDetents([.medium])
            }
        }
        .onReceive(ticker) { date in
            guard let startedAt else { return }
            elapsed = date.timeIntervalSince(startedAt)
        }
    }

    private var connectionRow: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(cube.connectionColor)
                .frame(width: 8, height: 8)
            Text(cube.connectionTitle)
                .font(.subheadline.weight(.medium))
            Spacer()
            if cube.isScanning {
                ProgressView()
                    .controlSize(.small)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var formattedTime: String {
        String(format: "%02d:%05.2f", Int(elapsed) / 60, elapsed.truncatingRemainder(dividingBy: 60))
    }

    private func toggleTimer() {
        if isRunning {
            elapsed = Date().timeIntervalSince(startedAt ?? Date())
            startedAt = nil
        } else {
            startedAt = Date().addingTimeInterval(-elapsed)
        }
        isRunning.toggle()
    }

    private func resetTimer() {
        isRunning = false
        startedAt = nil
        elapsed = 0
    }
}

private struct DevicePicker: View {
    let device: QubeBluetoothManager.DiscoveredCube
    @ObservedObject var manager: QubeBluetoothManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Image(systemName: "cube.transparent")
                    .font(.system(size: 44))
                    .foregroundStyle(.tint)
                Text(device.name)
                    .font(.title3.weight(.semibold))
                Text("Nearby GAN smart cube")
                    .foregroundStyle(.secondary)
                Button("Connect") {
                    manager.connect(to: device)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
            .padding(32)
            .navigationTitle("Cube found")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

#Preview {
    ContentView()
}
