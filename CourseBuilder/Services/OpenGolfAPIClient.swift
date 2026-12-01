import Foundation
import os
import CourseDataSwift

private let logger = Logger(subsystem: "golf.spot.CourseBuilder", category: "OpenGolfAPI")

/// Reads course and scorecard data from OpenGolfAPI (opengolfapi.org). Its data is licensed under
/// the Open Database License.
actor OpenGolfAPIClient {
    /// Where the API key is kept in the app's settings.
    static let apiKeyDefaultsKey = "openGolfAPIKey"
    /// The page where a free API key is issued.
    static let signUpURL = URL(string: "https://opengolfapi.org/developer")!

    // MARK: - Errors

    enum APIError: LocalizedError {
        case emptyDetails
        case httpError(Int)
        case invalidURL

        var errorDescription: String? {
            switch self {
            case .emptyDetails: "convertToCourse requires at least one CourseDetail"
            case .httpError(let code): "HTTP error \(code)"
            case .invalidURL: "Invalid URL"
            }
        }
    }

    // MARK: - Configuration

    private let apiKey: String
    private let baseURL: URL
    private let session: URLSession

    init(apiKey: String, baseURL: URL = URL(string: "https://api.opengolfapi.org/api/v1")!, session: URLSession = .shared) {
        self.apiKey = apiKey
        self.baseURL = baseURL
        self.session = session
    }

    // MARK: - API Response Types

    struct SearchResponse: Decodable {
        let courses: [CourseSearchResult]
    }

    struct CourseSearchResult: Hashable, Identifiable {
        let id: String
        let courseName: String
        let city: String?
        let state: String?
        let country: String?
        let latitude: Double?
        let longitude: Double?
        let holes: Int?
        /// How far the course is from the point searched around. Nil for a search by name.
        let distanceMiles: Double?

        /// Whether the result says where the course is. Without that, the course cannot be
        /// looked for in OpenStreetMap or shown on the map.
        var hasCoordinate: Bool {
            guard let latitude, let longitude else { return false }
            return latitude != 0 || longitude != 0
        }
    }

    struct CourseDetail {
        let id: String?
        let courseName: String
        let clubName: String
        /// The full address on one line, such as "4380 W 144th Ave, Broomfield, CO 80023, USA".
        let address: String?
        let city: String?
        let state: String?
        /// The API leaves the country out of a course's detail. `fetchCourse(_:)` takes it from
        /// the search result.
        var country: String?
        let latitude: Double?
        let longitude: Double?
        let tees: [Tee]
        let holes: [APIHole]
    }

    /// One tee for one gender. A tee played by men and women is listed twice.
    struct Tee {
        let teeName: String
        let gender: Gender
        let courseRating: Double?
        let slope: Int?
    }

    struct APIHole {
        let number: Int
        let par: Int
        /// Nil or 0 when the API has no handicap for the hole.
        let handicap: Int?
        /// Yards by tee name. The API gives the tee names in lower case.
        let yardages: [String: Int]
    }

    // MARK: - Network Methods

    func search(query: String) async throws -> SearchResponse {
        try await get("courses/search", queryItems: [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "limit", value: "50"),
        ])
    }

    /// The courses within `radiusMiles` of a coordinate, nearest first.
    func search(near coordinate: Coordinate, radiusMiles: Double = 5) async throws -> SearchResponse {
        let response: SearchResponse = try await get("courses/search", queryItems: [
            URLQueryItem(name: "lat", value: String(coordinate.lat)),
            URLQueryItem(name: "lng", value: String(coordinate.lon)),
            URLQueryItem(name: "radius_mi", value: String(radiusMiles)),
            URLQueryItem(name: "limit", value: "50"),
        ])
        return SearchResponse(courses: response.courses.sorted {
            ($0.distanceMiles ?? .greatestFiniteMagnitude) < ($1.distanceMiles ?? .greatestFiniteMagnitude)
        })
    }

    /// Fetches the course of a search result. The course's country is the search result's, since
    /// a course's detail does not have it.
    func fetchCourse(_ result: CourseSearchResult) async throws -> CourseDetail {
        var detail = try await fetchCourse(id: result.id)
        if detail.country == nil {
            detail.country = result.country
        }
        return detail
    }

    /// Fetches a course by its ID. Its country is not known.
    func fetchCourse(id: String) async throws -> CourseDetail {
        try await get("courses/\(id)")
    }

    private func get<Response: Decodable>(_ path: String, queryItems: [URLQueryItem] = []) async throws -> Response {
        guard var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false) else {
            throw APIError.invalidURL
        }
        if !queryItems.isEmpty {
            components.queryItems = queryItems
        }
        guard let url = components.url else {
            throw APIError.invalidURL
        }

        var request = URLRequest(url: url)
        request.setValue(apiKey, forHTTPHeaderField: "X-API-Key")
        logger.debug("Request: GET \(url.absoluteString, privacy: .public)")

        let (data, response) = try await session.data(for: request)
        if let httpResponse = response as? HTTPURLResponse {
            logger.debug("Response status: \(httpResponse.statusCode, privacy: .public)")
            guard (200...299).contains(httpResponse.statusCode) else {
                throw APIError.httpError(httpResponse.statusCode)
            }
        }

        do {
            return try JSONDecoder().decode(Response.self, from: data)
        } catch {
            let body = String(data: data, encoding: .utf8) ?? "<non-utf8>"
            logger.error("Decode failed: \(error, privacy: .public)\nBody: \(body, privacy: .public)")
            throw error
        }
    }

    // MARK: - Conversion

    /// Convert a single CourseDetail into a Course with sub-courses.
    static func convertToCourse(detail: CourseDetail) throws -> Course {
        return try convertToCourse(details: [detail])
    }

    /// Combines one or more results into a single course.
    ///
    /// Each result gives one sub-course, or two when it has an even number of holes, such as a
    /// front and back nine. A result named after its nines, such as "Vista/Canyon", gives one
    /// sub-course per nine. A sub-course that plays the same holes as one already taken from an
    /// earlier result is dropped, so "Vista/Canyon" and "Canyon/Sunshine" give Vista, Canyon, and
    /// Sunshine.
    ///
    /// The words that start every result's name are the club's name, and are left out of the
    /// sub-course names: "Interlocken Golf Club Eldorado Sunshine" and "Interlocken Golf Club
    /// Sunshine Vista" give the course "Interlocken Golf Club".
    ///
    /// Only the tees in a result's tee list are used. A yardage for any other tee is left out.
    ///
    /// The API has one handicap for each hole. It is stored as the men's handicap, and the
    /// women's handicap is left empty.
    static func convertToCourse(details: [CourseDetail]) throws -> Course {
        guard let first = details.first else {
            throw APIError.emptyDetails
        }

        let location = CourseLocation(
            address: streetAddress(first.address, city: first.city),
            city: first.city ?? "",
            state: first.state ?? "",
            country: first.country ?? "",
            coordinate: Coordinate(
                lat: first.latitude ?? 0,
                lon: first.longitude ?? 0
            )
        )

        let sharedName = sharedLeadingWords(of: details.map(\.courseName))
        let resultNames = details.map { detail in
            detail.courseName.split(separator: " ").dropFirst(sharedName.count).joined(separator: " ")
        }

        let namesByResult = subCourseNames(for: details, resultNames: resultNames)

        var allTeeDefinitions: [String: TeeDefinition] = [:]
        var allSubCourses: [SubCourse] = []
        // For each result, the index in `allSubCourses` of each of its sub-courses, in order.
        var subCoursesByResult: [[Int]] = []

        for (detailIndex, detail) in details.enumerated() {
            let maleTees = detail.tees.filter { $0.gender == .male }
            let femaleTees = detail.tees.filter { $0.gender == .female }

            // The hole yardages name their tees in lower case.
            var teeNamesByKey: [String: String] = [:]
            for tee in detail.tees where teeNamesByKey[tee.teeName.lowercased()] == nil {
                teeNamesByKey[tee.teeName.lowercased()] = tee.teeName
            }

            let allHoles = detail.holes.sorted { $0.number < $1.number }.map { hole -> Hole in
                var yardages: [String: Int] = [:]
                for (key, yards) in hole.yardages where yards > 0 {
                    // The holes can have yardages for a tee the course does not have, such as
                    // "web". Those are left out.
                    guard let teeName = teeNamesByKey[key.lowercased()] else { continue }
                    yardages[teeName] = yards
                }
                return Hole(
                    number: hole.number,
                    par: hole.par,
                    maleHandicap: hole.handicap ?? 0,
                    femaleHandicap: 0,
                    yardages: yardages
                )
            }

            let teeNames = Set(teeNamesByKey.values)
            for teeName in teeNames where allTeeDefinitions[teeName] == nil {
                allTeeDefinitions[teeName] = TeeDefinition(name: teeName, color: TeeDefinition.defaultColor(for: teeName))
            }

            let holeGroups = Hole.splitIntoSubCourses(allHoles, names: namesByResult[detailIndex])

            // Build sub-courses with tee information
            var resultSubCourses: [Int] = []
            for group in holeGroups {
                if let index = allSubCourses.firstIndex(where: { playsSameHoles($0, name: group.name, holes: group.holes) }) {
                    resultSubCourses.append(index)
                    continue
                }

                var subCourseTees: [String: SubCourseTee] = [:]
                for teeName in teeNames {
                    subCourseTees[teeName] = SubCourseTee(
                        male: teeInformation(maleTees.first { $0.teeName == teeName }, holes: group.holes, subCourseCount: holeGroups.count),
                        female: teeInformation(femaleTees.first { $0.teeName == teeName }, holes: group.holes, subCourseCount: holeGroups.count)
                    )
                }

                resultSubCourses.append(allSubCourses.count)
                allSubCourses.append(SubCourse(
                    name: unusedName(group.name, in: allSubCourses),
                    holes: group.holes,
                    tees: subCourseTees
                ))
            }
            subCoursesByResult.append(resultSubCourses)
        }

        if isThreePairs(subCoursesByResult, subCourseCount: allSubCourses.count) {
            solveThreePairs(&allSubCourses, details: details, subCoursesByResult: subCoursesByResult)
        }

        let clubName = sharedName.isEmpty ? first.clubName : sharedName.joined(separator: " ")
        return Course(
            name: details.count > 1 && !clubName.isEmpty ? clubName : first.courseName,
            clubName: clubName,
            location: location,
            tees: Array(allTeeDefinitions.values).sorted { teeA, teeB in
                let allHoles = allSubCourses.flatMap(\.holes)
                let totalA = allHoles.compactMap { $0.yardages[teeA.name] }.reduce(0, +)
                let totalB = allHoles.compactMap { $0.yardages[teeB.name] }.reduce(0, +)
                // Tees with the same yardage are put in name order, so the order never changes.
                return totalA != totalB ? totalA > totalB : teeA.name < teeB.name
            },
            subCourses: allSubCourses
        )
    }

    /// The street part of a one-line address: what comes before the city. "4380 W 144th Ave,
    /// Broomfield, CO 80023, USA" gives "4380 W 144th Ave".
    private static func streetAddress(_ address: String?, city: String?) -> String {
        guard let address, !address.isEmpty else { return "" }
        if let city, !city.isEmpty, let range = address.range(of: ", \(city),", options: .caseInsensitive) {
            return String(address[..<range.lowerBound])
        }
        let street = address.split(separator: ",").first.map(String.init) ?? address
        return street.trimmingCharacters(in: .whitespaces)
    }

    /// The words that start every name, when there is more than one name. Every name is left
    /// with at least one word of its own.
    private static func sharedLeadingWords(of names: [String]) -> [Substring] {
        let words = names.map { $0.split(separator: " ") }
        guard words.count > 1, var shared = words.first else { return [] }
        for other in words.dropFirst() {
            var count = 0
            while count < shared.count, count < other.count,
                  shared[count].caseInsensitiveCompare(other[count]) == .orderedSame {
                count += 1
            }
            shared = Array(shared.prefix(count))
        }
        let shortest = words.map(\.count).min() ?? 0
        return Array(shared.prefix(max(0, shortest - 1)))
    }

    /// One sub-course's values for a tee of a result that is split into `subCourseCount`
    /// sub-courses. The result's rating is shared evenly between them and is not rounded. Each
    /// gets the result's slope.
    private static func teeInformation(_ tee: Tee?, holes: [Hole], subCourseCount: Int) -> TeeInformation? {
        guard let tee else { return nil }
        let totalYards = holes.compactMap { $0.yardages[tee.teeName] }.reduce(0, +)
        let parTotal = holes.map(\.par).reduce(0, +)
        return TeeInformation(
            rating: tee.courseRating.map { $0 / Double(subCourseCount) },
            slope: tee.slope,
            totalYards: totalYards > 0 ? totalYards : nil,
            parTotal: parTotal > 0 ? parTotal : nil
        )
    }

    /// Whether the results are the three pairs of three nines, such as "Vista/Canyon",
    /// "Canyon/Sunshine", and "Vista/Sunshine".
    private static func isThreePairs(_ subCoursesByResult: [[Int]], subCourseCount: Int) -> Bool {
        subCourseCount == 3
            && subCoursesByResult.count == 3
            && subCoursesByResult.allSatisfy { $0.count == 2 }
            && Set(subCoursesByResult.map { Set($0) }) == [[0, 1], [1, 2], [0, 2]]
    }

    /// Works out each nine's own rating, slope, and handicaps from the three pairs of three nines.
    ///
    /// Each result gives the rating and slope of a pair. A nine's rating is half of the two pairs
    /// it is in, less the pair it is not in. Its slope is the same without the halving, since a
    /// pair's slope is the average of its two nines. Ratings are not rounded. A tee that is not in
    /// all three results gets no rating or slope.
    ///
    /// A nine's handicaps are its holes ranked 1 to 9 from hardest to easiest, since the numbers a
    /// result gives depend on whether the nine is played first or second.
    private static func solveThreePairs(_ subCourses: inout [SubCourse], details: [CourseDetail], subCoursesByResult: [[Int]]) {
        for index in subCourses.indices {
            let with = details.indices.filter { subCoursesByResult[$0].contains(index) }
            let without = details.indices.filter { !subCoursesByResult[$0].contains(index) }

            for teeName in subCourses[index].tees.keys {
                for gender in Gender.allCases {
                    func tee(_ result: Int) -> Tee? {
                        details[result].tees.first { $0.gender == gender && $0.teeName == teeName }
                    }
                    let first = tee(with[0])
                    let second = tee(with[1])
                    let other = tee(without[0])

                    var rating: Double?
                    var slope: Int?
                    if let first = first?.courseRating, let second = second?.courseRating, let other = other?.courseRating {
                        rating = (first + second - other) / 2
                    }
                    if let first = first?.slope, let second = second?.slope, let other = other?.slope {
                        slope = first + second - other
                    }

                    switch gender {
                    case .male:
                        subCourses[index].tees[teeName]?.male?.rating = rating
                        subCourses[index].tees[teeName]?.male?.slope = slope
                    case .female:
                        subCourses[index].tees[teeName]?.female?.rating = rating
                        subCourses[index].tees[teeName]?.female?.slope = slope
                    }
                }
            }

            let male = ranked(subCourses[index].holes.map(\.maleHandicap))
            for hole in subCourses[index].holes.indices {
                subCourses[index].holes[hole].maleHandicap = male[hole]
            }
        }
    }

    /// Each handicap's rank among `handicaps`, where 1 is the lowest. Returned unchanged when any
    /// handicap is missing.
    private static func ranked(_ handicaps: [Int]) -> [Int] {
        guard handicaps.allSatisfy({ $0 > 0 }) else { return handicaps }
        return handicaps.map { handicap in 1 + handicaps.count { $0 < handicap } }
    }

    /// The names of the sub-courses a result gives, one per sub-course.
    ///
    /// `resultNames` holds every result's name without the words they all start with.
    ///
    /// - A result named with slashes whose parts divide its holes evenly gives one sub-course per
    ///   part: "Vista/Canyon" gives Vista and Canyon.
    /// - So does a result named with words that other results also use, since those words are
    ///   the names of shared nines: "Eldorado Sunshine" next to "Sunshine Vista" and "Vista
    ///   Eldorado" gives Eldorado and Sunshine.
    /// - Any other result gives two sub-courses when it has an even number of holes, and one when
    ///   it does not, such as a 9-hole course.
    /// - When it is the only result, they are named "Front" and "Back". When several results are
    ///   combined, they are named after the result so they can be told apart.
    ///
    /// `fromNines` is true when the names are the nines named in the result's name.
    private static func subCourseNames(forResult index: Int, resultNames: [String], clubName: String, holeCount: Int) -> (names: [String], fromNines: Bool) {
        let name = resultNames[index]
        func dividesHoles(_ parts: [String]) -> Bool {
            parts.count >= 2 && holeCount > 1 && holeCount % parts.count == 0
        }

        let slashParts = name.split(separator: "/")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if dividesHoles(slashParts) {
            return (slashParts, true)
        }

        let words = name.split(separator: " ").map(String.init)
        let otherWords = Set(resultNames.indices.filter { $0 != index }.flatMap { other in
            resultNames[other].split(separator: " ").map { $0.lowercased() }
        })
        if dividesHoles(words), Set(words.map { $0.lowercased() }).count == words.count,
           words.allSatisfy({ otherWords.contains($0.lowercased()) }) {
            return (words, true)
        }

        let isSplitInTwo = holeCount > 1 && holeCount % 2 == 0
        if resultNames.count == 1 {
            return (isSplitInTwo ? ["Front", "Back"] : ["Front"], false)
        }
        let resultName = name.isEmpty ? clubName : name
        return (isSplitInTwo ? ["\(resultName) Front", "\(resultName) Back"] : [resultName], false)
    }

    /// The sub-course names of every result, in the order of each result's holes.
    ///
    /// A result named after two nines does not always list them in the order it plays them:
    /// "Vista Eldorado" can hold Eldorado's holes first. So when results share nines, each such
    /// result's two names are tried both ways round, and the way that is kept is the one where a
    /// name stands for the same holes in every result that has it. The order of the result's
    /// name is kept when it works as well as any other.
    private static func subCourseNames(for details: [CourseDetail], resultNames: [String]) -> [[String]] {
        let named = details.indices.map { index in
            subCourseNames(forResult: index, resultNames: resultNames, clubName: details[index].clubName, holeCount: details[index].holes.count)
        }
        var names = named.map(\.names)
        let halves = details.map { detail -> [[APIHole]] in
            let holes = detail.holes.sorted { $0.number < $1.number }
            let half = holes.count / 2
            return [Array(holes.prefix(half)), Array(holes.dropFirst(half))]
        }
        let reversible = details.indices.filter { named[$0].fromNines && named[$0].names.count == 2 }
        guard reversible.count >= 2, reversible.count <= 12 else { return names }

        /// How many times a name stands for different holes in two results, when the results
        /// whose bit is set in `reversed` have their names the other way round.
        func conflicts(_ reversed: Int) -> Int {
            var named: [(name: String, holes: [APIHole])] = []
            for (bit, result) in reversible.enumerated() {
                let isReversed = reversed & (1 << bit) != 0
                for half in 0..<2 {
                    named.append((names[result][isReversed ? 1 - half : half].lowercased(), halves[result][half]))
                }
            }
            var count = 0
            for first in named.indices {
                for second in named.indices where second > first && named[first].name == named[second].name {
                    if !playsSameHoles(named[first].holes, named[second].holes) { count += 1 }
                }
            }
            return count
        }

        var best = (reversed: 0, conflicts: conflicts(0))
        // Fewer results turned round wins a tie, so the names' own order is kept when it can be.
        let choices = (1..<(1 << reversible.count)).sorted { ($0.nonzeroBitCount, $0) < ($1.nonzeroBitCount, $1) }
        for reversed in choices where best.conflicts > 0 {
            let count = conflicts(reversed)
            if count < best.conflicts { best = (reversed, count) }
        }
        for (bit, result) in reversible.enumerated() where best.reversed & (1 << bit) != 0 {
            names[result].reverse()
        }
        return names
    }

    /// Whether two runs of a result's holes are the same holes: the same pars, and the same
    /// yardage on every tee both have, with at least one tee that both have.
    private static func playsSameHoles(_ first: [APIHole], _ second: [APIHole]) -> Bool {
        guard first.count == second.count, first.map(\.par) == second.map(\.par) else { return false }
        var sharesTee = false
        for (firstHole, secondHole) in zip(first, second) {
            for (tee, yardage) in firstHole.yardages {
                guard let other = secondHole.yardages[tee] else { continue }
                guard other == yardage else { return false }
                sharesTee = true
            }
        }
        return sharesTee
    }

    /// Whether a sub-course plays the same holes as `holes`: the same pars, and the same yardage
    /// on every tee both have. Handicaps are not compared, since a nine has different handicaps
    /// as a front nine than as a back nine. When the two share no tee, they must also share a name.
    private static func playsSameHoles(_ subCourse: SubCourse, name: String, holes: [Hole]) -> Bool {
        guard subCourse.holes.map(\.par) == holes.map(\.par) else { return false }
        var sharesTee = false
        for (kept, hole) in zip(subCourse.holes, holes) {
            for (tee, yardage) in hole.yardages {
                guard let keptYardage = kept.yardages[tee] else { continue }
                guard keptYardage == yardage else { return false }
                sharesTee = true
            }
        }
        return sharesTee || subCourse.name.caseInsensitiveCompare(name) == .orderedSame
    }

    /// `name`, or `name` with the lowest number added that makes it differ from every sub-course's name.
    private static func unusedName(_ name: String, in subCourses: [SubCourse]) -> String {
        func isUsed(_ candidate: String) -> Bool {
            subCourses.contains { $0.name.caseInsensitiveCompare(candidate) == .orderedSame }
        }
        guard isUsed(name) else { return name }
        var number = 2
        while isUsed("\(name) \(number)") {
            number += 1
        }
        return "\(name) \(number)"
    }
}

