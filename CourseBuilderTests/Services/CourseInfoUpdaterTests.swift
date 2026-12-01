import Testing
@testable import CourseBuilder
import CourseDataSwift

struct CourseInfoUpdaterTests {
    @Test func scorecardDataComesFromFetchedCourse() {
        let existing = makeCourse(
            name: "Old Name",
            tees: [TeeDefinition(name: "Blue", color: "#123456")],
            subCourses: [SubCourse(name: "Front", holes: [Hole(number: 1, par: 4, maleHandicap: 3, yardages: ["Blue": 400])])]
        )
        let fetched = makeCourse(
            name: "New Name",
            tees: [TeeDefinition(name: "Black", color: "#000000"), TeeDefinition(name: "Blue", color: "#0000FF")],
            subCourses: [SubCourse(
                name: "Front",
                holes: [Hole(number: 1, par: 5, maleHandicap: 7, femaleHandicap: 9, yardages: ["Black": 520, "Blue": 500])],
                tees: ["Blue": SubCourseTee(male: TeeInformation(rating: 35.1, slope: 130))]
            )]
        )

        let merged = CourseInfoUpdater.merge(existing, with: fetched)

        #expect(merged.name == "New Name")
        #expect(merged.location.city == "Boulder")
        #expect(merged.tees == [TeeDefinition(name: "Black", color: "#000000"), TeeDefinition(name: "Blue", color: "#123456")])
        let hole = merged.subCourses[0].holes[0]
        #expect(hole.par == 5)
        #expect(hole.maleHandicap == 7)
        #expect(hole.femaleHandicap == 9)
        #expect(hole.yardages == ["Black": 520, "Blue": 500])
        #expect(merged.subCourses[0].tees["Blue"]?.male?.slope == 130)
    }

    /// OpenGolfAPI has no women's handicaps, so a fetched course has none.
    @Test func handicapsTheFetchedCourseDoesNotHaveAreKept() {
        let existing = makeCourse(
            name: "Course",
            tees: [TeeDefinition(name: "Blue", color: "#0000FF")],
            subCourses: [SubCourse(name: "Front", holes: [Hole(number: 1, par: 4, maleHandicap: 3, femaleHandicap: 5, yardages: ["Blue": 400])])]
        )
        let fetched = makeCourse(
            name: "Course",
            tees: [TeeDefinition(name: "Blue", color: "#0000FF")],
            subCourses: [SubCourse(name: "Front", holes: [Hole(number: 1, par: 4, maleHandicap: 7, femaleHandicap: 0, yardages: ["Blue": 400])])]
        )

        let hole = CourseInfoUpdater.merge(existing, with: fetched).subCourses[0].holes[0]

        #expect(hole.maleHandicap == 7)
        #expect(hole.femaleHandicap == 5)
    }

    private func nine(_ name: String, par: Int) -> SubCourse {
        SubCourse(name: name, holes: [Hole(number: 1, par: par)])
    }

    /// The nines of a 27-hole club can be fetched in a different order than the course has them.
    @Test func threeSubCoursesAreMatchedByName() {
        let existing = makeCourse(name: "Course", tees: [], subCourses: [nine("Vista", par: 4), nine("Canyon", par: 4), nine("Sunshine", par: 4)])
        let fetched = makeCourse(name: "Course", tees: [], subCourses: [nine("sunshine", par: 5), nine("Vista", par: 3), nine("Canyon", par: 6)])

        let merged = CourseInfoUpdater.merge(existing, with: fetched)

        #expect(merged.subCourses.map(\.name) == ["Vista", "Canyon", "Sunshine"])
        #expect(merged.subCourses.map { $0.holes[0].par } == [3, 6, 5])
        #expect(merged.subCourses.map(\.id) == existing.subCourses.map(\.id))
    }

    /// A fetched nine whose name is not in the course updates the nine that is left over.
    @Test func threeSubCoursesWithARenamedOneUseTheOneLeftOver() {
        let existing = makeCourse(name: "Course", tees: [], subCourses: [nine("Vista", par: 4), nine("Middle", par: 4), nine("Sunshine", par: 4)])
        let fetched = makeCourse(name: "Course", tees: [], subCourses: [nine("Sunshine", par: 5), nine("Canyon", par: 6), nine("Vista", par: 3)])

        let merged = CourseInfoUpdater.merge(existing, with: fetched)

        #expect(merged.subCourses.map(\.name) == ["Vista", "Middle", "Sunshine"])
        #expect(merged.subCourses.map { $0.holes[0].par } == [3, 6, 5])
    }

