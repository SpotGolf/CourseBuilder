import XCTest
@testable import CourseBuilder
import CourseDataSwift

/// The OpenGolfAPI key saved in the app's Settings. The tests run inside the app, so they share
/// its settings. Live tests are skipped when no key is saved.
private func loadAPIKey() throws -> String {
    guard let key = UserDefaults.standard.string(forKey: OpenGolfAPIClient.apiKeyDefaultsKey), !key.isEmpty else {
        throw XCTSkip("No OpenGolfAPI key is saved in the app's Settings")
    }
    return key
}

final class OpenGolfAPIClientTests: XCTestCase {
    // MARK: - Decoding

    func testParseCourseSearchResponse() throws {
        let json = """
        {
            "courses": [
                {
                    "id": "55627a34-65c8-44fe-b438-7db5c3588feb",
                    "course_name": "Broadlands Golf Course",
                    "city": "Broomfield",
                    "state": "CO",
                    "country_iso": "US",
                    "lat": 39.9565447,
                    "lng": -105.0403747,
                    "type": "Public",
                    "par": 72,
                    "holes": 18,
                    "completeness": 0
                }
            ],
            "total": 1
        }
        """.data(using: .utf8)!

        let response = try JSONDecoder().decode(OpenGolfAPIClient.SearchResponse.self, from: json)
        XCTAssertEqual(response.courses.count, 1)
        XCTAssertEqual(response.courses[0].id, "55627a34-65c8-44fe-b438-7db5c3588feb")
        XCTAssertEqual(response.courses[0].courseName, "Broadlands Golf Course")
        XCTAssertEqual(response.courses[0].city, "Broomfield")
        XCTAssertEqual(response.courses[0].country, "US")
        XCTAssertEqual(response.courses[0].latitude, 39.9565447)
        XCTAssertEqual(response.courses[0].longitude, -105.0403747)
        XCTAssertEqual(response.courses[0].holes, 18)
        XCTAssertNil(response.courses[0].distanceMiles)
    }

    /// A search around a coordinate says how far away each course is.
    func testParseCourseSearchResponseWithDistance() throws {
        let json = """
        { "courses": [{ "id": "a", "course_name": "A", "lat": 39.7, "lng": -105.0, "distance_mi": 1.82 }], "total": 1 }
        """.data(using: .utf8)!

        let response = try JSONDecoder().decode(OpenGolfAPIClient.SearchResponse.self, from: json)

        XCTAssertEqual(response.courses[0].distanceMiles, 1.82)
    }

    /// The API's documentation names the coordinate `latitude` and `longitude`. A result that is
    /// missing its city must not make the whole search response fail to decode.
    func testParseCourseSearchResponseWithDocumentedNamesAndMissingCity() throws {
        let json = """
        {
            "courses": [
                { "id": "a", "course_name": "Legacy", "state": "CO", "latitude": 39.7, "longitude": -105.0 },
                { "id": "b", "course_name": "Legacy Ridge Golf Club", "city": "Westminster", "state": "CO" }
            ]
        }
        """.data(using: .utf8)!

        let response = try JSONDecoder().decode(OpenGolfAPIClient.SearchResponse.self, from: json)
        XCTAssertEqual(response.courses.count, 2)
        XCTAssertNil(response.courses[0].city)
        XCTAssertEqual(response.courses[0].latitude, 39.7)
        XCTAssertEqual(response.courses[0].longitude, -105.0)
        XCTAssertEqual(response.courses[1].city, "Westminster")
    }

    func testSearchResultWithoutCoordinateIsNotUsable() throws {
        let json = """
        {
            "courses": [
                { "id": "a", "course_name": "A", "city": "Denver", "lat": 39.7, "lng": -105.0 },
                { "id": "b", "course_name": "B", "city": "Denver" },
                { "id": "c", "course_name": "C", "city": "Denver", "lat": 39.7 },
                { "id": "d", "course_name": "D", "city": "Denver", "lat": 0, "lng": 0 }
            ]
        }
        """.data(using: .utf8)!

        let response = try JSONDecoder().decode(OpenGolfAPIClient.SearchResponse.self, from: json)

        XCTAssertEqual(response.courses.filter(\.hasCoordinate).map(\.id), ["a"])
    }

