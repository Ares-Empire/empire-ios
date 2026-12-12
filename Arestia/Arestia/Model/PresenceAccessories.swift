import os
import AccessorySetupKit
import CoreBluetooth
import UIKit

@MainActor
protocol PresenceAccessories: AnyObject {
    func activate(_ changed: @escaping (Set<UUID>, UUID?) -> Void)
    func pick()
    func remove(except saved: UUID?)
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

    private func publish(added: UUID? = nil) {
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
        let targets = boards.filter { $0.bluetoothIdentifier != saved }
        Task {
            for board in targets {
                do { try await session.removeAccessory(board) }
                catch { presenceLog.error("could not remove presence accessory") }
            }
            if forgetting { session.invalidate() }
        }
    }
}
