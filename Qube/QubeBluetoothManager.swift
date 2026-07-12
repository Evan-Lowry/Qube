//
//  QubeBluetoothManager.swift
//  Qube
//
//  Connects to GAN smart cubes (Gen2 / Gen3 / Gen4).
//  GAN356 i Carry  → Gen2
//  GAN356 i Carry 2 → Gen3
//  Protocol reference: https://github.com/afedotov/gan-web-bluetooth
//

import Combine
import CommonCrypto
import CoreBluetooth
import SwiftUI

// MARK: - Protocol definitions

private struct GanProtocol {
    let name: String
    let service: CBUUID
    let command: CBUUID
    let state: CBUUID
    /// Plaintext command that requests current facelets (wakes the move stream).
    let requestFacelets: [UInt8]
    /// Resets the cube's own facelet model to solved. Only safe when the
    /// physical cube is visibly solved.
    let resetInternalState: [UInt8]
}

private enum GanProtocols {
    /// GAN356 i Carry, i Carry S, GAN356 i 3, GAN12 ui, etc.
    static let gen2 = GanProtocol(
        name: "Gen2",
        service: CBUUID(string: "6E400001-B5A3-F393-E0A9-E50E24DC4179"),
        command: CBUUID(string: "28BE4A4A-CD67-11E9-A32F-2A2AE2DBCCE4"),
        state: CBUUID(string: "28BE4CB6-CD67-11E9-A32F-2A2AE2DBCCE4"),
        requestFacelets: {
            var m = [UInt8](repeating: 0, count: 20)
            m[0] = 0x04
            return m
        }(),
        resetInternalState: [
            0x0A, 0x05, 0x39, 0x77, 0x00, 0x00, 0x01, 0x23,
            0x45, 0x67, 0x89, 0xAB, 0x00, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x00, 0x00,
        ]
    )

    /// GAN356 i Carry 2
    static let gen3 = GanProtocol(
        name: "Gen3",
        service: CBUUID(string: "8653000A-43E6-47B7-9CB0-5FC21D4AE340"),
        command: CBUUID(string: "8653000C-43E6-47B7-9CB0-5FC21D4AE340"),
        state: CBUUID(string: "8653000B-43E6-47B7-9CB0-5FC21D4AE340"),
        requestFacelets: {
            var m = [UInt8](repeating: 0, count: 16)
            m[0] = 0x68
            m[1] = 0x01
            return m
        }(),
        resetInternalState: [
            0x68, 0x05, 0x05, 0x39, 0x77, 0x00, 0x00, 0x01,
            0x23, 0x45, 0x67, 0x89, 0xAB, 0x00, 0x00, 0x00,
        ]
    )

    /// GAN12 ui Maglev, GAN14 ui FreePlay
    static let gen4 = GanProtocol(
        name: "Gen4",
        service: CBUUID(string: "00000010-0000-FFF7-FFF6-FFF5FFF4FFF0"),
        command: CBUUID(string: "0000FFF5-0000-1000-8000-00805F9B34FB"),
        state: CBUUID(string: "0000FFF6-0000-1000-8000-00805F9B34FB"),
        requestFacelets: {
            var m = [UInt8](repeating: 0, count: 20)
            m[0] = 0xDD
            m[1] = 0x04
            m[2] = 0x00
            m[3] = 0xED
            return m
        }(),
        resetInternalState: [
            0xD2, 0x0D, 0x05, 0x39, 0x77, 0x00, 0x00, 0x01,
            0x23, 0x45, 0x67, 0x89, 0xAB, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x00, 0x00,
        ]
    )

    static let all: [GanProtocol] = [gen2, gen3, gen4]
}

// MARK: - AES-128-CBC (GAN style)

/// GAN cubes encrypt the first 16-byte block, then (if longer) the last 16-byte block,
/// each with AES-128-CBC and a fixed IV. Key/IV are salted with the cube MAC.
private struct GanEncrypter {
    private let key: [UInt8]
    private let iv: [UInt8]

    /// Primary GAN Gen2/3/4 key material (from gan-web-bluetooth).
    private static let baseKey: [UInt8] = [
        0x01, 0x02, 0x42, 0x28, 0x31, 0x91, 0x16, 0x07,
        0x20, 0x05, 0x18, 0x54, 0x42, 0x11, 0x12, 0x53,
    ]
    private static let baseIV: [UInt8] = [
        0x11, 0x03, 0x32, 0x28, 0x21, 0x01, 0x76, 0x27,
        0x20, 0x95, 0x78, 0x14, 0x32, 0x12, 0x02, 0x43,
    ]

