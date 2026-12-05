import CoreBluetooth
import Foundation

/// Bluetooth Low Energy link to an ESC/POS receipt printer, written on plain CoreBluetooth.
///
/// - The central manager is created lazily (first scan or connect), so the Bluetooth permission
///   prompt only appears when the user looks for a printer. It is created WITHOUT a state
///   restoration identifier, so the app does not need the `bluetooth-central` background mode.
/// - A saved printer can be reconnected after the app restarts, without scanning first.
/// - Writes are split into chunks and paced, and the Dart side only gets `true` once every
///   chunk has been handed to the printer.
///
/// Everything runs on the main queue: Flutter calls the plugin there and the central manager
/// is created with `queue: nil`.
final class BlePrinterManager: NSObject {

    enum LinkState: Int {
        case none = 0
        case connecting = 1
        case connected = 2
    }

    /// (identifier, name) of a printer found while scanning.
    var onScanResult: ((String, String) -> Void)?

    /// Link state changes, in the values the Dart `BTStatus` enum expects.
    var onLinkState: ((LinkState) -> Void)?

    /// Largest chunk sent in one write. Many cheap printers drop data with bigger packets
    /// even when the negotiated MTU allows them.
    var maxChunkSize = 150

    /// Pause between chunks, in milliseconds, so slow printers can empty their buffer.
    var chunkDelayMs = 5

    private(set) var linkState: LinkState = .none

    private var central: CBCentralManager?
    private var waitingForPower: [(Bool) -> Void] = []
    private var scanWanted = false
    private var discovered: [UUID: CBPeripheral] = [:]

    private var peripheral: CBPeripheral?
    private var writeCharacteristic: CBCharacteristic?
    private var servicesLeft = 0

    private var connectCompletion: ((Bool) -> Void)?
    private var connectTimeout: DispatchWorkItem?

    private var jobs: [WriteJob] = []
    private var current: WriteJob?
    private var writeWatchdog: DispatchWorkItem?
    /// Sending paused until CoreBluetooth says its write-without-response queue has room.
    private var waitingForReady = false

    private final class WriteJob {
        let data: Data
        let completion: (Bool) -> Void
        var offset = 0

        init(data: Data, completion: @escaping (Bool) -> Void) {
            self.data = data
            self.completion = completion
        }
    }

    // MARK: - Known printer profiles

    /// (service, write characteristic) pairs used by common ESC/POS printers. Tried in order;
    /// if none matches, any writable characteristic outside the standard services is used.
    private static let knownProfiles: [(service: CBUUID, characteristic: CBUUID)] = [
        // Microchip/ISSC transparent UART (many Xprinter, Gprinter models).
        (CBUUID(string: "49535343-FE7D-4AE5-8FA9-9FAFD205E455"), CBUUID(string: "49535343-8841-43F4-A8D4-ECBE34729BB3")),
        // Vendor UART profile used by many Chinese portable printers.
        (CBUUID(string: "E7810A71-73AE-499D-8C15-FAA9AEF0C3F2"), CBUUID(string: "BEF8D6C9-9C21-4C9E-B632-BD58C1009F9F")),
        // 18F0 / 2AF1: very common on cheap 58 mm printers.
        (CBUUID(string: "18F0"), CBUUID(string: "2AF1")),
        // HM-10 style serial modules.
        (CBUUID(string: "FFE0"), CBUUID(string: "FFE1")),
        // Other common serial profiles.
        (CBUUID(string: "FF00"), CBUUID(string: "FF02")),
        (CBUUID(string: "FFF0"), CBUUID(string: "FFF2")),
    ]

    private static var knownServices: [CBUUID] { knownProfiles.map { $0.service } }

    /// Standard Bluetooth SIG services that never carry print data.
    private static let ignoredServices: Set<CBUUID> = [
        CBUUID(string: "1800"), // Generic Access
        CBUUID(string: "1801"), // Generic Attribute
        CBUUID(string: "180A"), // Device Information
        CBUUID(string: "180F"), // Battery
    ]

    // MARK: - Adapter

    /// Current adapter state, or nil before the first scan/connect created the manager.
    var adapterState: CBManagerState? { central?.state }

    var isReady: Bool {
        linkState == .connected && peripheral?.state == .connected && writeCharacteristic != nil
    }

    /// Runs [block] with true once Bluetooth is on, or false if it is off, unsupported or not
    /// allowed. Creates the central manager on first use (this shows the permission prompt).
    private func whenPoweredOn(_ block: @escaping (Bool) -> Void) {
        if central == nil {
            waitingForPower.append(block)
            central = CBCentralManager(
                delegate: self,
                queue: nil,
                options: [CBCentralManagerOptionShowPowerAlertKey: true]
            )
            return
        }
        switch central!.state {
        case .poweredOn:
            block(true)
        case .unknown, .resetting:
            waitingForPower.append(block)
        default:
            block(false)
        }
    }

    // MARK: - Scan

