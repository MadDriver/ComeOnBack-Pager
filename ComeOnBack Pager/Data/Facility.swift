//
//  Facility.swift
//  ComeOnBack Pager
//
//  The v3 `GET /api/v3/{facility}` payload: the full roster nested in
//  `areas[].controllers` (not-signed-in controllers included, as `NOT_SIGNED_IN`),
//  plus training teams and planned positions. One fetch replaces v1's split
//  `getFacility()` + `getSignedInControllers()`.
//

import Foundation

struct Facility {
    var name: String
    var lat: Double?
    var lon: Double?
    /// Recall times are on it, and the times sent are made with it.
    var clock: FacilityClock
    var areas: [Area]
    /// Parsed for R1; the board consumes these in R2 (canned messages / teams /
    /// planned positions).
    var trainingTeams: [TrainingTeam]
    var plannedPositions: [PlannedPosition]
    /// The server's mark for which plans there are. Nil from an older server.
    var plansRev: String? = nil
}

extension Facility: Decodable {
    enum CodingKeys: String, CodingKey {
        case name, lat, lon, timeZone, areas, trainingTeams, plannedPositions, plansRev
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        lat = try? c.decode(Double.self, forKey: .lat)
        lon = try? c.decode(Double.self, forKey: .lon)
        clock = FacilityClock(zone: try? c.decode(String.self, forKey: .timeZone))
        areas = (try? c.decode(LossyArray<Area>.self, forKey: .areas))?.elements ?? []
        trainingTeams = (try? c.decode(LossyArray<TrainingTeam>.self, forKey: .trainingTeams))?.elements ?? []
        plannedPositions = (try? c.decode(LossyArray<PlannedPosition>.self, forKey: .plannedPositions))?.elements ?? []
        plansRev = try? c.decode(String.self, forKey: .plansRev)
    }
}

extension Facility {
    func getArea(forController controller: Controller) -> Area? {
        return areas.first { area in
            area.name == controller.areaString
        }
    }

    var allControllers: [Controller] {
        return self.areas.flatMap { $0.controllers }
    }
}