    init(macSalt: [UInt8]) {
        precondition(macSalt.count == 6)
        var key = Self.baseKey
        var iv = Self.baseIV
        // Library uses % 0xFF (255), not 256 — match exactly.
        for i in 0..<6 {
            key[i] = UInt8((Int(Self.baseKey[i]) + Int(macSalt[i])) % 0xFF)
            iv[i] = UInt8((Int(Self.baseIV[i]) + Int(macSalt[i])) % 0xFF)
        }
        self.key = key
        self.iv = iv
    }

    func encrypt(_ data: [UInt8]) -> [UInt8]? {
        guard data.count >= 16 else { return nil }
        var res = data
        guard cryptChunk(&res, offset: 0, operation: CCOperation(kCCEncrypt)) else { return nil }
        if res.count > 16 {
            guard cryptChunk(&res, offset: res.count - 16, operation: CCOperation(kCCEncrypt)) else { return nil }
        }
        return res
    }

    func decrypt(_ data: [UInt8]) -> [UInt8]? {
        guard data.count >= 16 else { return nil }
        var res = data
        if res.count > 16 {
            guard cryptChunk(&res, offset: res.count - 16, operation: CCOperation(kCCDecrypt)) else { return nil }
        }
        guard cryptChunk(&res, offset: 0, operation: CCOperation(kCCDecrypt)) else { return nil }
        return res
    }

    private func cryptChunk(_ buffer: inout [UInt8], offset: Int, operation: CCOperation) -> Bool {
        var out = [UInt8](repeating: 0, count: 16)
        var outLength = 0
        let status = key.withUnsafeBytes { keyRaw in
            iv.withUnsafeBytes { ivRaw in
                buffer.withUnsafeBytes { bufRaw in
                    out.withUnsafeMutableBytes { outRaw in
                        CCCrypt(
                            operation,
                            CCAlgorithm(kCCAlgorithmAES),
                            CCOptions(0), // no padding — fixed 16-byte blocks
                            keyRaw.baseAddress, kCCKeySizeAES128,
                            ivRaw.baseAddress,
                            bufRaw.baseAddress!.advanced(by: offset), 16,
                            outRaw.baseAddress, 16,
                            &outLength
                        )
                    }
                }
            }
        }
        guard status == kCCSuccess, outLength == 16 else { return false }
        for i in 0..<16 { buffer[offset + i] = out[i] }
        return true
    }
}

// MARK: - Manager

final class QubeBluetoothManager: NSObject, ObservableObject {
    struct DiscoveredCube: Identifiable {
        let peripheral: CBPeripheral
        let name: String
        /// 6-byte MAC salt extracted from manufacturer data (required for encryption).
        let macSalt: [UInt8]?

        var id: UUID { peripheral.identifier }

        var macDisplay: String? {
            guard let macSalt, macSalt.count == 6 else { return nil }
            // Advertised salt is last 6 mfg bytes; display MAC is reversed (same as gan-web-bluetooth).
            return macSalt.reversed().map { String(format: "%02X", $0) }.joined(separator: ":")
        }
    }

    @Published private(set) var isScanning = false
    @Published private(set) var isConnecting = false
    @Published private(set) var connectedCube: CBPeripheral?
    @Published var presentedDevice: DiscoveredCube?
    @Published private(set) var statusMessage = "Connect your cube when you’re ready."
    @Published private(set) var activeProtocolName: String?
    /// Battery percentage reported by the cube (Gen2/Gen3 events). Nil until known.
    @Published private(set) var batteryPercent: Int? = nil
    /// Newest last. Cap kept small for the on-screen strip.
    @Published private(set) var recentMoves: [CubeMove] = []
    @Published private(set) var moveCount = 0
    @Published private(set) var isStreamLive = false
    /// One BLE packet may contain several recovered turns (oldest → newest).
    struct MoveBatch {
        let moves: [CubeMove]
        let serialGap: Int
        let needsResync: Bool
    }
    let movesReceived = PassthroughSubject<MoveBatch, Never>()
    /// Full hardware state paired with its atomic move counter.
    let stateReceived = PassthroughSubject<CubeSnapshot, Never>()

