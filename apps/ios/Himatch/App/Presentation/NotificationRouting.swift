import Foundation

/// Which screen an opened notification leads to. The notification module knows no feature
/// screens; the app owns this table (notification 7.4, ios-app-integration).
enum NotificationRouting {
    enum Destination: Equatable {
        case inbox
    }

    static func destination(for kind: String) -> Destination? {
        switch kind {
        case "hosting_invitation": .inbox
        default: nil
        }
    }
}
