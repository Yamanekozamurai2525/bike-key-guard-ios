import Foundation
import Combine
import CoreBluetooth

/// CoreBluetooth central that keeps a connection to the ESP32 "BikeKeyGuard"
/// peripheral, tracks the key state, warns on disconnect while the key is
/// still inserted, and forwards the Monday report as a local notification.
///
/// Design notes:
/// - State restoration (fixed restore identifier) lets iOS relaunch the app
///   in the background when a BLE event happens after the system terminated it.
/// - After every disconnect we immediately issue a new `connect` request.
///   iOS keeps it pending (no timeout) and connects automatically when the
///   peripheral comes back in range.
/// - The "warn on disconnect" flag is persisted, so the warning still fires
///   if the disconnect is only delivered via state restoration.
final class BLEManager: NSObject, ObservableObject {
    static let shared = BLEManager()

    // ESP32 firmware UUIDs (verified on hardware; do not change).
    private let serviceUUID = CBUUID(string: "4fafc201-1fb5-459e-8fcc-c5c9c331914b")
    private let characteristicUUID = CBUUID(string: "beb5483e-36e1-4688-b7f5-ea07361b26a8")
    private let restoreIdentifier = "com.yuto.bikekeyguard.central"

    @Published private(set) var isConnected: Bool = false
    @Published private(set) var connectionStatusText: String = "未接続"
    @Published private(set) var bluetoothStatusText: String = "確認中"
    /// true = key inserted, false = key removed, nil = not known yet.
    @Published private(set) var keyInserted: Bool? = nil
    @Published private(set) var lastReportText: String? = nil

    private var centralManager: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var characteristic: CBCharacteristic?
    private var didWriteTimeForThisConnection = false

    private let defaults = UserDefaults.standard
    private enum DefaultsKey {
        static let peripheralIdentifier = "peripheralIdentifier"
        static let keyInserted = "keyInserted"
        static let shouldWarnOnDisconnect = "shouldWarnOnDisconnect"
        static let lastReportText = "lastReportText"
    }

    private override init() {
        super.init()
        if defaults.object(forKey: DefaultsKey.keyInserted) != nil {
            keyInserted = defaults.bool(forKey: DefaultsKey.keyInserted)
        }
        lastReportText = defaults.string(forKey: DefaultsKey.lastReportText)
        // Delegate callbacks arrive on the main queue, so @Published
        // updates from delegate methods are safe.
        centralManager = CBCentralManager(
            delegate: self,
            queue: nil,
            options: [CBCentralManagerOptionRestoreIdentifierKey: restoreIdentifier]
        )
    }

    // MARK: - Connection management

    /// Connect to the known peripheral if we have one, otherwise scan.
    private func reconnectOrScan() {
        guard centralManager.state == .poweredOn else { return }

        if let peripheral = peripheral {
            if peripheral.state == .disconnected {
                connectionStatusText = "再接続待ち"
                centralManager.connect(peripheral, options: nil)
            }
            return
        }

        if let idString = defaults.string(forKey: DefaultsKey.peripheralIdentifier),
           let uuid = UUID(uuidString: idString) {
            let known = centralManager.retrievePeripherals(withIdentifiers: [uuid])
            if let found = known.first {
                peripheral = found
                found.delegate = self
                connectionStatusText = "再接続待ち"
                centralManager.connect(found, options: nil)
                return
            }
        }

        connectionStatusText = "BikeKeyGuard を探しています"
        // Service-filtered scan is required for background discovery.
        centralManager.scanForPeripherals(withServices: [serviceUUID], options: nil)
    }

    private func handleDisconnectWarningIfNeeded() {
        guard defaults.bool(forKey: DefaultsKey.shouldWarnOnDisconnect) else { return }
        // Clear first so the warning fires only once per disconnect,
        // even if both state restoration and didDisconnect deliver it.
        defaults.set(false, forKey: DefaultsKey.shouldWarnOnDisconnect)
        NotificationManager.shared.post(
            title: "鍵の抜き忘れ",
            body: "鍵が挿さったままです。自転車に戻って鍵を抜いてください。"
        )
    }

    // MARK: - Received values

    private func handleReceivedText(_ text: String) {
        if text == "KEY:ON" {
            updateKeyInserted(true)
        } else if text == "KEY:OFF" {
            updateKeyInserted(false)
        } else if text.hasPrefix("MON_REPORT:") {
            // The report text is ~100 bytes of UTF-8. If the negotiated
            // ATT MTU stayed at the 23-byte default, only the first
            // 20 bytes arrive and the Japanese text is cut off (possibly
            // mid-character). In that case rebuild the message from the
            // code (ZERO / UP / SAME / DOWN), which always fits.
            let parts = text.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            let code = String(parts[0].dropFirst("MON_REPORT:".count))
            let received = parts.count > 1 ? String(parts[1]) : ""
            let message: String
            if received.contains("回）") {
                // Full text arrived (firmware raised the MTU).
                message = received
            } else {
                switch code {
                case "ZERO":
                    message = "今週は抜き忘れ0回です。これからも続けましょう！"
                case "UP":
                    message = "先週より抜き忘れが増えています。気を付けましょう！"
                case "SAME":
                    message = "先週と同じ回数です。0を目指そう！"
                case "DOWN":
                    message = "先週より減りました。この調子で0を目指そう！"
                default:
                    message = "今週の抜き忘れレポートが届きました。"
                }
            }
            lastReportText = message
            defaults.set(message, forKey: DefaultsKey.lastReportText)
            NotificationManager.shared.post(title: "今週の抜き忘れレポート", body: message)
        }
    }