    private var central: CBCentralManager!
    /// Retain peripherals seen while scanning (CoreBluetooth drops them otherwise).
    private var knownPeripherals: [UUID: CBPeripheral] = [:]
    private var pendingConnect: DiscoveredCube?
    private(set) var lastDevice: DiscoveredCube?
    private var activeProtocol: GanProtocol?
    private var commandCharacteristic: CBCharacteristic?
    private var stateCharacteristic: CBCharacteristic?
    private var encrypter: GanEncrypter?
    private var moveDecoder: GanMoveDecoder?
    private var packetsReceived = 0
    private var faceletsRetryWork: DispatchWorkItem?
    private var stateAfterMovesWork: DispatchWorkItem?
    private var lastMoveReceivedAt = Date.distantPast
    private var lastForwardedSnapshotSerial: Int?
    private var lastForwardedSnapshotFacelets: String?

    var connectionTitle: String {
        if let connectedCube {
            let name = connectedCube.name ?? "Cube"
            if let proto = activeProtocolName {
                return "\(name) · \(proto)"
            }
            return name
        }
        if isConnecting { return "Connecting…" }
        return isScanning ? "Looking for your cube…" : "No cube connected"
    }

    var connectionColor: Color {
        if connectedCube != nil { return .green }
        if isScanning || isConnecting { return .orange }
        return .secondary
    }

    var connectionSymbol: String {
        connectedCube == nil ? "cube" : "cube.fill"
    }

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    func startScanning() {
        guard !isScanning, !isConnecting else { return }
        guard central.state == .poweredOn else {
            statusMessage = bluetoothUnavailableMessage
            return
        }
        presentedDevice = nil
        pendingConnect = nil
        isConnecting = false
        knownPeripherals.removeAll()
        statusMessage = "Turn a layer to wake your cube."
        isScanning = true
        // Scan all advertisements — GAN cubes often omit service UUIDs until connected.
        central.scanForPeripherals(
            withServices: nil,
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
        )
    }

    func stopScanning() {
        central.stopScan()
        isScanning = false
        if connectedCube == nil, pendingConnect == nil {
            statusMessage = "Connect your cube when you’re ready."
        }
    }

    func connect(to device: DiscoveredCube) {
        guard !isConnecting else { return }
        stopScanning()
        presentedDevice = nil
        pendingConnect = device
        lastDevice = device
        isConnecting = true
        knownPeripherals[device.peripheral.identifier] = device.peripheral
        statusMessage = "Connecting to \(device.name)…"
        // Prefer a fresh connection; cancel any stale link first.
        if device.peripheral.state == .connected {
            central.cancelPeripheralConnection(device.peripheral)
        }
        central.connect(device.peripheral, options: nil)
    }

    func disconnect() {
        if let connectedCube {
            central.cancelPeripheralConnection(connectedCube)
        }
        clearSession(status: "Cube disconnected.")
    }

    /// Reconnects the most recently selected cube without making the user scan
    /// again. CoreBluetooth retains the peripheral for the lifetime of this manager.
    func reconnectLastCube() {
        guard connectedCube == nil, !isConnecting, let lastDevice else {
            if lastDevice == nil { startScanning() }
            return
        }
        connect(to: lastDevice)
    }

    // MARK: Private helpers

    private var bluetoothUnavailableMessage: String {
        switch central.state {
        case .unauthorized: "Allow Bluetooth access to connect your cube."
        case .poweredOff: "Turn on Bluetooth to connect your cube."
        default: "Bluetooth is not available right now."
        }
    }

    private func trace(_ message: @autoclosure () -> String) {
        #if DEBUG
        print("[QubeTrace] \(message())")
        #endif
    }