    func testParseCourseDetailResponse() throws {
        let json = """
        {
            "id": "55627a34-65c8-44fe-b438-7db5c3588feb",
            "course_name": "Broadlands Golf Course",
            "club_name": "The Broadlands Golf Club",
            "city": "Broomfield",
            "state": "CO",
            "lat": 39.9565447,
            "lng": -105.0403747,
            "par": 72,
            "holes": 2,
            "address": "4380 W 144th Ave, Broomfield, CO 80023, USA",
            "postal_code": "80023",
            "tees": [
                { "tee_key": "black-male", "tee_name": "Black", "tee_color": "black", "gender": "Male", "course_rating": 73.5, "slope": 137, "par": 72, "yardage": 7289 },
                { "tee_key": "gold-blue-male", "tee_name": "Gold/Blue", "tee_color": "blue", "gender": "Male", "course_rating": 68.5, "slope": 122, "par": 72, "yardage": 6350 },
                { "tee_key": "red-female", "tee_name": "Red", "tee_color": "red", "gender": "Female", "course_rating": 69.1, "slope": 121, "par": 72, "yardage": 5200 },
                { "tee_key": "red-male", "tee_name": "Red", "tee_color": "red", "gender": "Male", "course_rating": 64.1, "slope": 110, "par": 72, "yardage": 5200 }
            ],
            "holes_data": [
                { "number": 1, "par": 4, "handicap_index": 13, "yardages": { "web": 405, "black": 401, "gold/blue": 344, "red": 298 }, "tee_coords": null, "hazards": [] },
                { "number": 2, "par": 5, "handicap_index": 3, "yardages": { "web": 560, "black": 545, "gold/blue": 500, "red": 430 }, "tee_coords": null, "hazards": [] }
            ],
            "climate": { "season_start": 2 }
        }
        """.data(using: .utf8)!

        let detail = try JSONDecoder().decode(OpenGolfAPIClient.CourseDetail.self, from: json)
        let course = try OpenGolfAPIClient.convertToCourse(detail: detail)

        XCTAssertEqual(course.name, "Broadlands Golf Course")
        XCTAssertEqual(course.clubName, "The Broadlands Golf Club")
        XCTAssertEqual(course.location.address, "4380 W 144th Ave")
        XCTAssertEqual(course.location.city, "Broomfield")
        XCTAssertEqual(course.location.state, "CO")
        // A course's detail does not say which country it is in.
        XCTAssertEqual(course.location.country, "")
        XCTAssertEqual(course.location.coordinate, Coordinate(lat: 39.9565447, lon: -105.0403747))

        // "web" has yardages and is not in the tee list, so it is not a tee. Longest tee first.
        XCTAssertEqual(course.tees.map(\.name), ["Black", "Gold/Blue", "Red"])

        // Should have Front and Back sub-courses
        XCTAssertEqual(course.subCourses.count, 2)
        XCTAssertEqual(course.subCourses[0].name, "Front")
        XCTAssertEqual(course.subCourses[1].name, "Back")

        // Front sub-course gets hole 1 (renumbered to 1)
        let front = course.subCourses[0].holes
        XCTAssertEqual(front.count, 1)
        XCTAssertEqual(front[0].par, 4)
        XCTAssertEqual(front[0].yardages, ["Black": 401, "Gold/Blue": 344, "Red": 298])

        // Back sub-course gets hole 2 (renumbered to 1)
        let back = course.subCourses[1].holes
        XCTAssertEqual(back.count, 1)
        XCTAssertEqual(back[0].number, 1)
        XCTAssertEqual(back[0].par, 5)

        // The API's one handicap is the men's handicap.
        XCTAssertEqual(front[0].maleHandicap, 13)
        XCTAssertEqual(back[0].maleHandicap, 3)
        XCTAssertEqual(front[0].femaleHandicap, 0)

        // Each sub-course gets half of course_rating, not rounded, and the whole slope
        for subCourse in course.subCourses {
            XCTAssertEqual(subCourse.tees["Black"]?.male?.rating, 36.75)
            XCTAssertEqual(subCourse.tees["Black"]?.male?.slope, 137)
            XCTAssertNil(subCourse.tees["Black"]?.female)
            XCTAssertEqual(subCourse.tees["Red"]?.female?.rating, 34.55)
            XCTAssertEqual(subCourse.tees["Red"]?.female?.slope, 121)
            XCTAssertEqual(subCourse.tees["Red"]?.male?.slope, 110)
            XCTAssertNil(subCourse.tees["Web"])
        }
    }

