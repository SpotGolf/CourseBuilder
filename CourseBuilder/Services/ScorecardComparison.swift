import Foundation
import CourseDataSwift

/// Compares a course from OpenGolfAPI with the course's scorecard, value by value.
///
/// Each sub-course is matched with a nine of the scorecard: by name first, and then by which nine
/// fits its pars and yardages best. Holes are matched by position in the nine. A tee is matched
/// by its name.
///
/// The ratings and slopes the scorecard gives are compared too. A scorecard gives them for a
/// round, such as a pair of nines, so they are compared with the round's values in the course.
///
/// A value both have, and that differs, is a discrepancy. The user has to settle each one. A
/// value only the scorecard has is a supplement, and is added to the course, such as the women's
/// handicaps that OpenGolfAPI does not have. Supplemented handicaps that cannot be right, because
/// two holes have the same one, are discrepancies too.
struct ScorecardComparison {
    enum Field: Hashable {
        case par
        case maleHandicap
        case femaleHandicap
        /// The yardage from the tee with this name in the course.
        case yardage(String)

        var label: String {
            switch self {
            case .par: "Par"
            case .maleHandicap: "Men's Handicap"
            case .femaleHandicap: "Women's Handicap"
            case .yardage(let tee): tee
            }
        }
    }

    enum Status {
        /// Both have the value, and it is the same.
        case match
        /// Only the scorecard has the value. It is added to the course.
        case supplement
        /// The scorecard does not have the value, so it could not be checked.
        case unverified
        /// The values differ, or the scorecard's value cannot be right.
        case discrepancy
    }

    struct Cell: Identifiable, Hashable {
        struct ID: Hashable {
            let subCourse: Int
            let hole: Int
            let field: Field
        }

        let id: ID
        /// Nil when OpenGolfAPI does not have the value.
        let apiValue: Int?
        /// Nil when the scorecard does not have the value.
        let scorecardValue: Int?
        let status: Status
    }

    /// The rating and slope of a round from one tee, in OpenGolfAPI and on the scorecard.
    struct RatingCell: Identifiable, Hashable {
        struct ID: Hashable {
            /// The round's sub-courses, as `ScorecardRounds.rounds(in:)` gives it.
            let round: [Int]
            let tee: String
            let gender: Gender
        }

        let id: ID
        let apiRating: Double?
        let apiSlope: Int?
        let scorecardRating: Double?
        let scorecardSlope: Int?
        let status: Status
    }

    /// Which side's rating and slope to keep for a round that differs.
    enum RatingChoice {
        case api
        case scorecard
    }

    /// The ratings and slopes the scorecard gives, in the order of the course's rounds and tees.
    private(set) var ratingCells: [RatingCell] = []

    /// The fields that are compared, in the order a scorecard lists them.
    let fields: [Field]
    private(set) var cells: [Cell.ID: Cell] = [:]
    /// The number of holes in the course and on the scorecard, when they differ. Only the holes
    /// both have are compared.
    let holeCounts: (course: Int, scorecard: Int)?

    /// The name of the scorecard's nine that each sub-course was compared with. Nil for a
    /// sub-course the scorecard has no nine for.
    let nineNames: [String?]

    init(course: Course, scorecard: ScorecardReading) {
        fields = [.par, .maleHandicap, .femaleHandicap] + course.tees.map { .yardage($0.name) }

        let courseHoleCount = course.subCourses.reduce(0) { $0 + $1.holes.count }
        let scorecardHoleCount = scorecard.nines.reduce(0) { $0 + $1.holeCount }
        // A scorecard with no holes at all, only ratings, is not a scorecard with holes missing.
        holeCounts = scorecard.nines.isEmpty || courseHoleCount == scorecardHoleCount ? nil : (courseHoleCount, scorecardHoleCount)

        let nineIndices = Self.nineIndices(for: course, in: scorecard)
        nineNames = nineIndices.map { index in index.map { scorecard.nines[$0].name } }

        for (subCourseIndex, subCourse) in course.subCourses.enumerated() {
            let nine = nineIndices[subCourseIndex].map { scorecard.nines[$0] }
            for (holeIndex, hole) in subCourse.holes.enumerated() {
                for field in fields {
                    let scorecardValue = nine.flatMap { Self.value(of: field, atHole: holeIndex, in: $0) }
                    let id = Cell.ID(subCourse: subCourseIndex, hole: holeIndex, field: field)
                    cells[id] = Self.cell(id, apiValue: Self.value(of: field, in: hole), scorecardValue: scorecardValue)
                }
            }
        }

        for field in [Field.maleHandicap, .femaleHandicap] {
            flagRepeatedSupplements(of: field)
        }
        ratingCells = Self.ratingCells(for: course, scorecard: scorecard, nineIndices: nineIndices)
    }

