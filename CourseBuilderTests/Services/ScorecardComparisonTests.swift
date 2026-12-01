import Foundation
import Testing
@testable import CourseBuilder
import CourseDataSwift

struct ScorecardComparisonTests {
    typealias ID = ScorecardComparison.Cell.ID

    /// A course with a Front and a Back of `holesPerNine` holes. Hole `n` of the round is a par 4
    /// with men's handicap `n` and `400 + n` yards from the Blue tee.
    private func makeCourse(holesPerNine: Int = 2, femaleHandicaps: Bool = false) -> Course {
        func nine(_ name: String, offset: Int) -> SubCourse {
            SubCourse(
                name: name,
                holes: (1...holesPerNine).map { number in
                    Hole(
                        number: number,
                        par: 4,
                        maleHandicap: offset + number,
                        femaleHandicap: femaleHandicaps ? offset + number : 0,
                        yardages: ["Blue": 400 + offset + number]
                    )
                },
                tees: ["Blue": SubCourseTee(male: TeeInformation(rating: 35, slope: 120, totalYards: 0, parTotal: 0))]
            )
        }
        return Course(
            name: "Course",
            location: CourseLocation(address: "", city: "Denver", state: "CO", country: "US", coordinate: Coordinate(lat: 0, lon: 0)),
            tees: [TeeDefinition(name: "Blue", color: "#0000FF")],
            subCourses: [nine("Front", offset: 0), nine("Back", offset: holesPerNine)]
        )
    }

    /// A scorecard with the same values as `makeCourse`, with `change` applied to each hole. The
    /// holes are split into nines of `perNine` holes, named like the course's sub-courses.
    private func makeScorecard(
        holes: Int = 4,
        perNine: Int = 2,
        tee: String = "Blue",
        names: [String] = ["Front", "Back"],
        change: (inout Hole) -> Void = { _ in }
    ) -> ScorecardReading {
        let all = (1...holes).map { number in
            var hole = Hole(number: number, par: 4, maleHandicap: number, yardages: ["Blue": 400 + number])
            change(&hole)
            return hole
        }
        func optional(_ value: Int?) -> Int? { value.flatMap { $0 > 0 ? $0 : nil } }
        let nines = stride(from: 0, to: holes, by: perNine).enumerated().map { index, start in
            let holes = all[start..<min(start + perNine, all.count)]
            return ScorecardReading.Nine(
                name: index < names.count ? names[index] : "",
                par: holes.map { optional($0.par) },
                menHandicap: holes.map { optional($0.maleHandicap) },
                womenHandicap: holes.map { optional($0.femaleHandicap) },
                tees: [ScorecardReading.Tee(name: tee, yardages: holes.map { optional($0.yardages["Blue"]) })]
            )
        }
        return ScorecardReading(nines: nines)
    }

    @Test func matchingScorecardIsClean() {
        let comparison = ScorecardComparison(course: makeCourse(), scorecard: makeScorecard())

        #expect(comparison.isClean)
        #expect(comparison.discrepancies.isEmpty)
        #expect(comparison.supplementCount == 0)
        #expect(comparison.cells[ID(subCourse: 1, hole: 0, field: .yardage("Blue"))]?.status == .match)
        // The scorecard has no women's handicaps, so they could not be checked.
        #expect(comparison.cells[ID(subCourse: 0, hole: 0, field: .femaleHandicap)]?.status == .unverified)
    }

