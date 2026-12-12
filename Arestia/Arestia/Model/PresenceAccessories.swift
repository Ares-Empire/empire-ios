import os
import AccessorySetupKit
import CoreBluetooth
import UIKit

@MainActor
protocol PresenceAccessories: AnyObject {
    func activate(_ changed: @escaping (Set<UUID>, UUID?) -> Void)
    var boardIDs: Set<UUID> { get }
    func retryRemoval(_ ids: Set<UUID>)
    func pick()
    func remove(except saved: UUID?)
}

/// ASK can retain an authorization beyond the lifetime of the pairing that requested removal.
nonisolated enum ForgottenBoards {
    private static let key = "Presence.pendingRemovals"

    static var ids: Set<UUID> {
        get { Set((UserDefaults.standard.stringArray(forKey: key) ?? []).compactMap(UUID.init(uuidString:))) }
        set {
            if newValue.isEmpty { UserDefaults.standard.removeObject(forKey: key) }
            else { UserDefaults.standard.set(newValue.map(\.uuidString), forKey: key) }
        }
    }
}

/// The session is specific to one pairing. Forget cuts off callbacks synchronously and lets
/// the old session finish removal even if activation hasn't completed yet.
final class PresencePicker: PresenceAccessories {
    private let session = ASAccessorySession()
    private let service = CBUUID(string: PresenceProtocol.service)
    private var changed: ((Set<UUID>, UUID?) -> Void)?
    private var ready = false
    private var wantsPicker = false
    private var showing = false
    private var forgetting = false

    func activate(_ changed: @escaping (Set<UUID>, UUID?) -> Void) {
        self.changed = changed
        session.activate(on: .main) { [self] event in
            switch event.eventType {
            case .activated:
                ready = true
                if forgetting { remove(except: nil); return }
                publish()
                if wantsPicker { pick() }
            case .accessoryAdded:
                if forgetting { remove(except: nil); return }
                publish(added: event.accessory?.bluetoothIdentifier)
            case .accessoryRemoved, .accessoryChanged: publish()
            case .pickerDidDismiss: endPrompt()
            case .invalidated:
                endPrompt()
                ready = false
                self.changed = nil
            default: break
            }
        }
    }

    private var boards: [ASAccessory] {
        session.accessories.filter { $0.descriptor.bluetoothServiceUUID == service }
    }

    // A board can still be listed without being authorized.
    var boardIDs: Set<UUID> { ready ? Set(boards.compactMap(\.bluetoothIdentifier)) : [] }

    func retryRemoval(_ ids: Set<UUID>) {
        remove(boards.filter { board in board.bluetoothIdentifier.map(ids.contains) == true })
    }

    private func publish(added: UUID? = nil) {
        guard ready else { return }
        let ids = Set(boards.filter { $0.state == .authorized }.compactMap(\.bluetoothIdentifier))
        changed?(ids, added)
    }

    func pick() {
        guard ready else { wantsPicker = true; return }
        guard !showing, !forgetting, let image = UIImage(named: "Mark") else { return }
        wantsPicker = false
        let descriptor = ASDiscoveryDescriptor()
        descriptor.bluetoothServiceUUID = service
        let item = ASPickerDisplayItem(name: String(localized: "Presence board"),
                                       productImage: image, descriptor: descriptor)
        showing = true
        SystemPrompt.begin()
        session.showPicker(for: [item]) { [weak self] error in
            if error != nil { Task { @MainActor in self?.endPrompt() } }
        }
    }

    private func endPrompt() {
        guard showing else { return }
        showing = false
        SystemPrompt.end()
    }

    func remove(except saved: UUID?) {
        if saved == nil {
            changed = nil
            forgetting = true
            endPrompt()
        }
        guard ready else { return }
        if forgetting { ForgottenBoards.ids.formUnion(boardIDs) }
        remove(boards.filter { $0.bluetoothIdentifier != saved })
    }

    private func remove(_ targets: [ASAccessory]) {
        Task {
            for board in targets {
                do { try await session.removeAccessory(board) }
                catch { presenceLog.error("could not remove presence accessory") }
            }
            if forgetting { session.invalidate() }
        }
    }
}