    // MARK: - Ratings and slopes

    private static func ratingCells(for course: Course, scorecard: ScorecardReading, nineIndices: [Int?]) -> [RatingCell] {
        let rounds = ScorecardRounds.rounds(in: course)
        let teeNames = course.tees.map(\.name) + course.comboTees.map(\.name)
        var cells: [RatingCell.ID: RatingCell] = [:]

        for rating in scorecard.ratings {
            guard let round = round(named: rating.nines, in: course, rounds: rounds, scorecard: scorecard, nineIndices: nineIndices),
                  let tee = teeNames.first(where: { $0.caseInsensitiveCompare(rating.tee) == .orderedSame }) else { continue }
            let gender: Gender = rating.isWomens ? .female : .male
            let id = RatingCell.ID(round: round, tee: tee, gender: gender)
            guard cells[id] == nil else { continue }

            let apiRating = ScorecardRounds.rating(in: course, round: round, tee: tee, gender: gender)
            let apiSlope = ScorecardRounds.slope(in: course, round: round, tee: tee, gender: gender)
            var statuses: [Status] = []
            if let scorecardRating = rating.rating {
                statuses.append(apiRating.map { abs($0 - scorecardRating) < 0.05 ? .match : .discrepancy } ?? .supplement)
            }
            if let scorecardSlope = rating.slope {
                statuses.append(apiSlope.map { $0 == scorecardSlope ? .match : .discrepancy } ?? .supplement)
            }
            let status: Status = statuses.contains(.discrepancy) ? .discrepancy : statuses.contains(.supplement) ? .supplement : .match
            cells[id] = RatingCell(
                id: id,
                apiRating: apiRating,
                apiSlope: apiSlope,
                scorecardRating: rating.rating,
                scorecardSlope: rating.slope,
                status: status
            )
        }

        return cells.values.sorted { first, second in
            let firstKey = (rounds.firstIndex(of: first.id.round) ?? 0, teeNames.firstIndex(of: first.id.tee) ?? 0, first.id.gender == .male ? 0 : 1)
            let secondKey = (rounds.firstIndex(of: second.id.round) ?? 0, teeNames.firstIndex(of: second.id.tee) ?? 0, second.id.gender == .male ? 0 : 1)
            return firstKey < secondKey
        }
    }

    /// The course's round that a rating is for, from the names of its nines. Nil when the names
    /// are not one of the course's rounds.
    ///
    /// A name is a sub-course's name, or the name of the scorecard's nine that the sub-course was
    /// compared with. A rating with no names is for the whole course, when that is one round.
    private static func round(named names: [String], in course: Course, rounds: [[Int]], scorecard: ScorecardReading, nineIndices: [Int?]) -> [Int]? {
        guard !names.isEmpty else {
            return course.subCourses.count <= 2 ? rounds.first : nil
        }
        var subCourses: Set<Int> = []
        for name in names {
            let name = normalized(name)
            guard !name.isEmpty else { return nil }
            func isNamed(_ other: String) -> Bool {
                let other = normalized(other)
                return !other.isEmpty && (other == name || other.contains(name) || name.contains(other))
            }
            let match = course.subCourses.indices.first { isNamed(course.subCourses[$0].name) }
                ?? nineIndices.indices.first { index in nineIndices[index].map { isNamed(scorecard.nines[$0].name) } ?? false }
            guard let match else { return nil }
            subCourses.insert(match)
        }
        guard subCourses.count == names.count else { return nil }
        return rounds.first { Set($0) == subCourses }
    }