    @Test func threeSubCoursesWithNoSharedNamesAreMatchedByPosition() {
        let existing = makeCourse(name: "Course", tees: [], subCourses: [nine("A", par: 4), nine("B", par: 4), nine("C", par: 4)])
        let fetched = makeCourse(name: "Course", tees: [], subCourses: [nine("X", par: 3), nine("Y", par: 5), nine("Z", par: 6), nine("W", par: 7)])

        let merged = CourseInfoUpdater.merge(existing, with: fetched)

        #expect(merged.subCourses.map(\.name) == ["A", "B", "C", "W"])
        #expect(merged.subCourses.map { $0.holes[0].par } == [3, 5, 6, 7])
    }

    /// The nines of an 18-hole course are always matched by position.
    @Test func twoSubCoursesAreMatchedByPosition() {
        let existing = makeCourse(name: "Course", tees: [], subCourses: [nine("Back", par: 4), nine("Front", par: 4)])
        let fetched = makeCourse(name: "Course", tees: [], subCourses: [nine("Front", par: 3), nine("Back", par: 5)])

        let merged = CourseInfoUpdater.merge(existing, with: fetched)

        #expect(merged.subCourses.map { $0.holes[0].par } == [3, 5])
    }

    /// A course fetched by its ID has no country, and one outside the United States has no state.
    @Test func partsOfTheLocationTheFetchedCourseDoesNotHaveAreKept() {
        var existing = makeCourse(name: "Course", tees: [], subCourses: [])
        existing.location.address = "1 Old Road"
        existing.location.state = "Fife"
        existing.location.country = "GB"
        var fetched = makeCourse(name: "Course", tees: [], subCourses: [])
        fetched.location = CourseLocation(address: "", city: "St Andrews", state: "", country: "", coordinate: Coordinate(lat: 0, lon: 0))

        let location = CourseInfoUpdater.merge(existing, with: fetched).location

        #expect(location.address == "1 Old Road")
        #expect(location.city == "St Andrews")
        #expect(location.state == "Fife")
        #expect(location.country == "GB")
    }

    @Test func mapWorkIsKept() {
        var existing = makeCourse(
            name: "Course",
            tees: [TeeDefinition(name: "Blue", color: "#0000FF")],
            subCourses: [SubCourse(name: "Out", holes: [Hole(
                number: 1,
                par: 4,
                yardages: ["Blue": 400],
                features: [1, 2],
                centerline: 3
            )])]
        )
        existing.features = [
            Feature(id: 1, type: .tee, polygon: []),
            Feature(id: 2, type: .green, polygon: []),
            Feature(id: 3, type: .centerline, polygon: [Coordinate(lat: 1, lon: 2, ele: 3), Coordinate(lat: 4, lon: 5, ele: 6)]),
        ]
        existing.location.coordinate = Coordinate(lat: 40, lon: -105)
        let fetched = makeCourse(
            name: "Course",
            tees: [TeeDefinition(name: "Blue", color: "#0000FF")],
            subCourses: [SubCourse(name: "Front", holes: [Hole(number: 1, par: 5, yardages: ["Blue": 410])])]
        )

        let merged = CourseInfoUpdater.merge(existing, with: fetched)

        #expect(merged.id == existing.id)
        #expect(merged.features == existing.features)
        #expect(merged.location.coordinate == Coordinate(lat: 40, lon: -105))
        #expect(merged.subCourses[0].id == existing.subCourses[0].id)
        #expect(merged.subCourses[0].name == "Out")
        let hole = merged.subCourses[0].holes[0]
        #expect(hole.features == [1, 2])
        #expect(hole.centerline == 3)
        #expect(hole.yardages == ["Blue": 410])
    }

