#if DEBUG
import HassCore
import HassDesign
import SwiftUI

/// Debug-only component gallery: shows shared controls with fixture data and no server, so UI tests,
/// accessibility audits and screenshots can reach them signed out. Launch with `FENTON_GALLERY=<page>`.
public struct ComponentGallery {
    /// A gallery page.
    public enum Page: String, CaseIterable, Sendable {
        case food
        case mediaRemote = "media-remote"
        case thermostatDial = "thermostat-dial"
        case vacation
        case security
        case rooms
        case mediaPage = "media-page"
        case vacuums
        case roomDevices = "room-devices"
        case householdSettings = "household-settings"
        case climate
        case floatingActions = "floating-actions"
        case formFlow = "form-flow"
        case formInputs = "form-inputs"
        case actionEngine = "action-engine"
        case chores
        case settings
        case performance
        case weather
        case directionG = "direction-g"
        case location
        /// The after-sign-in Setup flow: Notifications, Time Sensitive and Location in one sheet.
        case setup
        /// Settings → Notifications in each state.
        case notificationSettings = "notification-settings"
        case systemAccessibility = "system-accessibility"
        case modalSizing = "modal-sizing"
        case liveActivity = "live-activity"
        case profile
        /// An empty page: only the wallpaper and its scrim (with `FENTON_BACKDROP_FIXTURE=1`), for screenshots.
        case backdrop
        case motion
        case shellHeader = "shell-header"
        case cameraViewer = "camera-viewer"
        case home
        /// The state-styled tile through its states: a tile with a disc and one without (`FENTON_GALLERY=state-tile`).
        case stateTile = "state-tile"
        /// The global-chrome sheet rule: a page link in a sheet closes it and lands with Quick Links and Profile (`FENTON_GALLERY=sheet-origin`).
        case sheetOrigin = "sheet-origin"
        /// A page that hides the tabs, Quick Links and Profile (`FENTON_GALLERY=chrome-hide`).
        case chromeHide = "chrome-hide"
        /// A composition with one kept-text slot per host, whose source the page drives (`FENTON_GALLERY=text-keep`; T-text-keep).
        case textKeep = "text-keep"
        /// A page whose sections take the two sides of the hinge, with buttons that stand in for the Duo's pose (`FENTON_GALLERY=fold-sides`; `sh.fold-sides@1`).
        case foldSides = "fold-sides"
    }

    /// The page requested at launch, if any. The whole type is debug-only.
    public static var requested: Page? {
        ProcessInfo.processInfo.environment["FENTON_GALLERY"].flatMap(Page.init(rawValue:))
    }

    public var page: Page

    /// Creates the gallery on `page`.
    public init(page: Page) { self.page = page }


}
#endif
