import Foundation
import CourseDataSwift

/// One difference between a course and its ``OSMBaseline``.
struct OSMFeatureChange: Hashable, Identifiable {
    enum Action: Int, Comparable {
        case modify, multipolygon, courseOutline, create, delete

        static func < (lhs: Action, rhs: Action) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    let action: Action
    /// The course feature. Nil for a deleted feature.
    let featureID: Int?
    /// The feature's type. For a deleted feature, the type from the baseline. Not used for a
    /// course outline.
    let type: FeatureType
    let osmID: String?
    /// The baseline type, when the type changed.
    var oldType: FeatureType? = nil
    var pointsChanged = false
    /// Whether the feature's OSM element is missing its `golf` tag, such as a bunker imported from
    /// a way tagged only `natural=sand`.
    var addsGolfTag = false
    /// For a multipolygon change, and for a new fairway that is created as a multipolygon, the
    /// OSM IDs of the inner features.
    var innerOSMIDs: [String] = []
    /// For a new fairway that is created as a multipolygon, the inner features that are also new.
    /// The ones already in OSM are in ``innerOSMIDs``.
    var innerFeatureIDs: [Int] = []
    /// For a points change, the other OSM ways with nodes at the feature's new points. The way
    /// reuses their nodes, such as a fairway reshaped to follow the edge of a green.
    var sharedNodeOSMIDs: [String] = []
    /// For a course outline change, the outline to create. ``osmID`` is the misplaced element.
    var courseOutline: PendingCourseOutline? = nil

    var id: String { "\(action)-\(featureID.map(String.init) ?? "")-\(osmID ?? "")" }
}

enum OSMChangeDetector {
    /// Points closer than this are the same point. Course files store points to about 1 foot.
    static let samePointMeters = 0.5

    /// The changes between the course and the baseline: modified, then made into multipolygons,
    /// then the course outline, then created, then deleted.
    ///
    /// Point edits on a relation are sent as edits to its outer way. Features in `ignoredOSMIDs`
    /// are left out of the course on purpose, not deleted, so they are not deleted from OSM.
    static func changes(in course: Course, from baseline: OSMBaseline, ignoredOSMIDs: Set<String> = []) -> [OSMFeatureChange] {
        var changes: [OSMFeatureChange] = []
        var seen: Set<String> = []

        for feature in course.features {
            guard let osmID = feature.osmID else {
                // A new fairway with features fully inside it is created as a multipolygon.
                let inner = OSMMultipolygon.featuresInsideNewFairway(feature, course: course)
                changes.append(OSMFeatureChange(
                    action: .create,
                    featureID: feature.id,
                    type: feature.type,
                    osmID: nil,
                    innerOSMIDs: inner.compactMap(\.osmID),
                    innerFeatureIDs: inner.filter { $0.osmID == nil }.map(\.id)
                ))
                continue
            }
            seen.insert(osmID)
            guard let entry = baseline.entries[osmID] else { continue }

            let typeChanged = entry.type != feature.type
            let pointsChanged = !samePoints(Array(feature.polygon), entry.coordinates)
            // Only bunkers: water tagged only `natural=water` may be a lake that is not a hazard.
            // A type change already adds the new type's tags.
            let addsGolfTag = !typeChanged && feature.type == .bunker && entry.tags != nil && entry.tags?["golf"] == nil

            if typeChanged || pointsChanged || addsGolfTag {
                changes.append(OSMFeatureChange(
                    action: .modify,
                    featureID: feature.id,
                    type: feature.type,
                    osmID: osmID,
                    oldType: typeChanged ? entry.type : nil,
                    pointsChanged: pointsChanged,
                    addsGolfTag: addsGolfTag,
                    sharedNodeOSMIDs: pointsChanged ? sharedNodeOSMIDs(for: feature, entry: entry, in: baseline) : []
                ))
            }
        }

        let courseOSMIDs = Set(course.features.compactMap(\.osmID))
        for pending in baseline.pendingMultipolygons {
            // A fairway or inner feature deleted since the conversion was asked for is left out.
            let inner = pending.innerOSMIDs.filter(courseOSMIDs.contains)
            guard let fairway = course.features.first(where: { $0.osmID == pending.fairwayOSMID }), !inner.isEmpty else { continue }
            changes.append(OSMFeatureChange(
                action: .multipolygon,
                featureID: fairway.id,
                type: fairway.type,
                osmID: pending.fairwayOSMID,
                innerOSMIDs: inner
            ))
        }

        if let outline = baseline.pendingCourseOutline, let element = baseline.misplacedCourseElement {
            changes.append(OSMFeatureChange(
                action: .courseOutline,
                featureID: nil,
                type: .fairway,
                osmID: element.osmID,
                courseOutline: outline
            ))
        }

        for entry in baseline.entries.values.sorted(by: { $0.osmID < $1.osmID })
        where !seen.contains(entry.osmID) && !ignoredOSMIDs.contains(entry.osmID) {
            changes.append(OSMFeatureChange(action: .delete, featureID: nil, type: entry.type, osmID: entry.osmID))
        }

        // Stable sort keeps feature order within each action.
        return changes.enumerated()
            .sorted { ($0.element.action, $0.offset) < ($1.element.action, $1.offset) }
            .map(\.element)
    }

    /// The other ways in the baseline with a point at one of the feature's points that its own
    /// element does not have.
    ///
    /// Centerlines never share nodes, in either direction. OSM asks that a hole's way not be
    /// joined to tees, greens, fairways, or other features.
    static func sharedNodeOSMIDs(for feature: Feature, entry: OSMBaseline.Entry, in baseline: OSMBaseline) -> [String] {
        guard feature.type != .centerline else { return [] }
        let own = entry.coordinates
        let added = feature.polygon.filter { point in !own.contains { distanceMeters($0, point) <= samePointMeters } }
        guard !added.isEmpty else { return [] }
        return baseline.entries.values
            .filter { other in
                other.osmID != entry.osmID && other.osmID.hasPrefix("w") && other.type != .centerline
                    && other.coordinates.contains { point in added.contains { distanceMeters($0, point) <= samePointMeters } }
            }
            .map(\.osmID)
            .sorted()
    }

    /// Whether the two lists have the same number of points and each point is within
    /// ``samePointMeters`` of the point at the same position.
    static func samePoints(_ a: [Coordinate], _ b: [Coordinate]) -> Bool {
        guard a.count == b.count else { return false }
        return zip(a, b).allSatisfy { distanceMeters($0, $1) <= samePointMeters }
    }

    /// Distance in meters, flat-earth. Accurate at the short distances it is used for.
    static func distanceMeters(_ a: Coordinate, _ b: Coordinate) -> Double {
        let metersPerDegree = 111_320.0
        let dLat = (a.lat - b.lat) * metersPerDegree
        let dLon = (a.lon - b.lon) * metersPerDegree * cos((a.lat + b.lat) / 2 * .pi / 180)
        return (dLat * dLat + dLon * dLon).squareRoot()
    }
}
