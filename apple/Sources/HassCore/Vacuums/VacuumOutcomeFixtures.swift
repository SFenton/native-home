import Foundation

/// A synthetic coordinator report for the gallery, hosted tests and screenshots, never the real house.
public enum VacuumOutcomeFixtures {
    /// One fictional report bound to one authored vacuum source, report sender and outcomes page.
    public struct SourceFixture: Equatable, Sendable {
        public let sourceId: String
        public let coordinatorSessionEntityId: String
        public let sender: String
        public let destination: String
        public let reportId: String
        public let report: JSONValue
        public let orderedResultIds: [String]

        public var backDestination: String { String(sender.prefix { $0 != "/" }) }
        public var attributes: [String: JSONValue] { ["while_away_outcomes": report] }

        /// The entity state a test installs for this source; absent sources install no state.
        public var entityState: EntityState {
            .init(entityId: coordinatorSessionEntityId, state: "idle", attributes: attributes)
        }
    }

    /// A small typed report: two rooms completed, one interrupted, one deferred.
    public static let sample: JSONValue = report(day: "2026-10-10", session: "fixture-session")

    /// Builds a fictional report whose source, session, events and room rows are all explicitly distinct.
    public static func source(
        _ sourceId: String,
        coordinatorSessionEntityId: String,
        sender: String,
        destination: String,
        reportId: String
    ) -> SourceFixture {
        let prefix = sourceId.lowercased()
        let report = report(day: "2026-10-10", session: reportId, prefix: prefix)
        return .init(sourceId: sourceId, coordinatorSessionEntityId: coordinatorSessionEntityId,
                     sender: sender, destination: destination, reportId: reportId, report: report,
                     orderedResultIds: ["kitchen", "office", "living_room", "dining_room"].map { "\(prefix)_\($0)" })
    }

    private static func report(day: String, session: String, prefix: String? = nil) -> JSONValue {
        func fixtureId(_ id: String) -> String { prefix.map { "\($0)_\(id)" } ?? id }
        func reason(_ code: String, _ category: String, _ raw: String) -> [String: Any] {
            ["code": code, "category": category, "raw": raw, "data": [String: Any]()]
        }
        func attempt(_ id: String, _ room: String, _ name: String, _ sequence: Int, _ mode: String, _ result: String, reason: Any = NSNull()) -> [String: Any] {
            ["id": id, "session_id": session, "sequence": sequence, "occurred_at": "2026-10-10T1\(sequence):00:00Z", "day": day,
             "room_id": room, "room_name": name, "kind": result == "completed" ? "cleaned" : "failed", "reason": reason,
             "type": "attempt", "attempt_mode": mode, "attempt_result": result]
        }
        func room(_ id: String, _ name: String, _ status: String, events: [String], latest: [String: Any]?, outstanding: Any = NSNull(),
                  credit: [String: Any] = ["status": "full", "operation": "vacuum_mop"]) -> [String: Any] {
            ["room_id": id, "room_name": name, "required_operation": "vacuum_mop", "status": status, "credit": credit,
             "reasons_coincide": false, "occurrence_count": events.count, "first_occurred_at": "2026-10-10T11:00:00Z",
             "last_occurred_at": "2026-10-10T14:00:00Z", "last_sequence": 4, "event_ids": events,
             "latest_attempt": latest.map { $0 as Any } ?? NSNull(), "outstanding": outstanding]
        }
        let interrupted = reason("occupancy.person_arrived", "occupancy", "Person arrived")
        let deferredReason = reason("mop.clean_water_empty", "mop", "Clean water empty")
        let deferral: [String: Any] = ["id": fixtureId("e4"), "session_id": session, "sequence": 4, "occurred_at": "2026-10-10T14:00:00Z", "day": day,
                                       "room_id": fixtureId("dining_room"), "room_name": "Dining Room", "kind": "skipped", "reason": deferredReason,
                                       "type": "deferral", "outstanding_operation": "vacuum_mop"]
        let object: [String: Any] = [
            "version": 2, "complete": true, "day": day,
            "events": [attempt(fixtureId("e1"), fixtureId("kitchen"), "Kitchen", 1, "vacuum_mop", "completed"),
                       attempt(fixtureId("e2"), fixtureId("office"), "Office", 2, "vacuum_mop", "completed"),
                       attempt(fixtureId("e3"), fixtureId("living_room"), "Living Room", 3, "vacuum_mop", "interrupted", reason: interrupted),
                       deferral],
            "rooms": [
                room(fixtureId("kitchen"), "Kitchen", "completed", events: [fixtureId("e1")],
                     latest: ["event_id": fixtureId("e1"), "mode": "vacuum_mop", "result": "completed", "reason": NSNull()]),
                room(fixtureId("office"), "Office", "completed", events: [fixtureId("e2")],
                     latest: ["event_id": fixtureId("e2"), "mode": "vacuum_mop", "result": "completed", "reason": NSNull()]),
                room(fixtureId("living_room"), "Living Room", "interrupted", events: [fixtureId("e3")],
                     latest: ["event_id": fixtureId("e3"), "mode": "vacuum_mop", "result": "interrupted", "reason": interrupted],
                     outstanding: ["operation": "vacuum_mop", "reason": interrupted], credit: ["status": "none", "operation": NSNull()]),
                room(fixtureId("dining_room"), "Dining Room", "deferred", events: [fixtureId("e4")], latest: nil,
                     outstanding: ["operation": "vacuum_mop", "reason": deferredReason], credit: ["status": "none", "operation": NSNull()]),
            ],
        ]
        return JSONValue(any: object)
    }

}