// MARK: - Decoding

// The API's documentation and its responses name some fields differently, such as `latitude` and
// `lat`. Both names are read.

extension OpenGolfAPIClient.CourseSearchResult: Decodable {
    private enum CodingKeys: String, CodingKey {
        case id, city, state, country, holes, lat, lng, latitude, longitude
        case courseName = "course_name"
        case countryISO = "country_iso"
        case distanceMiles = "distance_mi"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        distanceMiles = try? container.decodeIfPresent(Double.self, forKey: .distanceMiles)
        id = try container.decode(String.self, forKey: .id)
        courseName = try container.decodeIfPresent(String.self, forKey: .courseName) ?? ""
        city = try container.decodeIfPresent(String.self, forKey: .city)
        state = try container.decodeIfPresent(String.self, forKey: .state)
        country = try container.decodeIfPresent(String.self, forKey: .countryISO)
            ?? container.decodeIfPresent(String.self, forKey: .country)
        latitude = try container.decodeIfPresent(Double.self, forKey: .lat)
            ?? container.decodeIfPresent(Double.self, forKey: .latitude)
        longitude = try container.decodeIfPresent(Double.self, forKey: .lng)
            ?? container.decodeIfPresent(Double.self, forKey: .longitude)
        holes = try? container.decodeIfPresent(Int.self, forKey: .holes)
    }
}