    func startScan() {
        scanWanted = true
        whenPoweredOn { [weak self] on in
            guard let self = self, on, self.scanWanted, let central = self.central else { return }
            // A printer that is already connected (to this app or by the system) does not
            // advertise, so list it first.
            for p in central.retrieveConnectedPeripherals(withServices: Self.knownServices) {
                self.report(p, advertisedName: nil)
            }
            if !central.isScanning {
                central.scanForPeripherals(
                    withServices: nil,
                    options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
                )
            }
        }
    }

    func stopScan() {
        scanWanted = false
        if let central = central, central.state == .poweredOn, central.isScanning {
            central.stopScan()
        }
    }

    private func report(_ p: CBPeripheral, advertisedName: String?) {
        let name = (p.name ?? advertisedName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        discovered[p.identifier] = p
        onScanResult?(p.identifier.uuidString, name)
    }

    // MARK: - Connect

    /// Connects to the printer with this identifier and finds its write characteristic.
    /// Calls [completion] with true once data can be sent, or false after [timeout] seconds
    /// (iOS itself never gives up on a printer that is switched off). Cheap printers connect
    /// in 1–3 s, so 6 s is enough and keeps the wait short when the printer is off.
    ///
    /// The link state event is always sent BEFORE [completion] runs, so a Dart caller that
    /// checks the status right after `await connect()` already sees the new state.
    func connect(address: String, timeout: TimeInterval = 6, completion: @escaping (Bool) -> Void) {
        guard let id = UUID(uuidString: address) else {
            completion(false)
            return
        }
        whenPoweredOn { [weak self] on in
            guard let self = self else { return }
            guard on, let central = self.central else {
                completion(false)
                return
            }
            if let p = self.peripheral, p.identifier == id, self.isReady {
                self.setLinkState(.connected)
                completion(true)
                return
            }
            // A different printer, or a half-open link: start over.
            self.closeLink(notify: false)

            guard let target = self.discovered[id]
                ?? central.retrievePeripherals(withIdentifiers: [id]).first
            else {
                self.setLinkState(.none)
                completion(false)
                return
            }

            self.stopScan()
            self.peripheral = target
            target.delegate = self
            self.connectCompletion = completion
            self.setLinkState(.connecting)

            let timer = DispatchWorkItem { [weak self] in self?.failConnect() }
            self.connectTimeout = timer
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: timer)

            central.connect(target, options: nil)
        }
    }

    func disconnect() {
        closeLink(notify: true)
    }

    private func finishConnect(_ ok: Bool) {
        connectTimeout?.cancel()
        connectTimeout = nil
        let completion = connectCompletion
        connectCompletion = nil
        if ok {
            setLinkState(.connected)
        }
        completion?(ok)
    }

    private func failConnect() {
        guard connectCompletion != nil else { return }
        let completion = connectCompletion
        connectCompletion = nil
        closeLink(notify: true)
        completion?(false)
    }

    /// Cancels the connection, then fails a pending connect and any pending write.
    private func closeLink(notify: Bool) {
        connectTimeout?.cancel()
        connectTimeout = nil
        let pendingConnect = connectCompletion
        connectCompletion = nil
        if let p = peripheral {
            p.delegate = nil
            if p.state == .connected || p.state == .connecting {
                central?.cancelPeripheralConnection(p)
            }
        }
        peripheral = nil
        writeCharacteristic = nil
        servicesLeft = 0
        // State first, then the `false` answers (same order as everywhere else).
        if notify || linkState != .none {
            setLinkState(.none)
        }
        pendingConnect?(false)
        failAllWrites()
    }

    private func setLinkState(_ state: LinkState) {
        linkState = state
        onLinkState?(state)
    }

    /// Picks the characteristic to write print data to.
    private func chooseWriteCharacteristic(_ p: CBPeripheral) -> CBCharacteristic? {
        let services = p.services ?? []
        for profile in Self.knownProfiles {
            if let service = services.first(where: { $0.uuid == profile.service }),
               let c = service.characteristics?.first(where: { $0.uuid == profile.characteristic }),
               Self.isWritable(c) {
                return c
            }
        }
        // Unknown printer: prefer write-without-response (the usual UART pattern), then write.
        let candidates = services
            .filter { !Self.ignoredServices.contains($0.uuid) }
            .flatMap { $0.characteristics ?? [] }
        return candidates.first(where: { $0.properties.contains(.writeWithoutResponse) })
            ?? candidates.first(where: { $0.properties.contains(.write) })
    }

    private static func isWritable(_ c: CBCharacteristic) -> Bool {
        c.properties.contains(.write) || c.properties.contains(.writeWithoutResponse)
    }

    // MARK: - Write

    /// Sends [data] to the connected printer. [completion] gets true once every byte was
    /// handed to the printer, false if there is no printer or the link dropped.
    func write(_ data: Data, completion: @escaping (Bool) -> Void) {
        guard isReady else {
            completion(false)
            return
        }
        if data.isEmpty {
            completion(true)
            return
        }
        // Copy so indices start at 0 even if [data] is a slice.
        jobs.append(WriteJob(data: Data(data), completion: completion))
        if current == nil {
            startNextJob()
        }
    }

