import CoreBluetooth
import Foundation
import os

nonisolated let presenceLog = Logger(subsystem: "de.ares-empire.arestia", category: "presence")

/// All mutable state and all Core Bluetooth calls live on the same serial queue, including restoration.
nonisolated final class PresenceRadio: @unchecked Sendable {
    private static let queue = DispatchQueue(label: "de.ares-empire.arestia.presence", qos: .userInitiated)
    private let id: UUID
    private let signer: any PresenceKey
    private let keyID: FlatKeyID
    private let wire: PresenceProtocol
    enum Update: Sendable {
        case line(PresenceLine)
        case progress(PresenceMachine.Progress)
    }
    private let report: @Sendable (Update) -> Void
    private var machine: PresenceMachine
    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var delegate: AttemptDelegate!
    private var connectedAt = ContinuousClock.now

    private let serviceID = CBUUID(string: PresenceProtocol.service)
    private let challenge = CBUUID(string: "0F3D5F5B-840E-40C5-90B6-ACAEF8370FE0")
    private let response = CBUUID(string: "A3EB3932-4DE0-492B-881A-5C7A5F37CC30")
    private let result = CBUUID(string: "539BE23D-C932-4591-9933-B2768BF22A12")

    init(id: UUID, signer: any PresenceKey, keyID: FlatKeyID, wire: PresenceProtocol,
         machine: PresenceMachine, report: @escaping @Sendable (Update) -> Void) {
        self.id = id
        self.signer = signer
        self.keyID = keyID
        self.wire = wire
        self.report = report
        self.machine = machine
        Self.queue.async { [self] in
            delegate = AttemptDelegate(self, generation: self.machine.generation)
            central = CBCentralManager(delegate: delegate, queue: Self.queue, options: [
                CBCentralManagerOptionRestoreIdentifierKey: "de.ares-empire.arestia.presence",
                CBCentralManagerOptionShowPowerAlertKey: false,
            ])
        }
    }

    func send(_ event: PresenceMachine.Event) {
        Self.queue.async { [self] in handle(event) }
    }

    func close() {
        Self.queue.async { [self] in
            handle(.removed)
            peripheral?.delegate = nil
            central.delegate = nil
            peripheral = nil
            central = nil
        }
    }

    private func mark(_ step: String) {
        let elapsed = connectedAt.duration(to: .now)
        presenceLog.info("\(step, privacy: .public) at \(String(describing: elapsed), privacy: .public)")
    }

    private func handle(_ event: PresenceMachine.Event, generation: Int? = nil) {
        guard central != nil else { return }
        let previous = machine.progress
        let commands = machine.receive(event, generation: generation, verify: wire.verify) { [wire, keyID, signer] in
            try wire.response(to: $0, id: keyID, sign: signer.sign)
        }
        if machine.progress != previous { report(.progress(machine.progress)) }
        for command in commands {
            switch command {
            case .retrieve: retrieve()
            case .connect:
                if let peripheral, peripheral.state == .disconnected {
                    central.connect(peripheral, options: nil)
                } else if peripheral?.state == .connected { handle(.connected) }
            case .discover:
                connectedAt = .now
                mark("connected")
                if service == nil { peripheral?.discoverServices([serviceID]) }
                else { discoverCharacteristics() }
            case .waitForMTU:
                waitForMTU(generation: machine.generation, until: .now + .seconds(2))
            case .subscribeResult: notify(result)
            case .subscribeChallenge: notify(challenge)
            case let .write(data):
                guard let characteristic = characteristic(response) else { handle(.failed); continue }
                peripheral?.writeValue(data, for: characteristic, type: .withResponse)
                mark("written")
            case .cancel:
                if let peripheral, central.state == .poweredOn {
                    central.cancelPeripheralConnection(peripheral)
                }
            case let .stop(reason):
                presenceLog.notice("stop: \(reason.rawValue, privacy: .public)")
                report(.line(.stopped(reason)))
            case .connecting: report(.line(.connecting))
            case .off: report(.line(.off))
            case let .record(date): report(.line(.verified(date)))
            case .ignoredChallenge: presenceLog.notice("ignored challenge while not waiting for one")
            case .ignoredResult: presenceLog.notice("ignored result without an outstanding response")
            }
        }
    }

    private func waitForMTU(generation: Int, until deadline: ContinuousClock.Instant) {
        Self.queue.asyncAfter(deadline: .now() + .milliseconds(100)) { [weak self] in
            guard let self, machine.generation == generation, machine.waitingForMTU else { return }
            checkMTU(expired: .now >= deadline)
            if machine.waitingForMTU { waitForMTU(generation: generation, until: deadline) }
        }
    }

    private func retrieve() {
        delegate = AttemptDelegate(self, generation: machine.generation)
        central.delegate = delegate
        // willRestoreState can precede poweredOn. Keep that object and its GATT state.
        if peripheral == nil { peripheral = central.retrievePeripherals(withIdentifiers: [id]).first }
        guard let peripheral, peripheral.identifier == id else {
            handle(.failedToConnect)
            return
        }
        peripheral.delegate = delegate
        switch peripheral.state {
        case .connected: handle(.retrieved(.connected))
        case .connecting: handle(.retrieved(.connecting))
        case .disconnecting: handle(.retrieved(.disconnecting))
        default: handle(.retrieved(.disconnected))
        }
    }

    private var service: CBService? { peripheral?.services?.first { $0.uuid == serviceID } }

    private func characteristic(_ id: CBUUID) -> CBCharacteristic? {
        service?.characteristics?.first { $0.uuid == id }
    }

    private func discoverCharacteristics() {
        guard let service else { handle(.failed); return }
        let missing = [result, challenge, response].filter { characteristic($0) == nil }
        if missing.isEmpty { discovered() }
        else { peripheral?.discoverCharacteristics(missing, for: service) }
    }

    private func discovered() {
        guard let result = characteristic(result), let challenge = characteristic(challenge),
              result.properties.contains(.notify), challenge.properties.contains(.notify),
              characteristic(response)?.properties.contains(.write) == true else { handle(.failed); return }
        mark("discovered")
        handle(.discovered(.init(result: result.isNotifying, challenge: challenge.isNotifying), mtu: mtu()))
    }

    private func mtu() -> Int {
        guard let peripheral else { return 0 }
        let size = peripheral.maximumWriteValueLength(for: .withoutResponse)
        let acknowledged = peripheral.maximumWriteValueLength(for: .withResponse)
        presenceLog.info("write limits without response \(size), with response \(acknowledged)")
        return size
    }

    private func checkMTU(expired: Bool = false) {
        if machine.waitingForMTU { handle(.mtu(mtu(), expired: expired)) }
    }

    private func notify(_ id: CBUUID) {
        guard let value = characteristic(id) else { handle(.failed); return }
        peripheral?.setNotifyValue(true, for: value)
    }

    /// Keep a distinct delegate per attempt. A cancelled connection cannot be reused until its
    /// terminal callback. Core Bluetooth can reuse the same characteristic with the new delegate.
    private final class AttemptDelegate: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
        weak var owner: PresenceRadio?
        let generation: Int

        init(_ radio: PresenceRadio, generation: Int) {
            owner = radio
            self.generation = generation
        }

        private func current(_ peripheral: CBPeripheral) -> PresenceRadio? {
            guard let owner, owner.machine.generation == generation, owner.peripheral === peripheral else { return nil }
            owner.checkMTU()
            return owner
        }

        func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
            guard let owner, owner.central === central, owner.delegate === self else { return }
            presenceLog.notice("restoring central")
            let restored = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral]
            owner.peripheral = restored?.first { $0.identifier == owner.id }
            owner.peripheral?.delegate = self
            if owner.peripheral?.state == .connected { owner.handle(.willRestoreState, generation: generation) }
        }

        func centralManagerDidUpdateState(_ central: CBCentralManager) {
            guard let owner, owner.central === central, owner.delegate === self else { return }
            switch central.state {
            case .poweredOn: owner.handle(.poweredOn)
            case .unauthorized, .unsupported:
                owner.handle(.unauthorized)
                owner.peripheral = nil
            case .poweredOff, .resetting:
                owner.handle(.poweredOff)
                owner.peripheral = nil
            default: break
            }
        }

        func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
            current(peripheral)?.handle(.connected, generation: generation)
        }

        func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
            ended(peripheral, .failedToConnect)
        }

        func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
            ended(peripheral, .disconnected)
        }

        private func ended(_ peripheral: CBPeripheral, _ event: PresenceMachine.Event) {
            guard let owner, owner.machine.generation == generation, owner.peripheral === peripheral,
                  peripheral.state == .disconnected else { return }
            peripheral.delegate = nil
            owner.peripheral = nil
            owner.handle(event, generation: generation)
        }

        func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
            guard let radio = current(peripheral) else { return }
            if error == nil { radio.discoverCharacteristics() } else { radio.handle(.failed) }
        }

        func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
            guard let radio = current(peripheral), service === radio.service else { return }
            if error == nil { radio.discovered() } else { radio.handle(.failed) }
        }

        func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor value: CBCharacteristic, error: Error?) {
            guard let radio = current(peripheral), value === radio.characteristic(value.uuid) else { return }
            guard error == nil, value.isNotifying else { radio.handle(.failed); return }
            if value.uuid == radio.result { radio.handle(.resultSubscribed) }
            if value.uuid == radio.challenge {
                radio.mark("subscribed")
                radio.handle(.challengeSubscribed)
            }
        }

        func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor value: CBCharacteristic, error: Error?) {
            guard let radio = current(peripheral), value === radio.characteristic(value.uuid) else { return }
            if value.uuid == radio.result {
                radio.mark("result")
                radio.handle(.result(error == nil ? value.value ?? Data() : Data()), generation: generation)
            } else if value.uuid == radio.challenge {
                radio.mark("challenge")
                radio.handle(.challenge(error == nil ? value.value ?? Data() : Data()), generation: generation)
            }
        }

        func peripheral(_ peripheral: CBPeripheral, didWriteValueFor value: CBCharacteristic, error: Error?) {
            guard let radio = current(peripheral), value === radio.characteristic(radio.response) else { return }
            if error != nil { radio.handle(.failed) } else { radio.mark("write acknowledged") }
        }

        func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
            _ = current(peripheral)
        }

        func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
            guard let radio = current(peripheral), invalidatedServices.contains(where: { $0.uuid == radio.serviceID })
            else { return }
            radio.handle(.failed)
        }
    }
}
