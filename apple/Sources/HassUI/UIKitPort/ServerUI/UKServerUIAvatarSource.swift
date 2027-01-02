#if os(iOS)
import HassCore
@MainActor
enum UKServerUIAccountValue { case loading, unavailable, ready(name: String?, server: String, avatar: AvatarBox?) }
@MainActor
protocol UKServerUIAccountProvider: AnyObject { var account: UKServerUIAccountValue { get } }
@MainActor
final class UKServerUIAccountAdapter: UKServerUIAccountProvider { private let read: () -> UKServerUIAccountValue; init(_ read: @escaping () -> UKServerUIAccountValue) { self.read = read }; var account: UKServerUIAccountValue { read() } }
@MainActor
struct UKServerUIAvatarSource { let viewer: () -> AvatarBox?; let person: (String) -> AvatarBox? }
#endif