    /// A course with no tees or holes yet must still decode.
    func testParseCourseDetailWithoutScorecard() throws {
        let json = """
        { "id": "a", "course_name": "New Course", "city": "Denver", "state": "CO", "latitude": 39.7, "longitude": -105.0, "holes": 18 }
        """.data(using: .utf8)!

        let detail = try JSONDecoder().decode(OpenGolfAPIClient.CourseDetail.self, from: json)

        XCTAssertEqual(detail.clubName, "New Course")
        XCTAssertEqual(detail.latitude, 39.7)
        XCTAssertTrue(detail.tees.isEmpty)
        XCTAssertTrue(detail.holes.isEmpty)
    }

    // MARK: - Live API

    func testLiveSearchAPI() async throws {
        let apiKey = try loadAPIKey()
        let client = OpenGolfAPIClient(apiKey: apiKey)
        let response = try await client.search(query: "Broadlands")
        XCTAssertFalse(response.courses.isEmpty, "Expected at least one search result")
        print("Search returned \(response.courses.count) results:")
        for course in response.courses {
            print("  [\(course.id)] \(course.courseName) (\(course.city ?? ""), \(course.state ?? ""))")
        }
    }

    func testLiveFetchCourse() async throws {
        let apiKey = try loadAPIKey()
        let client = OpenGolfAPIClient(apiKey: apiKey)

        let response = try await client.search(query: "Broadlands")
        let firstResult = try XCTUnwrap(response.courses.first)

        let detail = try await client.fetchCourse(firstResult)
        XCTAssertEqual(detail.country, "US")
        let course = try OpenGolfAPIClient.convertToCourse(detail: detail)

        XCTAssertFalse(course.name.isEmpty)
        XCTAssertFalse(course.subCourses.isEmpty, "Expected sub-courses")
        XCTAssertFalse(course.tees.isEmpty, "Expected tees")

        print("Converted: \(course.name), \(course.subCourses.count) sub-courses, \(course.tees.count) tees")
        for sub in course.subCourses {
            print("  \(sub.name): \(sub.holes.count) holes")
        }
    }

    /// Interlocken's three results name their nines in the other order from their holes. The
    /// first hole from the Black tee tells the nines apart on the club's scorecard.
    func testLiveInterlockenNinesGetTheirOwnNames() async throws {
        let client = OpenGolfAPIClient(apiKey: try loadAPIKey())

        let results = try await client.search(query: "Interlocken").courses.filter { $0.city == "Broomfield" }
        var details: [OpenGolfAPIClient.CourseDetail] = []
        for result in results {
            details.append(try await client.fetchCourse(result))
        }
        let course = try OpenGolfAPIClient.convertToCourse(details: details)

        XCTAssertEqual(course.subCourses.count, 3)
        let firstBlackYardage = Dictionary(uniqueKeysWithValues: course.subCourses.map { ($0.name, $0.holes[0].yardages["Black"]) })
        XCTAssertEqual(firstBlackYardage, ["Vista": 427, "Sunshine": 408, "Eldorado": 416])
    }