    private func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02X", $0) }.joined()
    }

    private func clearSession(status: String) {
        faceletsRetryWork?.cancel()
        faceletsRetryWork = nil
        stateAfterMovesWork?.cancel()
        stateAfterMovesWork = nil
        stopStatePolling()
        connectedCube = nil
        isConnecting = false
        pendingConnect = nil
        activeProtocol = nil
        activeProtocolName = nil
        commandCharacteristic = nil
        stateCharacteristic = nil
        encrypter = nil
        moveDecoder = nil
        packetsReceived = 0
        lastMoveReceivedAt = .distantPast
        lastForwardedSnapshotSerial = nil
        lastForwardedSnapshotFacelets = nil
        recentMoves = []
        moveCount = 0
        isStreamLive = false
        batteryPercent = nil
        statusMessage = status
    }

    func clearMoves() {
        recentMoves = []
        moveCount = 0
        moveDecoder?.reset()
    }

    /// Start a new scramble/solve phase without discarding the cube's serial
    /// baseline. Otherwise the first fast burst is treated as an unknown backlog
    /// and all but its newest turn are lost.
    func beginMovePhase() {
        recentMoves = []
        moveCount = 0
        moveDecoder?.resetMoveCountKeepingSerial()
    }

    /// Explicit hardware resync: the next facelets response establishes a new
    /// authoritative serial baseline.
    func resetMoveStream() {
        recentMoves = []
        moveCount = 0
        moveDecoder?.reset()
        requestCubeState()
    }

    /// Align notification deduplication after the session accepts a hardware
    /// snapshot as authoritative.
    func syncMoveStream(to serial: Int) {
        moveDecoder?.syncSerial(serial)
    }

    func calibrateInternalStateAsSolved() {
        guard let proto = activeProtocol, connectedCube != nil else {
            statusMessage = "Connect a cube before calibrating."
            return
        }

        moveDecoder?.reset()
        writeCommand(proto.resetInternalState)
        statusMessage = "Calibrating cube as solved…"
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.requestCubeState()
        }
    }

    /// Pull 6-byte MAC salt from BLE manufacturer data (GAN CIC ends with 0x01).
    private static func macSalt(from advertisementData: [String: Any]) -> [UInt8]? {
        guard let mfg = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data,
              mfg.count >= 8 else { return nil }

        // iOS layout: 2-byte company ID (little-endian) + payload.
        let cic = UInt16(mfg[0]) | (UInt16(mfg[1]) << 8)
        // GAN company IDs are 0xXX01 (see gan-web-bluetooth GAN_CIC_LIST).
        let looksLikeGAN = (cic & 0x00FF) == 0x01

        let payload = [UInt8](mfg.dropFirst(2))
        guard payload.count >= 6 else { return nil }

        // Prefer GAN CIC, but accept any long-enough mfg payload from a GAN-named device.
        if looksLikeGAN || payload.count >= 6 {
            return Array(payload.suffix(6))
        }
        return nil
    }

    private static func isLikelyGANCube(name: String, advertisementData: [String: Any]) -> Bool {
        let upper = name.uppercased()
        // Common smart-cube name prefixes.
        if upper.hasPrefix("GAN") || upper.hasPrefix("MG") || upper.hasPrefix("AICUBE") {
            return true
        }
        // Manufacturer CIC 0xXX01 is used by GAN cubes.
        if let mfg = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data, mfg.count >= 8 {
            let cic = UInt16(mfg[0]) | (UInt16(mfg[1]) << 8)
            if (cic & 0x00FF) == 0x01 { return true }
        }
        if let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] {
            let known = Set(GanProtocols.all.map(\.service))
            if services.contains(where: { known.contains($0) }) { return true }
        }
        return false
    }

    private func matchProtocol(in services: [CBService]) -> (GanProtocol, CBService)? {
        for proto in GanProtocols.all {
            if let service = services.first(where: { $0.uuid == proto.service }) {
                return (proto, service)
            }
        }
        return nil
    }

    /// Ask the cube for a fresh facelets snapshot (solved detection / state resync).
    func requestCubeState() {
        guard let proto = activeProtocol else { return }
        writeCommand(proto.requestFacelets)
    }

    private func sendFaceletsRequest() {
        guard let proto = activeProtocol,
              commandCharacteristic != nil,
              connectedCube != nil else { return }

        guard encrypter != nil else {
            statusMessage = "No MAC for encryption — twist the cube to re-advertise, then reconnect."
            return
        }

        writeCommand(proto.requestFacelets)
        statusMessage = "Cube linked · \(proto.name). Turn a face…"

        // Retry facelets a couple times — first write is sometimes dropped.
        faceletsRetryWork?.cancel()
        let retry = DispatchWorkItem { [weak self] in
            guard let self, self.connectedCube != nil, self.moveDecoder?.isArmed != true else { return }
            self.writeCommand(proto.requestFacelets)
        }
        faceletsRetryWork = retry
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: retry)

        // Periodic state polls so “solved” is noticed even without a final move packet race.
        startStatePolling()
    }

    private var statePollTimer: Timer?

    private func startStatePolling() {
        statePollTimer?.invalidate()
        // Light poll for solved detection only (session ignores non-solved facelets).
        statePollTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            guard let self, self.connectedCube != nil else { return }
            // Avoid injecting a command/response into the notification stream
            // while the user is actively turning. Solved polling can wait until
            // the short burst has gone quiet.
            guard Date().timeIntervalSince(self.lastMoveReceivedAt) > 0.8 else { return }
            self.requestCubeState()
        }
    }

    private func stopStatePolling() {
        statePollTimer?.invalidate()
        statePollTimer = nil
    }

    private func writeCommand(_ plaintext: [UInt8]) {
        guard let characteristic = commandCharacteristic,
              let peripheral = connectedCube,
              let encrypter,
              let encrypted = encrypter.encrypt(plaintext) else { return }
        let type: CBCharacteristicWriteType =
            characteristic.properties.contains(.write) ? .withResponse : .withoutResponse
        peripheral.writeValue(Data(encrypted), for: characteristic, type: type)
    }
}