    private var usesWriteWithoutResponse: Bool {
        guard let c = writeCharacteristic else { return false }
        return c.properties.contains(.writeWithoutResponse)
    }

    private func chunkSize(for p: CBPeripheral) -> Int {
        let type: CBCharacteristicWriteType = usesWriteWithoutResponse ? .withoutResponse : .withResponse
        let limit = p.maximumWriteValueLength(for: type)
        return max(1, min(limit, maxChunkSize))
    }

    private func startNextJob() {
        guard current == nil, !jobs.isEmpty else { return }
        current = jobs.removeFirst()
        sendNextChunk()
    }

    private func sendNextChunk() {
        guard let job = current else { return }
        guard let p = peripheral, let c = writeCharacteristic, p.state == .connected else {
            finishJob(false)
            return
        }
        if job.offset >= job.data.count {
            // Give the last write-without-response packets time to leave the phone before
            // the caller may disconnect.
            let tail: TimeInterval = usesWriteWithoutResponse ? 0.15 : 0
            DispatchQueue.main.asyncAfter(deadline: .now() + tail) { [weak self] in
                guard let self = self, self.current === job else { return }
                self.finishJob(true)
            }
            return
        }
        if usesWriteWithoutResponse && !p.canSendWriteWithoutResponse {
            // Resumed by peripheralIsReady(toSendWriteWithoutResponse:).
            waitingForReady = true
            armWatchdog()
            return
        }

        let size = min(chunkSize(for: p), job.data.count - job.offset)
        let chunk = job.data.subdata(in: job.offset..<(job.offset + size))
        job.offset += size
        armWatchdog()

        if usesWriteWithoutResponse {
            p.writeValue(chunk, for: c, type: .withoutResponse)
            scheduleNextChunk(for: job)
        } else {
            // Resumed by peripheral(_:didWriteValueFor:error:).
            p.writeValue(chunk, for: c, type: .withResponse)
        }
    }

    /// Continues [job] after the chunk delay. A stale call (job finished or failed meanwhile)
    /// does nothing, so there is never more than one send loop.
    private func scheduleNextChunk(for job: WriteJob) {
        let delay = DispatchTimeInterval.milliseconds(max(0, chunkDelayMs))
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self, self.current === job else { return }
            self.sendNextChunk()
        }
    }

    /// Fails the current job if the printer stops taking data for 10 seconds.
    private func armWatchdog() {
        writeWatchdog?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.finishJob(false) }
        writeWatchdog = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: item)
    }

    private func finishJob(_ ok: Bool) {
        writeWatchdog?.cancel()
        writeWatchdog = nil
        waitingForReady = false
        guard let job = current else { return }
        current = nil
        job.completion(ok)
        if ok {
            startNextJob()
        } else {
            failAllWrites()
        }
    }

    private func failAllWrites() {
        writeWatchdog?.cancel()
        writeWatchdog = nil
        waitingForReady = false
        let pending = (current.map { [$0] } ?? []) + jobs
        current = nil
        jobs.removeAll()
        for job in pending {
            job.completion(false)
        }
    }
}

// MARK: - CBCentralManagerDelegate

extension BlePrinterManager: CBCentralManagerDelegate {

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .unknown, .resetting:
            return
        case .poweredOn:
            let waiting = waitingForPower
            waitingForPower.removeAll()
            waiting.forEach { $0(true) }
        default:
            // Off, unsupported or not allowed.
            let waiting = waitingForPower
            waitingForPower.removeAll()
            waiting.forEach { $0(false) }
            discovered.removeAll()
            closeLink(notify: linkState != .none)
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        report(peripheral, advertisedName: advertisementData[CBAdvertisementDataLocalNameKey] as? String)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral == self.peripheral else { return }
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard peripheral == self.peripheral else { return }
        failConnect()
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peripheral == self.peripheral else { return }
        if connectCompletion != nil {
            failConnect()
        } else {
            closeLink(notify: true)
        }
    }
}

// MARK: - CBPeripheralDelegate

extension BlePrinterManager: CBPeripheralDelegate {

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral == self.peripheral else { return }
        let services = peripheral.services ?? []
        if error != nil || services.isEmpty {
            failConnect()
            return
        }
        servicesLeft = services.count
        for service in services {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral == self.peripheral, connectCompletion != nil else { return }
        servicesLeft -= 1
        guard servicesLeft <= 0 else { return }

        guard let c = chooseWriteCharacteristic(peripheral) else {
            failConnect()
            return
        }
        writeCharacteristic = c
        // Some modules only start their UART bridge once notifications are on.
        for other in c.service?.characteristics ?? [] where other.properties.contains(.notify) {
            peripheral.setNotifyValue(true, for: other)
        }
        finishConnect(true)
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral == self.peripheral, let job = current, !usesWriteWithoutResponse,
              characteristic == writeCharacteristic else { return }
        if error != nil {
            finishJob(false)
        } else {
            scheduleNextChunk(for: job)
        }
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        guard peripheral == self.peripheral, current != nil, waitingForReady else { return }
        waitingForReady = false
        sendNextChunk()
    }
}