    private func updateKeyInserted(_ inserted: Bool) {
        keyInserted = inserted
        defaults.set(inserted, forKey: DefaultsKey.keyInserted)
        defaults.set(inserted, forKey: DefaultsKey.shouldWarnOnDisconnect)
    }

    // MARK: - TIME write

    /// "TIME:yyyymmdd,EEE" for the given date, e.g. "TIME:20261221,MON".
    /// The firmware reacts only on MON and ignores a repeated dateKey,
    /// so writing this on every connection is correct.
    static func timeWriteText(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyyMMdd"
        let dateKey = formatter.string(from: date)
        formatter.dateFormat = "EEE"
        let weekday = formatter.string(from: date).uppercased()
        return "TIME:\(dateKey),\(weekday)"
    }

    private func writeTimeIfNeeded(to peripheral: CBPeripheral, characteristic: CBCharacteristic) {
        guard !didWriteTimeForThisConnection else { return }
        didWriteTimeForThisConnection = true
        let text = Self.timeWriteText(for: Date())
        guard let data = text.data(using: .utf8) else { return }
        peripheral.writeValue(data, for: characteristic, type: .withResponse)
    }
}

// MARK: - CBCentralManagerDelegate

extension BLEManager: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            bluetoothStatusText = "Bluetooth オン"
            reconnectOrScan()
        case .poweredOff:
            bluetoothStatusText = "Bluetooth オフ"
            isConnected = false
            connectionStatusText = "未接続（Bluetooth オフ）"
        case .unauthorized:
            bluetoothStatusText = "Bluetooth 未許可"
            connectionStatusText = "未接続"
        case .unsupported:
            bluetoothStatusText = "Bluetooth 非対応"
            connectionStatusText = "未接続"
        case .resetting:
            bluetoothStatusText = "Bluetooth リセット中"
        case .unknown:
            bluetoothStatusText = "確認中"
        @unknown default:
            bluetoothStatusText = "不明"
        }
    }

    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        guard let peripherals = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] else {
            return
        }
        for restored in peripherals {
            peripheral = restored
            restored.delegate = self
            if restored.state == .connected {
                isConnected = true
                connectionStatusText = "接続中"
                didWriteTimeForThisConnection = false
                restored.discoverServices([serviceUUID])
            } else {
                // The disconnect happened while the app was terminated.
                handleDisconnectWarningIfNeeded()
                connectionStatusText = "再接続待ち"
                central.connect(restored, options: nil)
            }
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        central.stopScan()
        self.peripheral = peripheral
        peripheral.delegate = self
        defaults.set(peripheral.identifier.uuidString, forKey: DefaultsKey.peripheralIdentifier)
        connectionStatusText = "接続中…"
        central.connect(peripheral, options: nil)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        isConnected = true
        connectionStatusText = "接続中"
        didWriteTimeForThisConnection = false
        peripheral.discoverServices([serviceUUID])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        isConnected = false
        connectionStatusText = "再接続待ち"
        // Keep a pending connection request so iOS reconnects in range.
        central.connect(peripheral, options: nil)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        isConnected = false
        characteristic = nil
        didWriteTimeForThisConnection = false
        handleDisconnectWarningIfNeeded()
        connectionStatusText = "再接続待ち"
        // Immediately re-issue connect: iOS holds the request pending
        // and connects automatically when the peripheral is back in range.
        central.connect(peripheral, options: nil)
    }
}

// MARK: - CBPeripheralDelegate

extension BLEManager: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let services = peripheral.services else { return }
        for service in services where service.uuid == serviceUUID {
            peripheral.discoverCharacteristics([characteristicUUID], for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let characteristics = service.characteristics else { return }
        for found in characteristics where found.uuid == characteristicUUID {
            characteristic = found
            peripheral.setNotifyValue(true, for: found)
            // Read the current value to learn the key state right away.
            peripheral.readValue(for: found)
        }
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard characteristic.uuid == characteristicUUID, characteristic.isNotifying else { return }
        // Notify is on, so a MON_REPORT reply to the TIME write won't be missed.
        writeTimeIfNeeded(to: peripheral, characteristic: characteristic)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard characteristic.uuid == characteristicUUID,
              let data = characteristic.value else { return }
        // Lossy decode: a value truncated at the MTU boundary can end
        // mid-character; strict UTF-8 decoding would drop it entirely.
        let text = String(decoding: data, as: UTF8.self)
        handleReceivedText(text)
    }
}