    // MARK: - Matching nines

    /// For each sub-course, the index of the scorecard's nine it is compared with.
    ///
    /// A sub-course takes the nine with its name. The sub-courses left over take the nines left
    /// over in the way that makes the most pars and yardages agree. When nothing agrees, they
    /// take them in order.
    static func nineIndices(for course: Course, in scorecard: ScorecardReading) -> [Int?] {
        var indices = [Int?](repeating: nil, count: course.subCourses.count)
        var freeNines = Array(scorecard.nines.indices)

        for (subCourseIndex, subCourse) in course.subCourses.enumerated() {
            let name = normalized(subCourse.name)
            guard !name.isEmpty, let match = freeNines.first(where: { normalized(scorecard.nines[$0].name) == name }) else { continue }
            indices[subCourseIndex] = match
            freeNines.removeAll { $0 == match }
        }

        let freeSubCourses = indices.indices.filter { indices[$0] == nil }
        guard !freeSubCourses.isEmpty, !freeNines.isEmpty else { return indices }

        // Few enough to try every way of pairing them.
        var best: (score: Int, nines: [Int?])?
        func pair(_ position: Int, _ nines: [Int], _ chosen: [Int?], _ score: Int) {
            guard position < freeSubCourses.count else {
                if score > best?.score ?? -1 { best = (score, chosen) }
                return
            }
            let subCourse = course.subCourses[freeSubCourses[position]]
            for nine in nines {
                let agreement = agreement(of: subCourse, with: scorecard.nines[nine], tees: course.tees)
                pair(position + 1, nines.filter { $0 != nine }, chosen + [nine], score + agreement)
            }
            if nines.count < freeSubCourses.count - position || nines.isEmpty {
                pair(position + 1, nines, chosen + [nil], score)
            }
        }
        if freeSubCourses.count <= 6, freeNines.count <= 6 {
            pair(0, freeNines, [], 0)
        }
        let chosen = best?.nines ?? freeSubCourses.indices.map { $0 < freeNines.count ? freeNines[$0] : nil }
        for (position, subCourseIndex) in freeSubCourses.enumerated() {
            indices[subCourseIndex] = chosen[position]
        }
        return indices
    }

    /// How many pars and yardages a sub-course and a nine of the scorecard have the same.
    private static func agreement(of subCourse: SubCourse, with nine: ScorecardReading.Nine, tees: [TeeDefinition]) -> Int {
        let fields = [Field.par] + tees.map { .yardage($0.name) }
        var count = 0
        for (holeIndex, hole) in subCourse.holes.enumerated() {
            for field in fields {
                if let courseValue = value(of: field, in: hole), courseValue == value(of: field, atHole: holeIndex, in: nine) {
                    count += 1
                }
            }
        }
        return count
    }

