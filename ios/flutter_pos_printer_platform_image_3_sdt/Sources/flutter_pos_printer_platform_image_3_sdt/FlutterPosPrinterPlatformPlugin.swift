import CoreBluetooth
import Flutter
import UIKit

let NAMESPACE = "flutter_pos_printer_platform"

/// iOS side of the Bluetooth printer connector (`BluetoothPrinterConnector` in Dart).
///
/// Method channel `flutter_pos_printer_platform/methods`:
/// - `startScan` / `stopScan`: printers are reported back with `ScanResult {address, name, type}`.
/// - `connect {address, name, timeout?}` → `true` once the printer can take data (timeout in s, default 6).
/// - `writeData {bytes, length?, chunkSize?, chunkDelayMs?}` → `true` once every byte was sent.
/// - `disconnect`, `destroy`, `state`, `isAvailable`, `isOn`, `isConnected`.
///
/// Event channel `flutter_pos_printer_platform/state`: 0 none, 1 connecting, 2 connected.
public class FlutterPosPrinterPlatformPlugin: NSObject, FlutterPlugin {

    private let channel: FlutterMethodChannel
    private let stateStreamHandler = BluetoothPrintStreamHandler()
    private let ble = BlePrinterManager()

    init(channel: FlutterMethodChannel) {
        self.channel = channel
        super.init()
        ble.onScanResult = { [weak self] address, name in
            self?.channel.invokeMethod(
                "ScanResult",
                arguments: ["address": address, "name": name, "type": NSNull()]
            )
        }
        ble.onLinkState = { [weak self] state in
            self?.stateStreamHandler.sink?(state.rawValue)
        }
    }

    // MARK: - Flutter Plugin Registration

    public static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(
            name: "\(NAMESPACE)/methods",
            binaryMessenger: registrar.messenger()
        )
        let stateChannel = FlutterEventChannel(
            name: "\(NAMESPACE)/state",
            binaryMessenger: registrar.messenger()
        )
        let instance = FlutterPosPrinterPlatformPlugin(channel: channel)
        stateChannel.setStreamHandler(instance.stateStreamHandler)
        registrar.addMethodCallDelegate(instance, channel: channel)
    }

    // MARK: - Method Channel Handling

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let args = call.arguments as? [String: Any]

        switch call.method {
        case "state":
            result(ble.linkState.rawValue)

        case "isAvailable":
            // Unknown until the first scan/connect creates the Bluetooth manager.
            result(ble.adapterState != .unsupported)

        case "isOn":
            if let state = ble.adapterState {
                result(state == .poweredOn)
            } else {
                result(true)
            }

        case "isConnected":
            result(ble.isReady)

        case "startScan":
            ble.startScan()
            result(nil)

        case "stopScan":
            ble.stopScan()
            result(nil)

        case "connect":
            guard let address = args?["address"] as? String, !address.isEmpty else {
                result(FlutterError(code: "INVALID_ARGS", message: "Missing address argument", details: nil))
                return
            }
            let timeout = (args?["timeout"] as? NSNumber)?.doubleValue ?? 6
            ble.connect(address: address, timeout: max(1, timeout)) { ok in
                result(ok)
            }

        case "disconnect":
            ble.disconnect()
            result(true)

        case "destroy":
            ble.stopScan()
            ble.disconnect()
            result(nil)

        case "writeData":
            guard let data = Self.bytes(from: args) else {
                result(FlutterError(code: "INVALID_ARGS", message: "Invalid payload params", details: nil))
                return
            }
            if let size = args?["chunkSize"] as? Int, size > 0 {
                ble.maxChunkSize = size
            }
            if let delay = args?["chunkDelayMs"] as? Int, delay >= 0 {
                ble.chunkDelayMs = delay
            }
            ble.write(data) { ok in
                result(ok)
            }

        default:
            result(FlutterMethodNotImplemented)
        }
    }

    /// Accepts `bytes` as a Uint8List (FlutterStandardTypedData) or a List<int>, optionally
    /// cut to `length`. Nil if a value is not a byte.
    private static func bytes(from args: [String: Any]?) -> Data? {
        guard let args = args else { return nil }
        var data: Data
        if let typed = args["bytes"] as? FlutterStandardTypedData {
            data = typed.data
        } else if let list = args["bytes"] as? [Int] {
            guard list.allSatisfy({ (0...255).contains($0) }) else { return nil }
            data = Data(list.map { UInt8($0) })
        } else {
            return nil
        }
        if let length = args["length"] as? Int, length >= 0, length < data.count {
            data = data.prefix(length)
        }
        return data
    }
}

// MARK: - Event Stream Handler

public class BluetoothPrintStreamHandler: NSObject, FlutterStreamHandler {
    var sink: FlutterEventSink?

    public func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        sink = events
        return nil
    }

    public func onCancel(withArguments arguments: Any?) -> FlutterError? {
        sink = nil
        return nil
    }
}