// MARK: - CBCentralManagerDelegate

extension QubeBluetoothManager: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central.state == .poweredOn else {
            central.stopScan()
            clearSession(status: bluetoothUnavailableMessage)
            return
        }
        if connectedCube == nil {
            statusMessage = "Connect your cube when you’re ready."
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        knownPeripherals[peripheral.identifier] = peripheral

        let name = peripheral.name
            ?? advertisementData[CBAdvertisementDataLocalNameKey] as? String
            ?? ""

        guard Self.isLikelyGANCube(name: name, advertisementData: advertisementData) else {
            return
        }

        let displayName = name.isEmpty ? "GAN Cube" : name
        let salt = Self.macSalt(from: advertisementData)

        // Prefer advertisements that include MAC salt (needed for crypto).
        // If we already presented a device without salt and this is the same peripheral with salt, upgrade it.
        if let current = presentedDevice, current.id == peripheral.identifier {
            if current.macSalt == nil, let salt {
                presentedDevice = DiscoveredCube(peripheral: peripheral, name: displayName, macSalt: salt)
                statusMessage = "Found \(displayName)."
            }
            return
        }

        // Only auto-present the first cube so the sheet isn’t spammy.
        guard presentedDevice == nil else { return }

        presentedDevice = DiscoveredCube(peripheral: peripheral, name: displayName, macSalt: salt)
        statusMessage = salt == nil
            ? "Found \(displayName). Wake it once more so we can read its MAC."
            : "Found \(displayName)."
        // Keep scanning so a later advertisement can fill in the MAC salt.
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        isConnecting = false
        connectedCube = peripheral
        peripheral.delegate = self
        statusMessage = "Connected. Discovering cube services…"
        // Discover ALL services — do not filter to Gen2 only (that caused the false "wrong cube").
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        clearSession(status: "Couldn’t connect. Wake the cube and try again.")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        clearSession(status: "Cube disconnected.")
    }
}

// MARK: - CBPeripheralDelegate