    // MARK: - Combining results

    /// The pars of a nine. Yardages are `firstYardage`, `firstYardage + 1`, and so on.
    private static let ninePars = [4, 4, 3, 5, 4, 4, 3, 5, 4]

    /// A result whose tees all have the same holes, rating, and slope. Each nine is given by its
    /// first yardage. Its holes get handicaps that go up by two, as on a front or back nine.
    private func makeDetail(
        id: String,
        name: String,
        club: String = "Test Club",
        nines: [Int],
        rating: Double? = 72.0,
        slope: Int? = 130,
        tees: [String] = ["Blue"],
        femaleTees: [String] = [],
        hasHandicaps: Bool = true
    ) -> OpenGolfAPIClient.CourseDetail {
        var holes: [OpenGolfAPIClient.APIHole] = []
        for (nineIndex, firstYardage) in nines.enumerated() {
            for (holeIndex, par) in Self.ninePars.enumerated() {
                var yardages: [String: Int] = [:]
                for tee in Set(tees + femaleTees) {
                    yardages[tee.lowercased()] = firstYardage + holeIndex
                }
                holes.append(OpenGolfAPIClient.APIHole(
                    number: holes.count + 1,
                    par: par,
                    handicap: hasHandicaps ? holeIndex * 2 + 1 + nineIndex : nil,
                    yardages: yardages
                ))
            }
        }
        func teeList(_ names: [String], gender: Gender) -> [OpenGolfAPIClient.Tee] {
            names.map { OpenGolfAPIClient.Tee(teeName: $0, gender: gender, courseRating: rating, slope: slope) }
        }
        return OpenGolfAPIClient.CourseDetail(
            id: id,
            courseName: name,
            clubName: club,
            address: nil,
            city: "Denver",
            state: "CO",
            country: "US",
            latitude: 39.7,
            longitude: -105.0,
            tees: teeList(tees, gender: .male) + teeList(femaleTees, gender: .female),
            holes: holes
        )
    }

    func testResultNamedWithSlashGivesOneSubCoursePerPart() throws {
        let course = try OpenGolfAPIClient.convertToCourse(detail: makeDetail(id: "a", name: "Vista/Canyon", nines: [300, 400]))

        XCTAssertEqual(course.subCourses.map(\.name), ["Vista", "Canyon"])
    }

    func testNineHoleResultsAreNamedAfterTheResult() throws {
        let course = try OpenGolfAPIClient.convertToCourse(details: [
            makeDetail(id: "7k2m9qb1", name: "Front Nine", nines: [300]),
            makeDetail(id: "7k2m9qb2", name: "Back Nine", nines: [400])
        ])

        XCTAssertEqual(course.subCourses.map(\.name), ["Front Nine", "Back Nine"])
    }

    func testConvertToCourseSortsTeesByDescendingTotalYardage() throws {
        func hole(_ number: Int, red: Int, blue: Int, white: Int) -> OpenGolfAPIClient.APIHole {
            OpenGolfAPIClient.APIHole(number: number, par: 4, handicap: number, yardages: ["red": red, "blue": blue, "white": white])
        }
        let detail = OpenGolfAPIClient.CourseDetail(
            id: "a",
            courseName: "Sort Test Course",
            clubName: "Sort Test Club",
            address: nil,
            city: "Denver",
            state: "CO",
            country: "US",
            latitude: 39.7,
            longitude: -105.0,
            // The shortest tee is first.
            tees: ["Red", "Blue", "White"].map { OpenGolfAPIClient.Tee(teeName: $0, gender: .male, courseRating: 70, slope: 120) },
            holes: [
                hole(1, red: 300, blue: 420, white: 370),
                hole(2, red: 310, blue: 430, white: 380)
            ]
        )

        let course = try OpenGolfAPIClient.convertToCourse(detail: detail)

        XCTAssertEqual(course.tees.map(\.name), ["Blue", "White", "Red"])
    }

