import Foundation

enum AlarmTurnOffSetup: Equatable {
    case wrongCode
    case homeRequired
    case failed
    case cancelled

    var message: String? {
        switch self {
        case .wrongCode: String(localized: "The setup code is wrong or expired.")
        case .homeRequired: String(localized: "Connect to the home Wi-Fi to set up.")
        case .failed: String(localized: "Couldn't set up. Try again.")
        case .cancelled: nil
        }
    }

    static func code(_ input: String) -> String {
        String(input.uppercased().filter { $0.isASCII && ($0.isUppercase || $0.isNumber) }.prefix(8))
    }
}
