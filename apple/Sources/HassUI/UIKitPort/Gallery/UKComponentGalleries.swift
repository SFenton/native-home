#if os(iOS) && DEBUG
import HassCore
import UIKit

extension UKGallery {
    static func components(_ page: ComponentGallery.Page) -> UIViewController? {
        switch page {
        case .roomDevices: UKGalleryChrome.wrap(UKRoomDevicesGalleryViewController(), context: UKGalleryChrome.context())
        case .stateTile: UKStateTileGallery.make()
        case .textKeep: UKTextKeepGallery.make()
        case .foldSides: UKFoldSidesGallery.make()
        default: nil
        }
    }
}
#endif