extension QubeBluetoothManager: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let error {
            statusMessage = "Service discovery failed: \(error.localizedDescription)"
            return
        }

        let services = peripheral.services ?? []
        let uuids = services.map { $0.uuid.uuidString }.joined(separator: ", ")

        guard let (proto, service) = matchProtocol(in: services) else {
            let list = uuids.isEmpty ? "none" : uuids
            statusMessage = "Connected, but no GAN service found (\(list)). Is the cube already paired elsewhere?"
            return
        }

        activeProtocol = proto
        activeProtocolName = proto.name
        statusMessage = "Found \(proto.name) protocol. Setting up stream…"
        peripheral.discoverCharacteristics([proto.command, proto.state], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        if let error {
            statusMessage = "Characteristic discovery failed: \(error.localizedDescription)"
            return
        }

        guard let proto = activeProtocol else { return }
        let chars = service.characteristics ?? []

        commandCharacteristic = chars.first(where: { $0.uuid == proto.command })
        stateCharacteristic = chars.first(where: { $0.uuid == proto.state })

        guard let stateCharacteristic else {
            let found = chars.map { $0.uuid.uuidString }.joined(separator: ", ")
            statusMessage = "No move stream characteristic (\(found.isEmpty ? "none" : found))."
            return
        }

        // Build encrypter from MAC captured during scan.
        if let salt = pendingConnect?.macSalt {
            encrypter = GanEncrypter(macSalt: salt)
            moveDecoder = GanMoveDecoder(protocolName: proto.name)
        } else {
            // Still subscribe; moves won’t decrypt until we have a MAC.
            statusMessage = "Stream found, but MAC unknown — turn the cube off/on and reconnect."
        }

        peripheral.setNotifyValue(true, for: stateCharacteristic)
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        if let error {
            statusMessage = "Couldn’t start notifications: \(error.localizedDescription)"
            return
        }
        guard characteristic.isNotifying else {
            statusMessage = "Cube refused the move stream."
            return
        }

        // Handshake: request facelets so the cube starts talking (Gen2/3/4).
        sendFaceletsRequest()
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if let error {
            // Some cubes still stream even if the handshake write fails.
            statusMessage = "Handshake write failed (\(error.localizedDescription)). Waiting for moves…"
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil,
              let proto = activeProtocol,
              characteristic.uuid == proto.state,
              let value = characteristic.value,
              value.count >= 16 else { return }

        packetsReceived += 1
        let bytes = [UInt8](value)

        guard let encrypter, let plain = encrypter.decrypt(bytes) else {
            statusMessage = "Receiving encrypted data (\(packetsReceived)) — MAC may be wrong. Reconnect after waking the cube."
            return
        }

        isStreamLive = true

        guard let decoder = moveDecoder else {
            moveDecoder = GanMoveDecoder(protocolName: proto.name)
            return
        }

        let result = decoder.handle(plaintext: plain)
        trace(
            "proto=\(proto.name) plain=\(hex(plain)) "
            + "moves=\(result.moves.map { "\($0.notation)#\($0.serial)@\($0.cubeTimestamp ?? -1)" }.joined(separator: ",")) "
            + "snapshotSerial=\(result.stateSerial.map(String.init) ?? "-") "
            + "gap=\(result.serialGap) resync=\(result.needsStateResync)"
        )

        if let level = result.batteryLevel {
            batteryPercent = level
        }

        // Don’t let gyro spam overwrite a useful move status.
        if !result.moves.isEmpty || result.cubeState != nil
            || result.status.contains("Battery") || result.status.contains("Hardware")
            || result.status.contains("moves") || result.status.contains("state") {
            statusMessage = result.status
        } else if moveCount == 0, !decoder.isArmed {
            statusMessage = result.status
        }

        // Notify the session about a proven gap before delivering the snapshot
        // that repairs it. PassthroughSubject delivery is synchronous.
        if result.needsStateResync {
            movesReceived.send(MoveBatch(
                moves: [],
                serialGap: result.serialGap,
                needsResync: true
            ))
        }

        let validState = result.cubeState.flatMap { state in
            state.isValidCubieState ? state : nil
        }
        if let validState, let stateSerial = result.stateSerial,
           stateSerial != lastForwardedSnapshotSerial
                || validState.faceletsString != lastForwardedSnapshotFacelets {
            lastForwardedSnapshotSerial = stateSerial
            lastForwardedSnapshotFacelets = validState.faceletsString
            stateReceived.send(CubeSnapshot(
                state: validState,
                serial: stateSerial,
                receivedAt: Date()
            ))
        }

        if !result.moves.isEmpty {
            lastMoveReceivedAt = Date()
            var next = recentMoves
            next.append(contentsOf: result.moves)
            if next.count > 24 { next.removeFirst(next.count - 24) }
            recentMoves = next
            moveCount = decoder.moveCount
            // Deliver the whole burst in order so multi-turn packets aren't interleaved.
            movesReceived.send(MoveBatch(
                moves: result.moves,
                serialGap: result.serialGap,
                needsResync: false
            ))

            // Reconcile against hardware shortly after the burst becomes idle.
            stateAfterMovesWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.requestCubeState()
            }
            stateAfterMovesWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
        }

        if result.needsStateResync, validState == nil {
            requestCubeState()
        }
    }
}
