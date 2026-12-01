import XCTest
import Testing
@testable import CourseBuilder
import CourseDataSwift

final class CourseStoreTests: XCTestCase {
    var tempDir: URL!
    var store: CourseStore!

    private let idA = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    private let idB = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try! FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        store = CourseStore(directory: tempDir)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        super.tearDown()
    }

    func testSaveAndLoad() throws {
        let course = makeCourse(id: idA)
        try store.save(course)

        let loaded = try store.load(id: idA)
        XCTAssertEqual(loaded?.name, course.name)
        XCTAssertEqual(loaded?.id, idA)
    }

    func testSaveAndLoadKeepsComboTees() throws {
        var course = makeCourse(id: idA)
        course.tees = [TeeDefinition(name: "Blue", color: "#0000FF"), TeeDefinition(name: "White", color: "#FFFFFF")]
        course.comboTees = [ComboTeeDefinition(name: "Blue/White", tees: ["Blue", "White"])]
        course.subCourses = [SubCourse(
            name: "Front",
            holes: [Hole(number: 1, par: 4, comboTees: ["Blue/White": "Blue"])],
            comboTees: ["Blue/White": SubCourseTee(male: TeeInformation(rating: 35, slope: 125))]
        )]
        try store.save(course)

        XCTAssertEqual(try store.load(id: idA), course)
    }

    func testListCourses() throws {
        try store.save(makeCourse(id: idA))
        try store.save(makeCourse(id: idB))

        let list = try store.listCourses()
        XCTAssertEqual(list.count, 2)
        XCTAssertTrue(list.contains(where: { $0.id == self.idA }))
        XCTAssertTrue(list.contains(where: { $0.id == self.idB }))
    }

    func testDeleteCourse() throws {
        try store.save(makeCourse(id: idA))
        XCTAssertNotNil(try store.load(id: idA))

        try store.delete(id: idA)
        XCTAssertNil(try store.load(id: idA))
    }

    func testOverwriteExisting() throws {
        var course = makeCourse(id: idA)
        try store.save(course)

        course.name = "Updated Name"
        try store.save(course)

        let loaded = try store.load(id: idA)
        XCTAssertEqual(loaded?.name, "Updated Name")
    }

    func testLoadNonexistent() throws {
        let loaded = try store.load(id: UUID())
        XCTAssertNil(loaded)
    }

    func testSaveNamesTheNinesOfAnEighteenHoleCourse() throws {
        try store.save(makeEighteenHoleCourse(id: idA, names: ["Vista", "Canyon"]))

        XCTAssertEqual(store.courses.first?.subCourses.map(\.name), ["Front", "Back"])
        XCTAssertEqual(try store.load(id: idA)?.subCourses.map(\.name), ["Front", "Back"])
    }

    func testEditCannotRenameTheNinesOfAnEighteenHoleCourse() throws {
        try store.save(makeEighteenHoleCourse(id: idA, names: ["Front", "Back"]))
        let binding = try XCTUnwrap(store.binding(for: idA))

        binding.wrappedValue.subCourses[0].name = "Out"

        XCTAssertEqual(binding.wrappedValue.subCourses.map(\.name), ["Front", "Back"])
    }

    func testLoadAllRenamesAndRewritesOldCourses() throws {
        let old = makeEighteenHoleCourse(id: idA, names: ["Out", "In"])
        try JSONEncoder().encode(old).write(to: tempDir.appendingPathComponent("\(idA).json"))

        try store.loadAll()

        XCTAssertEqual(store.courses.first?.subCourses.map(\.name), ["Front", "Back"])
        XCTAssertEqual(try store.load(id: idA)?.subCourses.map(\.name), ["Front", "Back"])
    }

    /// A file that is missing part of a course, such as its location, cannot be read.
    func testLoadAllRemovesACourseThatCannotBeRead() throws {
        try store.save(makeCourse(id: idA))
        let oldFile = tempDir.appendingPathComponent("\(idB).json")
        try Data(#"{"id": "\#(idB)", "name": "Old Course"}"#.utf8).write(to: oldFile)

        try store.loadAll()

        XCTAssertEqual(store.courses.map(\.id), [idA])
        XCTAssertEqual(store.removedCourses, [CourseStore.RemovedCourse(name: "Old Course", id: idB)])
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldFile.path))
    }

    func testLoadAllNamesARemovedCourseAfterItsFileWhenItHasNoName() throws {
        let file = tempDir.appendingPathComponent("broken.json")
        try Data("not json".utf8).write(to: file)

        try store.loadAll()

        XCTAssertEqual(store.removedCourses, [CourseStore.RemovedCourse(name: "broken", id: nil)])
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    private func makeEighteenHoleCourse(id: UUID, names: [String]) -> Course {
        var course = makeCourse(id: id)
        course.subCourses = names.map { name in
            SubCourse(name: name, holes: (1...9).map { Hole(number: $0, par: 4) })
        }
        return course
    }

    private func makeCourse(id: UUID) -> Course {
        Course(
            id: id,
            name: "Test Course",
            location: CourseLocation(
                address: "",
                city: "Denver",
                state: "CO",
                country: "",
                coordinate: Coordinate(lat: 39.0, lon: -105.0)
            )
        )
    }
}

@Suite("Shared course bindings")
struct SharedCourseBindingTests {
    @Test("Edits from separate windows remain synchronized")
    func editsRemainSynchronized() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = CourseStore(directory: directory)
        var hole = Hole(number: 1, par: 4)
        hole.yardages["Blue"] = 0
        let course = Course(
            name: "Test Course",
            location: CourseLocation(
                address: "",
                city: "Denver",
                state: "CO",
                country: "US",
                coordinate: Coordinate(lat: 39.0, lon: -105.0)
            ),
            tees: [
                TeeDefinition(name: "Blue", color: "#0000FF"),
                TeeDefinition(name: "White", color: "#FFFFFF")
            ],
            subCourses: [SubCourse(name: "Front", holes: [hole])]
        )
        try store.save(course)

        let mainBinding = try #require(store.binding(for: course.id))
        let mapBinding = try #require(store.binding(for: course.id))

        var mainEdit = mainBinding.wrappedValue
        mainEdit.subCourses[0].holes[0].yardages["Blue"] = 420
        mainBinding.wrappedValue = mainEdit

        #expect(mapBinding.wrappedValue.subCourses[0].holes[0].yardages["Blue"] == 420)

        var mapEdit = mapBinding.wrappedValue
        mapEdit.features.append(Feature(id: 1, type: .green, polygon: []))
        mapBinding.wrappedValue = mapEdit

        #expect(mainBinding.wrappedValue.subCourses[0].holes[0].yardages["Blue"] == 420)

        var teeEdit = mainBinding.wrappedValue
        teeEdit.tees.removeAll { $0.name == "Blue" }
        mainBinding.wrappedValue = teeEdit

        #expect(mapBinding.wrappedValue.tees.map(\.name) == ["White"])
    }
}
