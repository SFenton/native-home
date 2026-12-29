#if os(iOS)
import HassCore

// MARK: - What the recovery ground says

extension UKServerUIProductionHost {
    /// The words of the boundary's actions, compiled beside ``Boundary`` (never in the copy table and never
    /// a literal in the host; `.agents/design/server-ui-boundary.md`, rule 9). Sign Out's alerts are ``AlertCopy/signOut`` and
    /// ``AlertCopy/signOutFailed(device:)``.
    enum BoundaryCopy {
        /// The one prominent action, where a retry can help.
        static let tryAgain = AlertCopy.tryAgain
        /// The action's label while a retry runs.
        static let tryingAgain = AlertCopy.tryingAgain
        /// The Sign Out button on every state.
        static let signOut = "Sign Out"
    }

    /// The compiled recovery shown while no layout is on screen. Pure values, so every case is testable without a view.
    ///
    /// The ground is the existing recovery boundary (``UKStateMessageView``, the component ``UKServerUIBootstrapMessage`` uses
    /// for authored copy): a layout has not arrived yet, nothing is published, this build is too old for what is published, or
    /// the layout failed.
    struct Boundary: Equatable {
        let title: String
        let message: String
        let symbol: String
        let canRetry: Bool
        /// Whether waiting longer would change nothing, so a held arrival can proceed.
        let isFinal: Bool

        init(remote: ServerUIPublicationRemoteState, status: ServerUIPublicationStatus, storeMissing: Bool,
             expired: Bool, adoptionFailed: Bool, refusedAgain: Bool = false) {
            if case .incompatible = remote {
                self = Boundary(title: "Update Required",
                                message: "Your downloaded layout requires an app update. Install the latest version of the app to continue.",
                                symbol: "arrow.down.app", canRetry: false, isFinal: true)
            } else if remote == .unpublished {
                self = Boundary(title: "No Layout Published",
                                message: "Your home doesn't have a layout yet. Publish one from Studio, then try again.",
                                symbol: "exclamationmark.triangle", canRetry: true, isFinal: true)
            } else if case let .failure(error) = status {
                self = .failed(error, refusedAgain: refusedAgain)
            } else if storeMissing || adoptionFailed {
                self = .failed(.corruptCache, refusedAgain: false)
            } else if expired {
                self = Boundary(title: Self.notReceived, message: UKServerUILayoutNotice.noAnswer,
                                symbol: "exclamationmark.triangle", canRetry: true, isFinal: true)
            } else {
                self = Boundary(title: "Getting Your Layout…",
                                message: "Downloading your layout.",
                                symbol: "arrow.down.circle", canRetry: false, isFinal: false)
            }
        }

        private init(title: String, message: String, symbol: String, canRetry: Bool, isFinal: Bool) {
            self.title = title
            self.message = message
            self.symbol = symbol
            self.canRetry = canRetry
            self.isFinal = isFinal
        }

        private static let notReceived = "Couldn't Get Layout"
        private static let notOpened = "Couldn't Open Layout"

        private static func failed(_ error: ServerUIStoreError, refusedAgain: Bool) -> Boundary {
            let title: String, message: String
            switch error {
            case .subscription:
                title = notReceived
                message = refusedAgain ? UKServerUILayoutNotice.refusedAgain : UKServerUILayoutNotice.refused
            case .cacheWrite, .asset(.storage):
                title = notOpened
                message = "The layout couldn't be saved. Check that your device has free storage, then try again."
            default:
                title = notOpened
                message = "The layout has an error or didn't download correctly. Wait a minute, then try again. If it still doesn't open, contact your Home Assistant administrator."
            }
            return Boundary(title: title, message: message, symbol: "exclamationmark.triangle", canRetry: true, isFinal: true)
        }
    }
}
#endif