    // MARK: - Rating, slope, and handicaps

    func testEighteenHoleResultSplitsRatingAndKeepsSlopeAndHandicaps() throws {
        let course = try OpenGolfAPIClient.convertToCourse(details: [
            makeDetail(id: "a", name: "Broadlands Golf Course", nines: [300, 400], rating: 73.5, slope: 137, femaleTees: ["Red"])
        ])

        for subCourse in course.subCourses {
            XCTAssertEqual(subCourse.tees["Blue"]?.male?.rating, 36.75)
            XCTAssertEqual(subCourse.tees["Blue"]?.male?.slope, 137)
            XCTAssertNil(subCourse.tees["Blue"]?.female)
            XCTAssertEqual(subCourse.tees["Red"]?.female?.rating, 36.75)
            XCTAssertEqual(subCourse.tees["Red"]?.female?.slope, 137)
        }
        XCTAssertEqual(course.teeInformation(subCourseIndices: [0, 1], tee: "Blue", gender: .male)?.rating, 73.5)
        XCTAssertEqual(course.teeInformation(subCourseIndices: [0, 1], tee: "Blue", gender: .male)?.slope, 137)

        // Handicaps are stored as the scorecard prints them. The API has none for women.
        XCTAssertEqual(course.subCourses[0].holes.map(\.maleHandicap), [1, 3, 5, 7, 9, 11, 13, 15, 17])
        XCTAssertEqual(course.subCourses[1].holes.map(\.maleHandicap), [2, 4, 6, 8, 10, 12, 14, 16, 18])
        XCTAssertEqual(course.subCourses[0].holes.map(\.femaleHandicap), Array(repeating: 0, count: 9))
        XCTAssertEqual(course.subCourses[1].holes.map(\.femaleHandicap), Array(repeating: 0, count: 9))
    }

    func testNineHoleResultKeepsItsRating() throws {
        let course = try OpenGolfAPIClient.convertToCourse(details: [
            makeDetail(id: "a", name: "Short Course", nines: [300], rating: 35.4, slope: 121)
        ])

        XCTAssertEqual(course.subCourses[0].tees["Blue"]?.male?.rating, 35.4)
        XCTAssertEqual(course.subCourses[0].tees["Blue"]?.male?.slope, 121)
    }

    /// Vista is 35.0 / 120, Canyon is 36.2 / 130, and Sunshine is 37.1 / 140. A pair's rating is
    /// the sum of its nines' ratings, and its slope is their average.
    private func threePairs(sunshineTees: [String] = ["Blue"], hasHandicaps: Bool = true) -> [OpenGolfAPIClient.CourseDetail] {
        [
            makeDetail(id: "a", name: "Vista/Canyon", nines: [300, 400], rating: 71.2, slope: 125, femaleTees: ["Blue"], hasHandicaps: hasHandicaps),
            makeDetail(id: "b", name: "Canyon/Sunshine", nines: [400, 500], rating: 73.3, slope: 135, tees: sunshineTees, femaleTees: ["Blue"], hasHandicaps: hasHandicaps),
            makeDetail(id: "c", name: "Vista/Sunshine", nines: [300, 500], rating: 72.1, slope: 130, femaleTees: ["Blue"], hasHandicaps: hasHandicaps)
        ]
    }

    func testThreePairsGiveEachNineItsOwnRatingAndSlope() throws {
        let course = try OpenGolfAPIClient.convertToCourse(details: threePairs())

        XCTAssertEqual(course.subCourses.map(\.name), ["Vista", "Canyon", "Sunshine"])
        for gender in Gender.allCases {
            let information = course.subCourses.map { $0.tees["Blue"]?.information(for: gender) }
            XCTAssertEqual(information[0]?.rating ?? 0, 35.0, accuracy: 1e-9)
            XCTAssertEqual(information[1]?.rating ?? 0, 36.2, accuracy: 1e-9)
            XCTAssertEqual(information[2]?.rating ?? 0, 37.1, accuracy: 1e-9)
            XCTAssertEqual(information.map { $0?.slope }, [120, 130, 140])
            XCTAssertEqual(information.map { $0?.parTotal }, [36, 36, 36])
        }

        // A round over two nines gives back the pair's own values.
        let round = course.teeInformation(subCourseIndices: [1, 2], tee: "Blue", gender: .male)
        XCTAssertEqual(round?.rating, 73.3)
        XCTAssertEqual(round?.slope, 135)
    }

