import SwiftUI
import CourseDataSwift

/// Finds a course in OpenGolfAPI, to update its course info from there. A course that has a
/// coordinate is looked for around that coordinate first. Any course can be looked for by name.
/// The user can give the course's scorecard to check OpenGolfAPI's data against.
struct CourseSourceSearchSheet: View {
    let course: Course
    /// Called with the chosen results, in the order they are shown, and the scorecard the user
    /// gave, which is empty when they gave none.
    let onUpdate: ([OpenGolfAPIClient.CourseSearchResult], ScorecardInput) -> Void

    @Environment(\.dismiss) private var dismiss
    @AppStorage(OpenGolfAPIClient.apiKeyDefaultsKey) private var apiKey: String = ""
    @State private var searchQuery = ""
    @State private var searchResults: [OpenGolfAPIClient.CourseSearchResult] = []
    @State private var selectedResultIDs: Set<String> = []
    @State private var isSearching = false
    @State private var searchError = ""
    /// Whether the results are the courses near this course, not a search by name.
    @State private var showsNearby = false
    @State private var scorecard = ScorecardInput()
    @State private var showsMissingScorecardWarning = false

    /// Nil when the course has no coordinate, so it cannot be looked for by location.
    private var coordinate: Coordinate? {
        let coordinate = course.location.coordinate
        return coordinate.lat != 0 || coordinate.lon != 0 ? coordinate : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Find \(course.name) in OpenGolfAPI")
                .font(.headline)

            HStack {
                TextField("Search courses...", text: $searchQuery)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { searchByName() }
                Button("Search") { searchByName() }
                    .disabled(searchQuery.isEmpty || isSearching)
                if coordinate != nil {
                    Button("Show Nearby") { searchNearby() }
                        .disabled(showsNearby || isSearching)
                }
            }

            Group {
                if isSearching {
                    ProgressView("Searching...")
                } else if !searchError.isEmpty {
                    Text(searchError)
                        .foregroundStyle(.red)
                } else if searchResults.isEmpty {
                    Text(showsNearby ? "No courses found near this course. Search by name instead." : "No courses found")
                        .foregroundStyle(.secondary)
                } else {
                    Table(searchResults, selection: $selectedResultIDs) {
                        TableColumn("Name") { Text($0.courseName) }
                        TableColumn("City") { Text($0.city ?? "") }
                        TableColumn("State") { Text($0.state ?? "") }
                            .width(50)
                        TableColumn("Holes") { Text($0.holes.map(String.init) ?? "") }
                            .width(50)
                        TableColumn("Distance") { Text(Self.distanceText($0.distanceMiles)) }
                            .width(70)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Text("Select the result that matches this course. If the course spans more than one result, select them all. Names, address, tees, ratings, slopes, par, handicaps, and yardages are replaced. Map features and centerlines are kept.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ScorecardVerificationSection(input: $scorecard)
                .padding(.top, 4)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Update") {
                    if scorecard.isEmpty {
                        showsMissingScorecardWarning = true
                    } else {
                        update()
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(selectedResultIDs.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 640, height: 620)
        .missingScorecardWarning(isPresented: $showsMissingScorecardWarning) { update() }
        .onAppear {
            searchQuery = course.name
            if coordinate != nil {
                searchNearby()
            } else {
                searchByName()
            }
        }
    }

    private func update() {
        // In the order shown, so the sub-courses come out in the same order.
        onUpdate(searchResults.filter { selectedResultIDs.contains($0.id) }, scorecard)
    }

    static func distanceText(_ miles: Double?) -> String {
        guard let miles else { return "" }
        return "\(miles.formatted(.number.precision(.fractionLength(1)))) mi"
    }

    private func searchNearby() {
        guard let coordinate else { return }
        search(nearby: true) { try await $0.search(near: coordinate) }
    }

    private func searchByName() {
        let query = searchQuery
        guard !query.isEmpty else { return }
        search(nearby: false) { try await $0.search(query: query) }
    }

    private func search(nearby: Bool, _ request: @escaping (OpenGolfAPIClient) async throws -> OpenGolfAPIClient.SearchResponse) {
        isSearching = true
        showsNearby = nearby
        searchError = ""
        searchResults = []
        selectedResultIDs = []
        Task {
            do {
                searchResults = try await request(OpenGolfAPIClient(apiKey: apiKey)).courses
            } catch {
                searchError = "Search failed: \(error.localizedDescription)"
            }
            isSearching = false
        }
    }
}