    @Test func differingValuesAreDiscrepanciesInHoleOrder() {
        let scorecard = makeScorecard { hole in
            if hole.number == 3 { hole.par = 5 }
            if hole.number == 2 { hole.yardages["Blue"] = 999 }
        }

        let comparison = ScorecardComparison(course: makeCourse(), scorecard: scorecard)

        #expect(!comparison.isClean)
        #expect(comparison.discrepancies.map(\.id) == [
            ID(subCourse: 0, hole: 1, field: .yardage("Blue")),
            ID(subCourse: 1, hole: 0, field: .par)
        ])
        #expect(comparison.discrepancies[1].apiValue == 4)
        #expect(comparison.discrepancies[1].scorecardValue == 5)
    }

    @Test func womensHandicapsAreAddedFromTheScorecard() {
        let scorecard = makeScorecard { $0.femaleHandicap = 5 - $0.number }
        let course = makeCourse()

        let comparison = ScorecardComparison(course: course, scorecard: scorecard)
        let resolved = comparison.resolved(course)

        #expect(comparison.isClean)
        #expect(comparison.supplementCount == 4)
        #expect(resolved.subCourses.flatMap(\.holes).map(\.femaleHandicap) == [4, 3, 2, 1])
        #expect(resolved.subCourses.flatMap(\.holes).map(\.maleHandicap) == [1, 2, 3, 4])
    }

    /// Two holes with the same handicap mean the scorecard was read wrong.
    @Test func repeatedHandicapsFromTheScorecardAreDiscrepancies() {
        let scorecard = makeScorecard(holes: 20, perNine: 10) { $0.femaleHandicap = $0.number == 20 ? 1 : $0.number }
        let course = makeCourse(holesPerNine: 10)

        let comparison = ScorecardComparison(course: course, scorecard: scorecard)

        #expect(!comparison.isClean)
        #expect(comparison.discrepancies.count == 20)
        #expect(comparison.discrepancies.allSatisfy { $0.id.field == .femaleHandicap && $0.apiValue == nil })
        // With no choice made, the course is left as OpenGolfAPI has it.
        #expect(comparison.resolved(course).subCourses.flatMap(\.holes).allSatisfy { $0.femaleHandicap == 0 })
    }

    /// Each nine of a 27-hole course has handicaps 1 to 9, so the same handicap on two nines is right.
    @Test func handicapsCanRepeatAcrossNinesThatAreRankedOnTheirOwn() {
        let scorecard = makeScorecard { $0.femaleHandicap = ($0.number - 1) % 2 + 1 }

        let comparison = ScorecardComparison(course: makeCourse(), scorecard: scorecard)

        #expect(comparison.isClean)
        #expect(comparison.supplementCount == 4)
    }

    @Test func chosenValuesAreAppliedAndTotalsAreWorkedOutAgain() {
        let scorecard = makeScorecard { hole in
            if hole.number == 1 { hole.par = 5 }
            if hole.number == 2 { hole.yardages["Blue"] = 450 }
            if hole.number == 4 { hole.maleHandicap = 9 }
        }
        let course = makeCourse()
        let comparison = ScorecardComparison(course: course, scorecard: scorecard)

        let resolved = comparison.resolved(course, choices: [
            ID(subCourse: 0, hole: 0, field: .par): 5,
            ID(subCourse: 0, hole: 1, field: .yardage("Blue")): 450,
            ID(subCourse: 1, hole: 1, field: .maleHandicap): 0
        ])

        #expect(resolved.subCourses[0].holes.map(\.par) == [5, 4])
        #expect(resolved.subCourses[0].holes.map { $0.yardages["Blue"] } == [401, 450])
        #expect(resolved.subCourses[1].holes[1].maleHandicap == 0)
        #expect(resolved.subCourses[0].tees["Blue"]?.male?.parTotal == 9)
        #expect(resolved.subCourses[0].tees["Blue"]?.male?.totalYards == 851)
        #expect(resolved.subCourses[0].tees["Blue"]?.male?.rating == 35)
        #expect(resolved.subCourses[1].tees["Blue"]?.male?.totalYards == 807)
    }

    @Test func teesAreMatchedByNameWhateverTheCaseOrWhatFollows() {
        for name in ["BLUE", "Blue 72.1/130", " blue "] {
            let comparison = ScorecardComparison(course: makeCourse(), scorecard: makeScorecard(tee: name))
            #expect(comparison.cells[ID(subCourse: 0, hole: 0, field: .yardage("Blue"))]?.status == .match, "\(name)")
        }
        // "Blue/White" is a different tee, and so is "Bluebird".
        for name in ["Blue/White", "Bluebird"] {
            let comparison = ScorecardComparison(course: makeCourse(), scorecard: makeScorecard(tee: name))
            #expect(comparison.cells[ID(subCourse: 0, hole: 0, field: .yardage("Blue"))]?.status == .unverified, "\(name)")
        }
    }

    @Test func differentHoleCountsAreNotCleanAndOnlySharedHolesAreCompared() {
        let comparison = ScorecardComparison(course: makeCourse(), scorecard: makeScorecard(holes: 2))

        #expect(!comparison.isClean)
        #expect(comparison.holeCounts?.course == 4)
        #expect(comparison.holeCounts?.scorecard == 2)
        #expect(comparison.discrepancies.isEmpty)
        #expect(comparison.cells[ID(subCourse: 0, hole: 1, field: .par)]?.status == .match)
        #expect(comparison.cells[ID(subCourse: 1, hole: 0, field: .par)]?.status == .unverified)
    }

    // MARK: - Matching nines

    @Test func ninesAreMatchedByNameWhateverTheirOrderOrCase() {
        // The scorecard has the Back first.
        let scorecard = ScorecardReading(nines: makeScorecard(names: ["FRONT", "back"]).nines.reversed())

        let comparison = ScorecardComparison(course: makeCourse(), scorecard: scorecard)

        #expect(comparison.isClean)
        #expect(comparison.nineNames == ["FRONT", "back"])
    }

    @Test func ninesWithOtherNamesAreMatchedByTheValuesThatAgree() {
        // The scorecard names the nines differently and has the Back first.
        let scorecard = ScorecardReading(nines: makeScorecard(names: ["Lake", "Hill"]).nines.reversed())

        let comparison = ScorecardComparison(course: makeCourse(), scorecard: scorecard)

        #expect(comparison.isClean)
        #expect(comparison.nineNames == ["Lake", "Hill"])
    }

    @Test func ninesWithNothingInCommonAreMatchedInOrder() {
        let scorecard = makeScorecard(names: ["Lake", "Hill"]) { hole in
            hole.par = 5
            hole.yardages["Blue"] = 100
        }

        #expect(ScorecardComparison.nineIndices(for: makeCourse(), in: scorecard) == [0, 1])
    }

    @Test func aSubCourseTheScorecardLacksIsNotCompared() {
        let scorecard = ScorecardReading(nines: [makeScorecard().nines[1]])

        let comparison = ScorecardComparison(course: makeCourse(), scorecard: scorecard)

        #expect(comparison.nineNames == [nil, "Back"])
        #expect(!comparison.isClean)
        #expect(comparison.cells[ID(subCourse: 0, hole: 0, field: .par)]?.status == .unverified)
        #expect(comparison.cells[ID(subCourse: 1, hole: 0, field: .par)]?.status == .match)
    }

    // MARK: - Ratings and slopes

    private typealias Rating = ScorecardReading.Rating
    private typealias RatingID = ScorecardComparison.RatingCell.ID

    /// `makeCourse` has a rating of 35 and a slope of 120 on each nine: 70.0 / 120 for the round.
    @Test func aRatingForTheWholeCourseIsComparedWithTheRound() {
        var scorecard = makeScorecard()
        scorecard.ratings = [Rating(tee: "BLUE", rating: 70.0, slope: 120)]

        let comparison = ScorecardComparison(course: makeCourse(), scorecard: scorecard)

        #expect(comparison.isClean)
        #expect(comparison.ratingCells.map(\.id) == [RatingID(round: [0, 1], tee: "Blue", gender: .male)])
        #expect(comparison.ratingCells[0].status == .match)
        #expect(comparison.ratingCells[0].apiRating == 70)
    }

    @Test func aRatingThatDiffersIsSettledByTheUser() {
        var scorecard = makeScorecard()
        scorecard.ratings = [Rating(tee: "Blue", nines: ["Front", "Back"], rating: 71.4, slope: 125)]
        let course = makeCourse()
        let comparison = ScorecardComparison(course: course, scorecard: scorecard)
        let id = RatingID(round: [0, 1], tee: "Blue", gender: .male)

        #expect(!comparison.isClean)
        #expect(comparison.ratingDiscrepancies.map(\.id) == [id])

        let kept = comparison.resolved(course, ratingChoices: [id: .api])
        #expect(kept.subCourses.map { $0.tees["Blue"]?.male?.rating } == [35, 35])

        let changed = comparison.resolved(course, ratingChoices: [id: .scorecard])
        #expect(ScorecardRounds.rating(in: changed, round: [0, 1], tee: "Blue", gender: .male) == 71.4)
        #expect(ScorecardRounds.slope(in: changed, round: [0, 1], tee: "Blue", gender: .male) == 125)
        // With no choice made, the course is left as OpenGolfAPI has it.
        #expect(comparison.resolved(course).subCourses.map { $0.tees["Blue"]?.male?.rating } == [35, 35])
    }

    @Test func aRatingOpenGolfAPILacksIsAdded() {
        var scorecard = makeScorecard()
        scorecard.ratings = [Rating(tee: "Blue", isWomens: true, rating: 75.2, slope: 135)]
        let course = makeCourse()

        let comparison = ScorecardComparison(course: course, scorecard: scorecard)
        let resolved = comparison.resolved(course)

        #expect(comparison.isClean)
        #expect(comparison.supplementCount == 1)
        #expect(ScorecardRounds.rating(in: resolved, round: [0, 1], tee: "Blue", gender: .female) == 75.2)
        #expect(ScorecardRounds.slope(in: resolved, round: [0, 1], tee: "Blue", gender: .female) == 135)
        #expect(resolved.subCourses[0].tees["Blue"]?.male?.rating == 35)
    }

    @Test func aRatingIsMatchedToARoundByTheNamesOfItsNines() {
        var course = makeCourse()
        var third = course.subCourses[1]
        third = SubCourse(name: "Vista Course", holes: third.holes, tees: ["Blue": SubCourseTee(male: TeeInformation(rating: 36, slope: 130))])
        course.subCourses.append(third)
        let scorecard = ScorecardReading(nines: [], ratings: [
            Rating(tee: "Blue", nines: ["Vista", "FRONT"], rating: 71.0, slope: 125),
            Rating(tee: "Blue", nines: ["Back", "Vista"], rating: 99.0, slope: 125),
            // Not one of the course's rounds, an unknown nine, an unknown tee, and no nines on a
            // course with three: all left out.
            Rating(tee: "Blue", nines: ["Front"], rating: 35.0, slope: 120),
            Rating(tee: "Blue", nines: ["Front", "Lake"], rating: 70.0, slope: 120),
            Rating(tee: "Gold", nines: ["Front", "Back"], rating: 70.0, slope: 120),
            Rating(tee: "Blue", rating: 70.0, slope: 120)
        ])

        let comparison = ScorecardComparison(course: course, scorecard: scorecard)

        #expect(comparison.ratingCells.map(\.id.round) == [[1, 2], [0, 2]])
        #expect(comparison.ratingCells.map(\.status) == [.discrepancy, .match])
    }

    @Test func aScorecardWithOnlyRatingsHasNoHolesMissing() {
        let scorecard = ScorecardReading(nines: [], ratings: [Rating(tee: "Blue", rating: 70.0, slope: 120)])

        let comparison = ScorecardComparison(course: makeCourse(), scorecard: scorecard)

        #expect(comparison.holeCounts == nil)
        #expect(comparison.isClean)
        #expect(comparison.cells[ID(subCourse: 0, hole: 0, field: .par)]?.status == .unverified)
    }

    @Test func aRatingWithOnlyASlopeComparesTheSlope() {
        let scorecard = ScorecardReading(nines: [], ratings: [Rating(tee: "Blue", slope: 121)])

        let comparison = ScorecardComparison(course: makeCourse(), scorecard: scorecard)

        #expect(comparison.ratingCells.map(\.status) == [.discrepancy])
    }

    // MARK: - Check

    @Test func courseWithNoScorecardIsReturnedAsItIs() async throws {
        let course = makeCourse()

        let check = try await ScorecardReview.check(course, against: ScorecardInput(text: "  ")) { _ in
            Issue.record("Nothing should be read")
            return ScorecardReading(nines: [])
        }

        #expect(check.course == course)
        #expect(check.review == nil)
        #expect(check.supplementCount == nil)
    }

    @Test func textThatIsNotAWebAddressIsRefused() async {
        await #expect(throws: ScorecardReader.ReadError.invalidURL("scorecard.pdf")) {
            _ = try await ScorecardReview.check(makeCourse(), against: ScorecardInput(text: "scorecard.pdf")) { _ in
                ScorecardReading(nines: [])
            }
        }
    }

    @Test func aScorecardThatDiffersGivesAReviewWithItsSources() async throws {
        let scorecard = makeScorecard { if $0.number == 1 { $0.par = 5 } }
        let file = URL(fileURLWithPath: "/tmp/card.png")
        let input = ScorecardInput(text: "https://example.com/a.png\n\n https://example.com/b.pdf ", files: [file])

        let check = try await ScorecardReview.check(makeCourse(), against: input) { _ in scorecard }

        #expect(check.review?.sources.map(\.absoluteString) == ["https://example.com/a.png", "https://example.com/b.pdf", file.absoluteString])
        #expect(check.review?.comparison.discrepancies.count == 1)
    }

    @Test func aScorecardThatMatchesAddsItsSupplements() async throws {
        let scorecard = makeScorecard { $0.femaleHandicap = 5 - $0.number }

        let check = try await ScorecardReview.check(makeCourse(), against: ScorecardInput(text: "https://example.com/a.png")) { _ in scorecard }

        #expect(check.review == nil)
        #expect(check.supplementCount == 4)
        #expect(check.course.subCourses[0].holes[0].femaleHandicap == 4)
    }
}