    func testThreePairsDoNotDependOnTheOrderOfTheResults() throws {
        let details = threePairs()
        let course = try OpenGolfAPIClient.convertToCourse(details: [details[2], details[1], details[0]])

        XCTAssertEqual(course.subCourses.map(\.name), ["Vista", "Sunshine", "Canyon"])
        XCTAssertEqual(course.subCourses.map { $0.tees["Blue"]?.male?.slope }, [120, 140, 130])
        XCTAssertEqual(course.subCourses[1].tees["Blue"]?.male?.rating ?? 0, 37.1, accuracy: 1e-9)
    }

    func testThreePairsRankEachNinesHandicaps() throws {
        let course = try OpenGolfAPIClient.convertToCourse(details: threePairs())

        for subCourse in course.subCourses {
            XCTAssertEqual(subCourse.holes.map(\.maleHandicap), [1, 2, 3, 4, 5, 6, 7, 8, 9], subCourse.name)
        }
    }

    func testThreePairsLeaveMissingHandicapsAlone() throws {
        let course = try OpenGolfAPIClient.convertToCourse(details: threePairs(hasHandicaps: false))

        XCTAssertEqual(course.subCourses[0].holes.map(\.maleHandicap), Array(repeating: 0, count: 9))
        XCTAssertEqual(course.subCourses[0].holes.map(\.femaleHandicap), Array(repeating: 0, count: 9))
    }

    func testThreePairsSkipATeeThatIsNotInAllThreeResults() throws {
        let course = try OpenGolfAPIClient.convertToCourse(details: threePairs(sunshineTees: ["Blue", "Gold"]))

        // Gold is only in Canyon/Sunshine, and Canyon was taken from Vista/Canyon.
        XCTAssertNil(course.subCourses[1].tees["Gold"])
        let gold = try XCTUnwrap(course.subCourses[2].tees["Gold"]?.male)
        XCTAssertNil(gold.rating)
        XCTAssertNil(gold.slope)
        XCTAssertEqual(gold.parTotal, 36)
        XCTAssertEqual(course.subCourses[2].tees["Blue"]?.male?.slope, 140)
    }

    func testResultsThatAreNotThreePairsKeepTheirOwnValues() throws {
        let course = try OpenGolfAPIClient.convertToCourse(details: [
            makeDetail(id: "a", name: "North", nines: [300, 400], rating: 71.0, slope: 125),
            makeDetail(id: "b", name: "South", nines: [500, 600], rating: 73.0, slope: 135)
        ])

        XCTAssertEqual(course.subCourses.map { $0.tees["Blue"]?.male?.rating }, [35.5, 35.5, 36.5, 36.5])
        XCTAssertEqual(course.subCourses.map { $0.tees["Blue"]?.male?.slope }, [125, 125, 135, 135])
        XCTAssertEqual(course.subCourses[2].holes.map(\.maleHandicap), [1, 3, 5, 7, 9, 11, 13, 15, 17])
    }

    // MARK: - Combining results (continued)

