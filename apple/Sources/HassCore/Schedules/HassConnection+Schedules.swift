import Foundation

extension HassConnection: HassScheduleStoring {
    public func listSchedules() async throws -> [HassSchedule] {
        let json = try await requestJSON("schedule/list", data: [:])
        let values = json.array ?? json["schedules"]?.array ?? []
        return values.compactMap(HassSchedule.init(json:))
    }
    public func updateSchedule(_ schedule: HassSchedule) async throws {
        _ = try await requestJSON("schedule/update", data: schedule.updateData)
    }
    public func userIsAdmin() async throws -> Bool { try await currentUser().isAdmin }
}
