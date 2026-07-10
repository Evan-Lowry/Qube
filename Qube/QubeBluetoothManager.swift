//
//  QubeBluetoothManager.swift
//  Qube
//
//  The GAN356 i Carry E uses a proprietary BLE protocol. This class intentionally
//  stops at reliable discovery and connection; move decoding is added only after
//  capture and verification against the physical cube.

import Combine
import CoreBluetooth
import SwiftUI

final class QubeBluetoothManager: NSObject, ObservableObject {
    struct DiscoveredCube: Identifiable {
        let peripheral: CBPeripheral
        let name: String

        var id: UUID { peripheral.identifier }
    }

    // GAN Gen2 service used by the i Carry family. We scan broadly as some cubes
    // advertise before exposing their service UUID.
    private static let ganGen2Service = CBUUID(string: "6E400001-B5A3-F393-E0A9-E50E24DC4179")
    private static let ganGen2StateCharacteristic = CBUUID(string: "28BE4CB6-CD67-11E9-A32F-2A2AE2DBCce4")

    @Published private(set) var isScanning = false
    @Published private(set) var connectedCube: CBPeripheral?
    @Published var presentedDevice: DiscoveredCube?
    @Published private(set) var statusMessage = "Connect your cube when you’re ready."

    private var central: CBCentralManager!

    var connectionTitle: String {
        if let connectedCube { return connectedCube.name ?? "Cube connected" }
        return isScanning ? "Looking for your cube…" : "No cube connected"
    }

    var connectionColor: Color {
        connectedCube == nil ? .secondary : .green
    }

    var connectionSymbol: String {
        connectedCube == nil ? "cube" : "cube.fill"
    }

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    func startScanning() {
        guard central.state == .poweredOn else {
            statusMessage = bluetoothUnavailableMessage
            return
        }
        statusMessage = "Turn a layer to wake your cube."
        isScanning = true
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
    }

    func stopScanning() {
        central.stopScan()
        isScanning = false
        if connectedCube == nil { statusMessage = "Connect your cube when you’re ready." }
    }

    func connect(to device: DiscoveredCube) {
        stopScanning()
        statusMessage = "Connecting to \(device.name)…"
        central.connect(device.peripheral)
    }

    func disconnect() {
        guard let connectedCube else { return }
        central.cancelPeripheralConnection(connectedCube)
    }

    private var bluetoothUnavailableMessage: String {
        switch central.state {
        case .unauthorized: "Allow Bluetooth access to connect your cube."
        case .poweredOff: "Turn on Bluetooth to connect your cube."
        default: "Bluetooth is not available right now."
        }
    }
}

extension QubeBluetoothManager: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central.state == .poweredOn else {
            isScanning = false
            statusMessage = bluetoothUnavailableMessage
            return
        }
        statusMessage = "Connect your cube when you’re ready."
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = peripheral.name ?? advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? "Nearby cube"
        let serviceUUIDs = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let likelyGAN = name.localizedCaseInsensitiveContains("GAN") || serviceUUIDs.contains(Self.ganGen2Service)
        guard likelyGAN, presentedDevice == nil else { return }

        presentedDevice = DiscoveredCube(peripheral: peripheral, name: name)
        stopScanning()
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        connectedCube = peripheral
        statusMessage = "Cube connected. Checking its data stream…"
        peripheral.delegate = self
        peripheral.discoverServices([Self.ganGen2Service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        statusMessage = "Couldn’t connect. Wake the cube and try again."
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        connectedCube = nil
        statusMessage = "Cube disconnected."
    }
}

extension QubeBluetoothManager: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard error == nil else {
            statusMessage = "Connected, but the cube service wasn’t available."
            return
        }

        guard let service = peripheral.services?.first(where: { $0.uuid == Self.ganGen2Service }) else {
            statusMessage = "Connected, but this cube needs a different GAN protocol."
            return
        }
        peripheral.discoverCharacteristics([Self.ganGen2StateCharacteristic], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard error == nil,
              let characteristic = service.characteristics?.first(where: { $0.uuid == Self.ganGen2StateCharacteristic }) else {
            statusMessage = "Connected, but no move stream was found."
            return
        }

        peripheral.setNotifyValue(true, for: characteristic)
        statusMessage = "Listening for cube moves…"
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil, characteristic.isNotifying else {
            statusMessage = "Connected, but the move stream couldn’t start."
            return
        }
        statusMessage = "Cube stream connected."
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil, characteristic.uuid == Self.ganGen2StateCharacteristic, characteristic.value != nil else {
            return
        }
        // The packet is encrypted and model-specific. Keep the transport layer
        // honest until it is decoded and validated against this physical cube.
        statusMessage = "Receiving cube data."
    }
}