    /// OpenGolfAPI lists a 27-hole club as its three pairs of nines, each named after the club
    /// and the two nines.
    func testThreePairsNamedAfterTheClubAndTheirNines() throws {
        let course = try OpenGolfAPIClient.convertToCourse(details: [
            makeDetail(id: "a", name: "Interlocken Golf Club Eldorado Sunshine", club: "Interlocken Golf Club Eldorado Sunshine", nines: [300, 400], rating: 71.2, slope: 125),
            makeDetail(id: "b", name: "Interlocken Golf Club Sunshine Vista", club: "Interlocken Golf Club Sunshine Vista", nines: [400, 500], rating: 73.3, slope: 135),
            makeDetail(id: "c", name: "Interlocken Golf Club Vista Eldorado", club: "Interlocken Golf Club Vista Eldorado", nines: [500, 300], rating: 72.1, slope: 130)
        ])

        XCTAssertEqual(course.name, "Interlocken Golf Club")
        XCTAssertEqual(course.clubName, "Interlocken Golf Club")
        XCTAssertEqual(course.subCourses.map(\.name), ["Eldorado", "Sunshine", "Vista"])
        XCTAssertEqual(course.subCourses.map(\.holes.count), [9, 9, 9])
        XCTAssertEqual(course.subCourses.map { $0.tees["Blue"]?.male?.slope }, [120, 130, 140])
    }

    /// OpenGolfAPI names Interlocken's results with their nines the other way round: "Eldorado
    /// Sunshine" holds Sunshine's holes and then Eldorado's.
    func testNinesNamedInTheOtherOrderStillGetTheirOwnNames() throws {
        let course = try OpenGolfAPIClient.convertToCourse(details: [
            makeDetail(id: "a", name: "Interlocken Golf Club Eldorado Sunshine", nines: [400, 300], rating: 71.2, slope: 125),
            makeDetail(id: "b", name: "Interlocken Golf Club Sunshine Vista", nines: [500, 400], rating: 73.3, slope: 135),
            makeDetail(id: "c", name: "Interlocken Golf Club Vista Eldorado", nines: [300, 500], rating: 72.1, slope: 130)
        ])

        XCTAssertEqual(course.subCourses.map(\.name), ["Sunshine", "Eldorado", "Vista"])
        XCTAssertEqual(course.subCourses.map { $0.holes[0].yardages["Blue"] }, [400, 300, 500])
    }

    func testOnlyTheResultNamedInTheOtherOrderIsTurnedRound() throws {
        let course = try OpenGolfAPIClient.convertToCourse(details: [
            makeDetail(id: "a", name: "Vista/Canyon", nines: [300, 400], rating: 71.2, slope: 125),
            // Sunshine's holes come first here.
            makeDetail(id: "b", name: "Canyon/Sunshine", nines: [500, 400], rating: 73.3, slope: 135),
            makeDetail(id: "c", name: "Vista/Sunshine", nines: [300, 500], rating: 72.1, slope: 130)
        ])

        XCTAssertEqual(course.subCourses.map(\.name), ["Vista", "Canyon", "Sunshine"])
        XCTAssertEqual(course.subCourses.map { $0.holes[0].yardages["Blue"] }, [300, 400, 500])
    }

    func testCoursesOfOneClubAreNamedWithoutTheClub() throws {
        let course = try OpenGolfAPIClient.convertToCourse(details: [
            makeDetail(id: "a", name: "Pine Valley Blue Heron", club: "Pine Valley Blue Heron", nines: [300, 400]),
            makeDetail(id: "b", name: "Pine Valley Red Fox", club: "Pine Valley Red Fox", nines: [500, 600])
        ])

        XCTAssertEqual(course.name, "Pine Valley")
        // "Blue Heron" is one course, not the nines Blue and Heron, since no other result uses those words.
        XCTAssertEqual(course.subCourses.map(\.name), ["Blue Heron Front", "Blue Heron Back", "Red Fox Front", "Red Fox Back"])
    }

    func testCombinesThreeNineHoleResults() throws {
        let course = try OpenGolfAPIClient.convertToCourse(details: [
            makeDetail(id: "a", name: "Eldorado", nines: [300]),
            makeDetail(id: "b", name: "Vista", nines: [400]),
            makeDetail(id: "c", name: "Sunshine", nines: [500])
        ])

        XCTAssertEqual(course.name, "Test Club")
        XCTAssertEqual(course.subCourses.map(\.name), ["Eldorado", "Vista", "Sunshine"])
        XCTAssertEqual(course.subCourses.map(\.holes.count), [9, 9, 9])
        XCTAssertEqual(course.subCourses[1].holes[0].yardages["Blue"], 400)
    }