struct ScorecardReaderTests {
    private func output(result: String, isError: Bool = false) -> Data {
        try! JSONSerialization.data(withJSONObject: ["type": "result", "is_error": isError, "result": result])
    }

    private static let reply = """
    {"subCourses":[{"name":" Beaver ","par":[4,5,3],"menHandicap":[4,6,9],"womenHandicap":[4,null,9],
    "tees":[{"name":"Nicklaus","yardages":[408,564,178],"total":1150},{"name":"","yardages":[1,2,3]}]}],"ratings":[]}
    """

    @Test func theReplyIsReadIntoNines() throws {
        let reading = try ScorecardReader.reading(fromOutput: output(result: Self.reply))

        #expect(reading.nines == [
            ScorecardReading.Nine(
                name: "Beaver",
                par: [4, 5, 3],
                menHandicap: [4, 6, 9],
                womenHandicap: [4, nil, 9],
                tees: [ScorecardReading.Tee(name: "Nicklaus", yardages: [408, 564, 178])]
            )
        ])
    }

    @Test func textAndACodeFenceAroundTheJSONAreIgnored() throws {
        let reading = try ScorecardReader.reading(fromReply: "Here it is:\n```json\n\(Self.reply)\n```")
        #expect(reading.nines.first?.name == "Beaver")
    }

    @Test func missingPartsOfANineAreEmpty() throws {
        let reading = try ScorecardReader.reading(fromReply: #"{"subCourses":[{"name":"Front","par":[4,4],"womenHandicap":null}]}"#)
        #expect(reading.nines == [ScorecardReading.Nine(name: "Front", par: [4, 4])])
    }

    @Test func eighteenHolesInOneEntryBecomeFrontAndBack() throws {
        let values = (1...18).map(String.init).joined(separator: ",")
        let reading = try ScorecardReader.reading(fromReply: #"{"subCourses":[{"name":"Course","par":[\#(values)],"tees":[{"name":"Blue","yardages":[\#(values)]}]}]}"#)

        #expect(reading.nines.map(\.name) == ["Front", "Back"])
        #expect(reading.nines[1].par == (10...18).map { Optional($0) })
        #expect(reading.nines[1].tees[0].yardages.first == 10)
    }

    @Test func ratingsAreReadWithWhateverPartsTheyHave() throws {
        let reply = """
        {"subCourses":[],"ratings":[
          {"tee":" Black ","gender":"M","nines":["Vista"," Sunshine "],"rating":72.5,"slope":140},
          {"tee":"Blue","gender":"W","nines":[],"rating":"74.1","slope":"146"},
          {"tee":"Red","gender":"women","rating":69.0},
          {"tee":"White","slope":117.0,"nines":null},
          {"tee":"Gold","gender":"M"},
          {"gender":"M","rating":70.0,"slope":120},
          {"tee":"Green","rating":"n/a","slope":[1]}
        ]}
        """

        let reading = try ScorecardReader.reading(fromReply: reply)

        #expect(reading.nines.isEmpty)
        #expect(reading.ratings == [
            ScorecardReading.Rating(tee: "Black", nines: ["Vista", "Sunshine"], rating: 72.5, slope: 140),
            ScorecardReading.Rating(tee: "Blue", isWomens: true, rating: 74.1, slope: 146),
            ScorecardReading.Rating(tee: "Red", isWomens: true, rating: 69.0),
            ScorecardReading.Rating(tee: "White", slope: 117)
        ])
    }

    @Test func aReplyWithNoRatingsStillGivesItsNines() throws {
        for reply in [#"{"subCourses":[{"name":"Front","par":[4,4]}]}"#, #"{"subCourses":[{"name":"Front","par":[4,4]}],"ratings":null}"#] {
            let reading = try ScorecardReader.reading(fromReply: reply)
            #expect(reading.nines.count == 1, "\(reply)")
            #expect(reading.ratings.isEmpty, "\(reply)")
        }
    }

    @Test func aReplyWithNoScorecardIsUnreadable() {
        for reply in ["I could not read the file.", "{}", #"{"subCourses":[]}"#, #"{"subCourses":[{"name":"Front"}]}"#, #"{"subCourses":[],"ratings":[]}"#] {
            #expect(throws: ScorecardReader.ReadError.unreadable, "\(reply)") {
                _ = try ScorecardReader.reading(fromReply: reply)
            }
        }
    }

    @Test func aFailedSignInIsToldApartFromOtherFailures() {
        #expect(throws: ScorecardReader.ReadError.notSignedIn) {
            _ = try ScorecardReader.reading(fromOutput: output(result: "Failed to authenticate: OAuth session expired and could not be refreshed", isError: true))
        }
        #expect(throws: ScorecardReader.ReadError.failed("Credit balance is too low")) {
            _ = try ScorecardReader.reading(fromOutput: output(result: "Credit balance is too low", isError: true))
        }
        #expect(throws: ScorecardReader.ReadError.self) {
            _ = try ScorecardReader.reading(fromOutput: Data())
        }
    }

    @Test func theFileTypeComesFromTheData() {
        #expect(ScorecardReader.fileExtension(for: Data([0x89, 0x50, 0x4E, 0x47, 0x0D])) == "png")
        #expect(ScorecardReader.fileExtension(for: Data([0xFF, 0xD8, 0xFF, 0xE0])) == "jpg")
        #expect(ScorecardReader.fileExtension(for: Data("GIF89a".utf8)) == "gif")
        #expect(ScorecardReader.fileExtension(for: Data("%PDF-1.7".utf8)) == "pdf")
        #expect(ScorecardReader.fileExtension(for: Data("RIFF0000WEBPVP8 ".utf8)) == "webp")
        #expect(ScorecardReader.fileExtension(for: Data("<html></html>".utf8)) == nil)
        #expect(ScorecardReader.fileExtension(for: Data()) == nil)
    }

    @Test func filesAreSavedForClaudeAndNamedInThePrompt() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let png = folder.appendingPathComponent("card.gif")
        try Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A]).write(to: png)
        let pdf = folder.appendingPathComponent("card")
        try Data("%PDF-1.7".utf8).write(to: pdf)
        let reply = output(result: Self.reply)

        let reading = try await ScorecardReader.read([png, pdf]) { prompt, workFolder in
            #expect(prompt.hasSuffix("Files:\nscorecard-1.png\nscorecard-2.pdf"))
            #expect(FileManager.default.fileExists(atPath: workFolder.appendingPathComponent("scorecard-1.png").path))
            #expect(FileManager.default.fileExists(atPath: workFolder.appendingPathComponent("scorecard-2.pdf").path))
            return reply
        }

        #expect(reading.nines.count == 1)
    }

    @Test func aFileThatIsNotAnImageOrPDFIsRefused() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).html")
        try Data("<html></html>".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        await #expect(throws: ScorecardReader.ReadError.notAnImageOrPDF(file.lastPathComponent)) {
            _ = try await ScorecardReader.read([file]) { _, _ in Data() }
        }
    }

    // MARK: - Web pages

    private static let page = URL(string: "https://club.example/golf/scorecard")!

    @Test func aPagesImagesAndLinkedFilesAreFoundAsFullAddresses() {
        let html = """
        <img class="logo" src="/img/logo.png">
        <IMG alt="Photo" data-src='photos/hole1.jpg?w=800&amp;h=600'>
        <a href="https://cdn.example/files/rates.pdf">Rates</a>
        <a href="/contact">Contact</a>
        <img src="data:image/png;base64,AAAA">
        <img src="/img/icon.svg">
        <img src="/img/logo.png">
        """

        #expect(ScorecardReader.imageLinks(inHTML: html, baseURL: Self.page).map(\.absoluteString) == [
            "https://club.example/img/logo.png",
            "https://club.example/golf/photos/hole1.jpg?w=800&h=600",
            "https://cdn.example/files/rates.pdf"
        ])
    }

    @Test func onlyFilesMarkedAsScorecardsAreUsedWhenThereAreAny() {
        let html = """
        <img src="/img/clubhouse.jpg">
        <img src="/images/dynamic/getImage.gif?ID=100092" alt="Vista Scorecard">
        <a href="/docs/Course-Rating-and-Slope.pdf">Ratings</a>
        """

        #expect(ScorecardReader.imageLinks(inHTML: html, baseURL: Self.page).map(\.absoluteString) == [
            "https://club.example/images/dynamic/getImage.gif?ID=100092",
            "https://club.example/docs/Course-Rating-and-Slope.pdf"
        ])
    }

    @Test func aPageWithManyImagesGivesOnlyTheFirstFew() {
        let html = (1...30).map { "<img src=\"/img/\($0).jpg\">" }.joined()
        #expect(ScorecardReader.imageLinks(inHTML: html, baseURL: Self.page).count == 10)
    }

    @Test func scriptsStylesAndCommentsAreTakenOutOfAPage() {
        let html = "<p>Par 72</p><script>var a = '<b>';</script><STYLE>p { color: red }</STYLE><!-- note --><svg><path/></svg><td>401</td>"
        #expect(ScorecardReader.cleaned(html: html) == "<p>Par 72</p><td>401</td>")
    }

    @Test func claudeIsFoundInTheUsualPlacesAndOnThePath() {
        let home = URL(fileURLWithPath: "/Users/someone")
        let inHome = ScorecardReader.claudeExecutable(environment: [:], home: home) { $0 == "/Users/someone/.local/bin/claude" }
        #expect(inHome?.path == "/Users/someone/.local/bin/claude")

        let onPath = ScorecardReader.claudeExecutable(environment: ["PATH": "/usr/bin:/tools/bin"], home: home) { $0 == "/tools/bin/claude" }
        #expect(onPath?.path == "/tools/bin/claude")

        #expect(ScorecardReader.claudeExecutable(environment: ["PATH": "/usr/bin"], home: home) { _ in false } == nil)
    }
}