    /// A name with only its letters and digits, in lower case, so "Beaver" is "BEAVER".
    private static func normalized(_ name: String) -> String {
        name.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// The scorecard's value for a field on a hole of a nine. Nil when it was not read.
    private static func value(of field: Field, atHole index: Int, in nine: ScorecardReading.Nine) -> Int? {
        func value(_ values: [Int?]) -> Int? { index < values.count ? values[index] : nil }
        switch field {
        case .par: return value(nine.par)
        case .maleHandicap: return value(nine.menHandicap)
        case .femaleHandicap: return value(nine.womenHandicap)
        case .yardage(let tee):
            guard let name = scorecardTeeName(for: tee, in: nine.tees.map(\.name)) else { return nil }
            return nine.tees.first { $0.name == name }.flatMap { value($0.yardages) }
        }
    }

    /// The discrepancies, in the order of the course's holes.
    var discrepancies: [Cell] {
        cells.values.filter { $0.status == .discrepancy }.sorted { first, second in
            if first.id.subCourse != second.id.subCourse { return first.id.subCourse < second.id.subCourse }
            if first.id.hole != second.id.hole { return first.id.hole < second.id.hole }
            return (fields.firstIndex(of: first.id.field) ?? 0) < (fields.firstIndex(of: second.id.field) ?? 0)
        }
    }

    /// Whether the scorecard backs the course with nothing for the user to look at.
    var isClean: Bool {
        holeCounts == nil && !cells.values.contains { $0.status == .discrepancy } && ratingDiscrepancies.isEmpty
    }

    /// The rounds whose rating or slope differs.
    var ratingDiscrepancies: [RatingCell] {
        ratingCells.filter { $0.status == .discrepancy }
    }

    /// How many values are added to the course from the scorecard.
    var supplementCount: Int {
        cells.values.count { $0.status == .supplement } + ratingCells.count { $0.status == .supplement }
    }

    /// The course with the scorecard's supplements added and each discrepancy set to the value
    /// chosen for it. A value of 0 clears a handicap or yardage. A discrepancy with no choice is
    /// left as OpenGolfAPI has it.
    ///
    /// A round's rating and slope are stored in its sub-courses the way the scorecard table does
    /// it. See `ScorecardRounds`.
    func resolved(_ course: Course, choices: [Cell.ID: Int] = [:], ratingChoices: [RatingCell.ID: RatingChoice] = [:]) -> Course {
        var course = course
        for cell in ratingCells {
            let usesScorecard: Bool
            switch cell.status {
            case .supplement: usesScorecard = true
            case .discrepancy: usesScorecard = ratingChoices[cell.id] == .scorecard
            case .match, .unverified: usesScorecard = false
            }
            guard usesScorecard else { continue }
            // For a supplement, only what OpenGolfAPI lacks is added.
            if let rating = cell.scorecardRating, cell.status == .discrepancy || cell.apiRating == nil {
                ScorecardRounds.setRating(rating, in: &course, round: cell.id.round, tee: cell.id.tee, gender: cell.id.gender)
            }
            if let slope = cell.scorecardSlope, cell.status == .discrepancy || cell.apiSlope == nil {
                ScorecardRounds.setSlope(slope, in: &course, round: cell.id.round, tee: cell.id.tee, gender: cell.id.gender)
            }
        }

        for cell in cells.values {
            let value: Int
            switch cell.status {
            case .supplement:
                guard let scorecardValue = cell.scorecardValue else { continue }
                value = scorecardValue
            case .discrepancy:
                guard let choice = choices[cell.id] else { continue }
                value = choice
            case .match, .unverified:
                continue
            }
            let id = cell.id
            switch id.field {
            case .par: course.subCourses[id.subCourse].holes[id.hole].par = value
            case .maleHandicap: course.subCourses[id.subCourse].holes[id.hole].maleHandicap = value
            case .femaleHandicap: course.subCourses[id.subCourse].holes[id.hole].femaleHandicap = value
            case .yardage(let tee): course.subCourses[id.subCourse].holes[id.hole].yardages[tee] = value > 0 ? value : nil
            }
        }

        // The totals of each sub-course's tees come from its holes.
        for index in course.subCourses.indices {
            let holes = course.subCourses[index].holes
            let parTotal = holes.map(\.par).reduce(0, +)
            for teeName in course.subCourses[index].tees.keys {
                let totalYards = holes.compactMap { $0.yardages[teeName] }.reduce(0, +)
                for gender in Gender.allCases {
                    guard var information = course.subCourses[index].tees[teeName]?.information(for: gender) else { continue }
                    information.totalYards = totalYards > 0 ? totalYards : nil
                    information.parTotal = parTotal > 0 ? parTotal : nil
                    switch gender {
                    case .male: course.subCourses[index].tees[teeName]?.male = information
                    case .female: course.subCourses[index].tees[teeName]?.female = information
                    }
                }
            }
        }
        return course
    }

    /// A hole's value for a field. Nil when the hole does not have it: a par or handicap of 0, or
    /// no yardage for the tee.
    private static func value(of field: Field, in hole: Hole) -> Int? {
        let value: Int? = switch field {
        case .par: hole.par
        case .maleHandicap: hole.maleHandicap
        case .femaleHandicap: hole.femaleHandicap
        case .yardage(let tee): hole.yardages[tee]
        }
        return value.flatMap { $0 > 0 ? $0 : nil }
    }

    private static func cell(_ id: Cell.ID, apiValue: Int?, scorecardValue: Int?) -> Cell {
        let scorecardValue = scorecardValue.flatMap { $0 > 0 ? $0 : nil }
        let status: Status = switch (apiValue, scorecardValue) {
        case (_, nil): .unverified
        case (nil, _): .supplement
        case let (apiValue?, scorecardValue?): apiValue == scorecardValue ? .match : .discrepancy
        }
        return Cell(id: id, apiValue: apiValue, scorecardValue: scorecardValue, status: status)
    }

    /// The scorecard's name for a tee of the course. Case is ignored, and the scorecard's name can
    /// have more after the tee's name, such as "Black 73.2/130".
    private static func scorecardTeeName(for teeName: String, in scorecardNames: [String]) -> String? {
        let name = teeName.lowercased()
        if let exact = scorecardNames.first(where: { $0.trimmingCharacters(in: .whitespaces).lowercased() == name }) {
            return exact
        }
        return scorecardNames.first { scorecardName in
            let lowercased = scorecardName.trimmingCharacters(in: .whitespaces).lowercased()
            guard lowercased.hasPrefix(name), let next = lowercased.dropFirst(name.count).first else { return false }
            return !next.isLetter && next != "/"
        }
    }

    /// Makes the supplements of a handicap field discrepancies when two holes of a round have the
    /// same handicap, since the scorecard was then read wrong. A round is one sub-course, or all of
    /// them when the handicaps go above nine.
    private mutating func flagRepeatedSupplements(of field: Field) {
        let supplements = cells.values.filter { $0.id.field == field && $0.status == .supplement }
        guard !supplements.isEmpty else { return }

        let values = cells.values.filter { $0.id.field == field }.compactMap { cell -> (Cell.ID, Int)? in
            guard let value = cell.status == .unverified ? cell.apiValue : cell.scorecardValue else { return nil }
            return (cell.id, value)
        }
        let isOneRound = values.contains { $0.1 > 9 }
        let groups = Dictionary(grouping: values) { isOneRound ? 0 : $0.0.subCourse }
        let hasRepeat = groups.values.contains { group in Set(group.map(\.1)).count < group.count }
        guard hasRepeat else { return }

        for cell in supplements {
            cells[cell.id] = Cell(id: cell.id, apiValue: cell.apiValue, scorecardValue: cell.scorecardValue, status: .discrepancy)
        }
    }
}

/// A course from OpenGolfAPI whose scorecard does not back it, for the user to look over.
struct ScorecardReview: Identifiable {
    let id = UUID()
    /// The course as OpenGolfAPI has it.
    let course: Course
    let comparison: ScorecardComparison
    /// The web addresses and files of the scorecard.
    let sources: [URL]

    /// Checks a course from OpenGolfAPI against the scorecard the user gave.
    ///
    /// With no scorecard, the course is returned as it is. With a scorecard that backs the course,
    /// the course is returned with the scorecard's supplements, and `supplementCount` says how
    /// many. Otherwise a review is returned for the user to settle.
    static func check(
        _ course: Course,
        against input: ScorecardInput,
        read: ([URL]) async throws -> ScorecardReading = { try await ScorecardReader.read($0) }
    ) async throws -> (course: Course, review: ScorecardReview?, supplementCount: Int?) {
        guard !input.isEmpty else { return (course, nil, nil) }
        let sources = try input.sources()
        let scorecard = try await read(sources)
        let comparison = ScorecardComparison(course: course, scorecard: scorecard)
        if comparison.isClean {
            return (comparison.resolved(course), nil, comparison.supplementCount)
        }
        return (course, ScorecardReview(course: course, comparison: comparison, sources: sources), nil)
    }
}