    func testCombinesPairedResultsThatShareNines() throws {
        // Canyon is a back nine in the first result and a front nine in the second, so its
        // handicaps differ between them.
        let course = try OpenGolfAPIClient.convertToCourse(details: [
            makeDetail(id: "a", name: "Vista/Canyon", nines: [300, 400]),
            makeDetail(id: "b", name: "Canyon/Sunshine", nines: [400, 500]),
            makeDetail(id: "c", name: "Vista/Sunshine", nines: [300, 500])
        ])

        XCTAssertEqual(course.name, "Test Club")
        XCTAssertEqual(course.subCourses.map(\.name), ["Vista", "Canyon", "Sunshine"])
        XCTAssertEqual(course.subCourses.map(\.holes.count), [9, 9, 9])
        XCTAssertEqual(course.subCourses.map { $0.holes[0].yardages["Blue"] }, [300, 400, 500])
    }

    func testSingleEighteenHoleResultIsFrontAndBack() throws {
        let course = try OpenGolfAPIClient.convertToCourse(details: [
            makeDetail(id: "a", name: "Broadlands Golf Course", nines: [300, 400])
        ])

        XCTAssertEqual(course.name, "Broadlands Golf Course")
        XCTAssertEqual(course.subCourses.map(\.name), ["Front", "Back"])
        XCTAssertEqual(course.subCourses.map(\.holes.count), [9, 9])
    }

    func testSingleNineHoleResultIsOneSubCourse() throws {
        let course = try OpenGolfAPIClient.convertToCourse(details: [
            makeDetail(id: "a", name: "Short Course", nines: [300])
        ])

        XCTAssertEqual(course.name, "Short Course")
        XCTAssertEqual(course.subCourses.map(\.name), ["Front"])
        XCTAssertEqual(course.subCourses[0].holes.count, 9)
    }

    func testCombinedEighteenHoleResultsAreNamedAfterTheResult() throws {
        let course = try OpenGolfAPIClient.convertToCourse(details: [
            makeDetail(id: "a", name: "North", nines: [300, 400]),
            makeDetail(id: "b", name: "South", nines: [500, 600])
        ])

        XCTAssertEqual(course.subCourses.map(\.name), ["North Front", "North Back", "South Front", "South Back"])
    }

    func testDifferentNinesWithTheSameNameAreBothKept() throws {
        let course = try OpenGolfAPIClient.convertToCourse(details: [
            makeDetail(id: "a", name: "Nine", nines: [300]),
            makeDetail(id: "b", name: "Nine", nines: [400])
        ])

        XCTAssertEqual(course.subCourses.map(\.name), ["Nine", "Nine 2"])
    }

    func testSameResultSelectedTwiceIsNotRepeated() throws {
        let course = try OpenGolfAPIClient.convertToCourse(details: [
            makeDetail(id: "a", name: "Eldorado", nines: [300]),
            makeDetail(id: "b", name: "Eldorado Nine", nines: [300])
        ])

        XCTAssertEqual(course.subCourses.map(\.name), ["Eldorado"])
    }

    func testConvertToCourseUsesTheCountryOfTheDetail() throws {
        var detail = makeDetail(id: "a", name: "Old Course", nines: [300, 400])
        detail.country = "GB"

        XCTAssertEqual(try OpenGolfAPIClient.convertToCourse(detail: detail).location.country, "GB")
    }

    func testConvertToCourseEmptyDetailsThrows() {
        XCTAssertThrowsError(try OpenGolfAPIClient.convertToCourse(details: [])) { error in
            XCTAssertTrue(error is OpenGolfAPIClient.APIError)
        }
    }
}
