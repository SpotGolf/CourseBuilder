import Foundation
import CourseDataSwift

/// Updates a course's scorecard data with a fresh copy from OpenGolfAPI.
///
/// The fetched course wins for names, address, tee list, ratings, slopes, par, handicaps, and
/// yardages. Everything made in the map editor is kept: features, centerlines, combo tees, the map
/// coordinate, and tee colors.
/// Sub-courses are matched by position so renamed sub-courses still line up. When either course
/// has three or more sub-courses, such as the three nines of a 27-hole club, they are matched by
/// name first, since the fetched nines can come in a different order. Holes are matched by
/// position. Nothing is
/// removed: tees, sub-courses, and holes that the fetched course does not have are left as they are.
/// A part of the location the fetched course does not have is left as it is too.
/// A handicap the fetched course does not have is left as it is too, since OpenGolfAPI has no
/// women's handicaps.
/// Fetched tees that are combo tees in the course stay combo tees: their ratings and slopes update
/// the sub-course combo tees, and their yardages are dropped.
enum CourseInfoUpdater {
    static func merge(_ existing: Course, with fetched: Course) -> Course {
        var course = existing
        course.name = fetched.name
        course.clubName = fetched.clubName
        // OpenGolfAPI does not have every part of every course's location. A course fetched by
        // its ID has no country, and a course outside the United States has no state.
        if !fetched.location.address.isEmpty { course.location.address = fetched.location.address }
        if !fetched.location.city.isEmpty { course.location.city = fetched.location.city }
        if !fetched.location.state.isEmpty { course.location.state = fetched.location.state }
        if !fetched.location.country.isEmpty { course.location.country = fetched.location.country }

        let comboNames = Set(existing.comboTees.map(\.name))
        let existingColors = Dictionary(existing.tees.map { ($0.name, $0.color) }, uniquingKeysWith: { first, _ in first })
        let fetchedNames = Set(fetched.tees.map(\.name))
        course.tees = fetched.tees.filter { !comboNames.contains($0.name) }.map { tee in
            TeeDefinition(name: tee.name, color: existingColors[tee.name] ?? tee.color)
        } + existing.tees.filter { !fetchedNames.contains($0.name) }

        let subCourseIndices = subCourseIndices(of: fetched.subCourses, in: existing.subCourses)
        for (fetchedSubCourse, existingIndex) in zip(fetched.subCourses, subCourseIndices) {
            let fetchedTees = fetchedSubCourse.tees.filter { !comboNames.contains($0.key) }
            let fetchedComboTees = fetchedSubCourse.tees.filter { comboNames.contains($0.key) }
            let fetchedHoles = fetchedSubCourse.holes.map { hole in
                var hole = hole
                hole.yardages = hole.yardages.filter { !comboNames.contains($0.key) }
                return hole
            }
            guard let subCourseIndex = existingIndex else {
                var subCourse = fetchedSubCourse
                subCourse.tees = fetchedTees
                subCourse.comboTees = fetchedComboTees
                subCourse.holes = fetchedHoles
                course.subCourses.append(subCourse)
                continue
            }
            course.subCourses[subCourseIndex].tees.merge(fetchedTees) { _, new in new }
            course.subCourses[subCourseIndex].comboTees.merge(fetchedComboTees) { _, new in new }

            for (holeIndex, fetchedHole) in fetchedHoles.enumerated() {
                guard holeIndex < course.subCourses[subCourseIndex].holes.count else {
                    course.subCourses[subCourseIndex].holes.append(fetchedHole)
                    continue
                }
                course.subCourses[subCourseIndex].holes[holeIndex].par = fetchedHole.par
                if fetchedHole.maleHandicap > 0 {
                    course.subCourses[subCourseIndex].holes[holeIndex].maleHandicap = fetchedHole.maleHandicap
                }
                if fetchedHole.femaleHandicap > 0 {
                    course.subCourses[subCourseIndex].holes[holeIndex].femaleHandicap = fetchedHole.femaleHandicap
                }
                course.subCourses[subCourseIndex].holes[holeIndex].yardages.merge(fetchedHole.yardages) { _, new in new }
            }
        }
        return course
    }

    /// For each fetched sub-course, the index of the existing sub-course it updates. Nil when it
    /// is a new sub-course.
    ///
    /// With three or more sub-courses on either side, a fetched sub-course updates the existing
    /// one with the same name. Every other fetched sub-course updates the first existing one that
    /// is not taken yet, which is the one at its own position when no names are used.
    private static func subCourseIndices(of fetched: [SubCourse], in existing: [SubCourse]) -> [Int?] {
        var indices = [Int?](repeating: nil, count: fetched.count)
        var taken: Set<Int> = []

        if max(fetched.count, existing.count) >= 3 {
            for (fetchedIndex, subCourse) in fetched.enumerated() {
                let match = existing.indices.first { index in
                    !taken.contains(index) && sameName(existing[index].name, subCourse.name)
                }
                if let match {
                    indices[fetchedIndex] = match
                    taken.insert(match)
                }
            }
        }

        var free = existing.indices.filter { !taken.contains($0) }[...]
        for fetchedIndex in fetched.indices where indices[fetchedIndex] == nil {
            indices[fetchedIndex] = free.popFirst()
        }
        return indices
    }

    private static func sameName(_ first: String, _ second: String) -> Bool {
        let first = first.trimmingCharacters(in: .whitespaces)
        let second = second.trimmingCharacters(in: .whitespaces)
        return !first.isEmpty && first.caseInsensitiveCompare(second) == .orderedSame
    }
}