extension OpenGolfAPIClient.CourseDetail: Decodable {
    private enum CodingKeys: String, CodingKey {
        case id, address, city, state, country, tees, holes, lat, lng, latitude, longitude
        case courseName = "course_name"
        case clubName = "club_name"
        case countryISO = "country_iso"
        case holesData = "holes_data"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id)
        courseName = try container.decodeIfPresent(String.self, forKey: .courseName) ?? ""
        clubName = try container.decodeIfPresent(String.self, forKey: .clubName) ?? courseName
        address = try container.decodeIfPresent(String.self, forKey: .address)
        city = try container.decodeIfPresent(String.self, forKey: .city)
        state = try container.decodeIfPresent(String.self, forKey: .state)
        country = try container.decodeIfPresent(String.self, forKey: .countryISO)
            ?? container.decodeIfPresent(String.self, forKey: .country)
        latitude = try container.decodeIfPresent(Double.self, forKey: .lat)
            ?? container.decodeIfPresent(Double.self, forKey: .latitude)
        longitude = try container.decodeIfPresent(Double.self, forKey: .lng)
            ?? container.decodeIfPresent(Double.self, forKey: .longitude)
        tees = try container.decodeIfPresent([OpenGolfAPIClient.Tee].self, forKey: .tees) ?? []
        // `holes` is the number of holes in a response, and the list of holes in the documentation.
        holes = try container.decodeIfPresent([OpenGolfAPIClient.APIHole].self, forKey: .holesData)
            ?? (try? container.decode([OpenGolfAPIClient.APIHole].self, forKey: .holes))
            ?? []
    }
}

extension OpenGolfAPIClient.Tee: Decodable {
    private enum CodingKeys: String, CodingKey {
        case gender, slope
        case teeName = "tee_name"
        case courseRating = "course_rating"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        teeName = try container.decode(String.self, forKey: .teeName)
        let genderName = try container.decodeIfPresent(String.self, forKey: .gender)?.lowercased() ?? ""
        gender = ["f", "w", "l"].contains(genderName.prefix(1)) ? .female : .male
        courseRating = try container.decodeIfPresent(Double.self, forKey: .courseRating)
        slope = try container.decodeIfPresent(Double.self, forKey: .slope).map { Int($0.rounded()) }
    }
}

extension OpenGolfAPIClient.APIHole: Decodable {
    private enum CodingKeys: String, CodingKey {
        case number, par, yardages
        case handicap = "handicap_index"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        number = try container.decode(Int.self, forKey: .number)
        par = try container.decodeIfPresent(Int.self, forKey: .par) ?? 0
        handicap = try container.decodeIfPresent(Int.self, forKey: .handicap)
        let yards = try container.decodeIfPresent([String: Double?].self, forKey: .yardages) ?? [:]
        yardages = yards.compactMapValues { $0.map { Int($0.rounded()) } }
    }
}