    @Test func nothingIsRemovedAndNewSubCoursesAndHolesAreAdded() {
        let existing = makeCourse(
            name: "Course",
            tees: [TeeDefinition(name: "Blue", color: "#0000FF"), TeeDefinition(name: "Green", color: "#008000")],
            subCourses: [SubCourse(name: "Front", holes: [Hole(number: 1, par: 4, yardages: ["Blue": 400, "Green": 300])])]
        )
        let fetched = makeCourse(
            name: "Course",
            tees: [TeeDefinition(name: "Blue", color: "#0000FF")],
            subCourses: [
                SubCourse(name: "Front", holes: [Hole(number: 1, par: 4, yardages: ["Blue": 401]), Hole(number: 2, par: 3, yardages: ["Blue": 180])]),
                SubCourse(name: "Back", holes: [Hole(number: 10, par: 5, yardages: ["Blue": 510])]),
            ]
        )

        let merged = CourseInfoUpdater.merge(existing, with: fetched)

        #expect(merged.tees.map(\.name) == ["Blue", "Green"])
        #expect(merged.subCourses.map(\.name) == ["Front", "Back"])
        #expect(merged.subCourses[0].holes.map(\.number) == [1, 2])
        #expect(merged.subCourses[0].holes[0].yardages == ["Blue": 401, "Green": 300])
    }

    @Test func newTeesGetYardages() {
        let existing = makeCourse(
            name: "Course",
            tees: [TeeDefinition(name: "Blue", color: "#0000FF")],
            subCourses: [SubCourse(name: "Front", holes: [Hole(number: 1, par: 4, yardages: ["Blue": 390])])]
        )
        let fetched = makeCourse(
            name: "Course",
            tees: [TeeDefinition(name: "Blue", color: "#0000FF"), TeeDefinition(name: "Red", color: "#FF0000")],
            subCourses: [SubCourse(name: "Front", holes: [Hole(number: 1, par: 4, yardages: ["Blue": 390, "Red": 300])])]
        )

        let merged = CourseInfoUpdater.merge(existing, with: fetched)

        #expect(merged.subCourses[0].holes[0].yardages == ["Blue": 390, "Red": 300])
    }

    @Test func comboTeesStayComboTees() {
        var existing = makeCourse(
            name: "Course",
            tees: [TeeDefinition(name: "Blue", color: "#0000FF"), TeeDefinition(name: "White", color: "#FFFFFF")],
            subCourses: [SubCourse(
                name: "Front",
                holes: [Hole(number: 1, par: 4, yardages: ["Blue": 400, "White": 380], comboTees: ["Blue/White": "White"])],
                comboTees: ["Blue/White": SubCourseTee(male: TeeInformation(rating: 34, slope: 120))]
            )]
        )
        existing.comboTees = [ComboTeeDefinition(name: "Blue/White", tees: ["Blue", "White"])]
        let fetched = makeCourse(
            name: "Course",
            tees: [
                TeeDefinition(name: "Blue", color: "#0000FF"),
                TeeDefinition(name: "Blue/White", color: "#808080"),
                TeeDefinition(name: "White", color: "#FFFFFF"),
            ],
            subCourses: [
                SubCourse(
                    name: "Front",
                    holes: [Hole(number: 1, par: 4, yardages: ["Blue": 400, "Blue/White": 380, "White": 380])],
                    tees: [
                        "Blue": SubCourseTee(male: TeeInformation(rating: 36, slope: 130)),
                        "Blue/White": SubCourseTee(male: TeeInformation(rating: 35, slope: 125)),
                    ]
                ),
                SubCourse(
                    name: "Back",
                    holes: [Hole(number: 10, par: 5, yardages: ["Blue": 500, "Blue/White": 480, "White": 480])],
                    tees: ["Blue/White": SubCourseTee(male: TeeInformation(rating: 35, slope: 126))]
                ),
            ]
        )

        let merged = CourseInfoUpdater.merge(existing, with: fetched)

        #expect(merged.tees.map(\.name) == ["Blue", "White"])
        #expect(merged.comboTees == existing.comboTees)
        #expect(merged.subCourses[0].tees.keys.sorted() == ["Blue"])
        #expect(merged.subCourses[0].comboTees["Blue/White"]?.male?.slope == 125)
        #expect(merged.subCourses[0].holes[0].yardages == ["Blue": 400, "White": 380])
        #expect(merged.subCourses[0].holes[0].comboTees == ["Blue/White": "White"])
        #expect(merged.subCourses[1].tees.isEmpty)
        #expect(merged.subCourses[1].comboTees["Blue/White"]?.male?.slope == 126)
        #expect(merged.subCourses[1].holes[0].yardages == ["Blue": 500, "White": 480])
    }

    private func makeCourse(name: String, tees: [TeeDefinition], subCourses: [SubCourse]) -> Course {
        Course(
            name: name,
            location: CourseLocation(
                address: "",
                city: "Boulder",
                state: "CO",
                country: "US",
                coordinate: Coordinate(lat: 0, lon: 0)
            ),
            tees: tees,
            subCourses: subCourses
        )
    }
}
