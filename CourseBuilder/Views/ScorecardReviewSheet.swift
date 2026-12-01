import SwiftUI
import AppKit
import UniformTypeIdentifiers
import CourseDataSwift

/// The Verification section of the dialogs that load a course from OpenGolfAPI. The user gives
/// the web page that has the course's scorecard, or scorecard files, to check OpenGolfAPI's data
/// against. It can be left empty, but the user is warned first. See `missingScorecardWarning`.
struct ScorecardVerificationSection: View {
    @Binding var input: ScorecardInput
    @State private var isDropTarget = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                VStack { Divider() }
                Text("Verification")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                VStack { Divider() }
            }

            Text("OpenGolfAPI is often wrong. Give the course's own information and Claude Code reads it, checks OpenGolfAPI against it, and fills in what is missing.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            TextField("Web page with the course's scorecard, ratings, and slopes", text: $input.text)
                .textFieldStyle(.roundedBorder)

            HStack(spacing: 8) {
                VStack { Divider() }
                Text("or")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                VStack { Divider() }
            }

            dropZone
        }
    }

    private var dropZone: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "square.and.arrow.down")
                Text("Drop scorecard images or PDFs here, or")
                Button("Choose Files...") { chooseFiles() }
            }
            .foregroundStyle(.secondary)
            ForEach(input.files, id: \.self) { file in
                HStack(spacing: 4) {
                    Image(systemName: "doc")
                    Text(file.lastPathComponent)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Button {
                        input.files.removeAll { $0 == file }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.plain)
                    .help("Remove this file")
                }
                .font(.caption)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(10)
        .background(isDropTarget ? Color.accentColor.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(isDropTarget ? Color.accentColor : Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
        }
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(Self.isScorecardFile)
            add(files)
            return !files.isEmpty
        } isTargeted: { isDropTarget = $0 }
    }

    /// Whether a dropped item is an image or PDF file.
    static func isScorecardFile(_ url: URL) -> Bool {
        guard url.isFileURL, let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .image) || type.conforms(to: .pdf)
    }

    private func add(_ files: [URL]) {
        for file in files where !input.files.contains(file) {
            input.files.append(file)
        }
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .pdf]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK else { return }
        add(panel.urls)
    }
}

extension View {
    /// Warns the user that they gave no scorecard. They can go back and add one, or go on
    /// without it.
    func missingScorecardWarning(isPresented: Binding<Bool>, onContinue: @escaping () -> Void) -> some View {
        alert("No Scorecard", isPresented: isPresented) {
            Button("Go back", role: .cancel) {}
            Button("I'll risk it", action: onContinue)
        } message: {
            Text("OpenGolfAPI often has incorrect data. For maximum accuracy, include the course's web page or scorecard.")
        }
    }
}

/// Shows a course from OpenGolfAPI next to what was read from its scorecard, for the user to
/// settle each value where the two differ. The course cannot go on until every one is settled.
struct ScorecardReviewSheet: View {
    typealias Cell = ScorecardComparison.Cell

    let review: ScorecardReview
    /// Called with the course once every discrepancy is settled.
    let onComplete: (Course) -> Void
    let onCancel: () -> Void

    /// The value chosen for each discrepancy. 0 leaves a handicap or yardage empty.
    @State private var choices: [Cell.ID: Int] = [:]
    /// The side chosen for each round whose rating or slope differs.
    @State private var ratingChoices: [ScorecardComparison.RatingCell.ID: ScorecardComparison.RatingChoice] = [:]
    /// The discrepancy whose value the user is typing in.
    @State private var typedCell: Cell?
    @State private var typedValue = ""

    private var comparison: ScorecardComparison { review.comparison }

    /// Which nine of the scorecard a sub-course was compared with.
    private func nineNote(forSubCourse index: Int) -> String {
        guard let name = comparison.nineNames[index] else { return "Not found on the scorecard" }
        return name.isEmpty ? "" : "Compared with \"\(name)\" on the scorecard"
    }
    private var discrepancies: [Cell] { comparison.discrepancies }
    private var ratingDiscrepancies: [ScorecardComparison.RatingCell] { comparison.ratingDiscrepancies }
    private var differenceCount: Int { discrepancies.count + ratingDiscrepancies.count }
    private var unsettledCount: Int {
        discrepancies.count { choices[$0.id] == nil } + ratingDiscrepancies.count { ratingChoices[$0.id] == nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("The Scorecard Does Not Match OpenGolfAPI")
                .font(.headline)
            Text(summary)
                .fixedSize(horizontal: false, vertical: true)
            if let holeCounts = comparison.holeCounts {
                Label(
                    "The course has \(holeCounts.course) holes and \(holeCounts.scorecard) were read from the scorecard. Only the holes both have were compared.",
                    systemImage: "exclamationmark.triangle"
                )
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                ForEach(Array(review.sources.enumerated()), id: \.offset) { index, source in
                    Button(review.sources.count == 1 ? "Open Scorecard" : "Open Scorecard \(index + 1)") {
                        NSWorkspace.shared.open(source)
                    }
                    .buttonStyle(.link)
                }
                Spacer()
                Group {
                    Button("Use OpenGolfAPI for All") { chooseAll(.api) }
                    Button("Use Scorecard for All") { chooseAll(.scorecard) }
                }
                .disabled(differenceCount == 0)
            }

            ScrollView([.vertical, .horizontal]) {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(Array(review.course.subCourses.enumerated()), id: \.offset) { index, subCourse in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Text(subCourse.name)
                                    .font(.subheadline.bold())
                                Text(nineNote(forSubCourse: index))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            grid(subCourseIndex: index, holes: subCourse.holes)
                        }
                    }
                    if !comparison.ratingCells.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Ratings and Slopes")
                                .font(.subheadline.bold())
                            ratingGrid
                        }
                    }
                }
                .padding(8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 6))

            HStack(spacing: 14) {
                legend("Differs. Click to choose.", color: Self.unsettledColor)
                legend("Chosen", color: Self.settledColor)
                legend("Added from the scorecard", color: Self.supplementColor)
            }
            .font(.caption)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { onCancel() }
                    .keyboardShortcut(.cancelAction)
                Button("Continue") {
                    onComplete(comparison.resolved(review.course, choices: choices, ratingChoices: ratingChoices))
                }
                .keyboardShortcut(.defaultAction)
                .disabled(unsettledCount > 0)
            }
        }
        .padding(20)
        .frame(minWidth: 760, idealWidth: 900, minHeight: 520, idealHeight: 640)
        .interactiveDismissDisabled()
        .alert(
            "Enter the value",
            isPresented: Binding(get: { typedCell != nil }, set: { if !$0 { typedCell = nil } }),
            presenting: typedCell
        ) { cell in
            TextField("Value", text: $typedValue)
            Button("OK") {
                if let value = Int(typedValue.trimmingCharacters(in: .whitespaces)), value >= 0 {
                    choices[cell.id] = value
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { cell in
            Text("\(review.course.subCourses[cell.id.subCourse].name), hole \(cell.id.hole + 1), \(cell.id.field.label). Enter 0 to leave it empty.")
        }
    }

    private var summary: String {
        if differenceCount == 0 {
            return "No values differ, but the scorecard does not have the same number of holes as the course."
        }
        let values = differenceCount == 1 ? "1 value differs" : "\(differenceCount) values differ"
        let left = unsettledCount == 0 ? "All are settled." : "\(unsettledCount) left to settle."
        return "\(values) between OpenGolfAPI and the scorecard. Each is shown as the OpenGolfAPI value, then the scorecard value. Choose the right value for each one. \(left)"
    }

    // MARK: - Grid

    private static let unsettledColor = Color.red.opacity(0.3)
    private static let settledColor = Color.green.opacity(0.3)
    private static let supplementColor = Color.blue.opacity(0.2)

    private func grid(subCourseIndex: Int, holes: [Hole]) -> some View {
        Grid(alignment: .center, horizontalSpacing: 4, verticalSpacing: 4) {
            GridRow {
                Text("Hole")
                    .gridColumnAlignment(.leading)
                ForEach(holes.indices, id: \.self) { index in
                    Text("\(index + 1)")
                }
            }
            .font(.caption.bold())
            ForEach(comparison.fields, id: \.self) { field in
                GridRow {
                    Text(field.label)
                    ForEach(holes.indices, id: \.self) { holeIndex in
                        cellView(Cell.ID(subCourse: subCourseIndex, hole: holeIndex, field: field))
                    }
                }
            }
        }
    }

    // MARK: - Ratings and slopes

    private var ratingGrid: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
            GridRow {
                Text("Round")
                Text("Tee")
                Text("")
                Text("Rating / Slope")
            }
            .font(.caption.bold())
            ForEach(comparison.ratingCells) { cell in
                GridRow {
                    Text(ScorecardRounds.name(of: cell.id.round, in: review.course))
                    Text(cell.id.tee)
                    Text(cell.id.gender == .male ? "Men" : "Women")
                    ratingView(cell)
                }
            }
        }
    }

    @ViewBuilder
    private func ratingView(_ cell: ScorecardComparison.RatingCell) -> some View {
        let api = Self.text(rating: cell.apiRating, slope: cell.apiSlope)
        let scorecard = Self.text(rating: cell.scorecardRating ?? cell.apiRating, slope: cell.scorecardSlope ?? cell.apiSlope)
        switch cell.status {
        case .discrepancy:
            let choice = ratingChoices[cell.id]
            Menu {
                Button("OpenGolfAPI: \(api)") { ratingChoices[cell.id] = .api }
                Button("Scorecard: \(scorecard)") { ratingChoices[cell.id] = .scorecard }
            } label: {
                Text(choice.map { $0 == .api ? api : scorecard } ?? "\(api) | \(scorecard)")
                    .monospacedDigit()
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(choice == nil ? Self.unsettledColor : Self.settledColor, in: RoundedRectangle(cornerRadius: 4))
        case .supplement:
            Text(scorecard)
                .monospacedDigit()
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Self.supplementColor, in: RoundedRectangle(cornerRadius: 4))
        case .match, .unverified:
            Text(api)
                .monospacedDigit()
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
        }
    }

    /// A rating and slope as a scorecard prints them, such as "72.5 / 140".
    static func text(rating: Double?, slope: Int?) -> String {
        let rating = rating.map { $0.formatted(.number.precision(.fractionLength(1))) } ?? "–"
        return "\(rating) / \(slope.map(String.init) ?? "–")"
    }

    @ViewBuilder
    private func cellView(_ id: Cell.ID) -> some View {
        if let cell = comparison.cells[id] {
            switch cell.status {
            case .discrepancy:
                Menu {
                    Button("OpenGolfAPI: \(Self.text(cell.apiValue))") { choices[id] = cell.apiValue ?? 0 }
                    Button("Scorecard: \(Self.text(cell.scorecardValue))") { choices[id] = cell.scorecardValue ?? 0 }
                    Button("Other...") {
                        typedValue = ""
                        typedCell = cell
                    }
                } label: {
                    Text(choices[id].map { Self.text($0) } ?? "\(Self.text(cell.apiValue)) | \(Self.text(cell.scorecardValue))")
                        .monospacedDigit()
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .frame(minWidth: 44)
                .background(choices[id] == nil ? Self.unsettledColor : Self.settledColor, in: RoundedRectangle(cornerRadius: 4))
            case .supplement:
                valueText(cell.scorecardValue)
                    .background(Self.supplementColor, in: RoundedRectangle(cornerRadius: 4))
            case .match, .unverified:
                valueText(cell.apiValue)
            }
        } else {
            valueText(nil)
        }
    }

    private func valueText(_ value: Int?) -> some View {
        Text(Self.text(value))
            .monospacedDigit()
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .frame(minWidth: 44)
    }

    /// A value as the grid shows it. A missing value, or 0, is a dash.
    static func text(_ value: Int?) -> String {
        guard let value, value > 0 else { return "–" }
        return String(value)
    }

    private func legend(_ label: String, color: Color) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 3)
                .fill(color)
                .frame(width: 14, height: 14)
            Text(label)
                .foregroundStyle(.secondary)
        }
    }

    private func chooseAll(_ choice: ScorecardComparison.RatingChoice) {
        for cell in discrepancies {
            choices[cell.id] = (choice == .api ? cell.apiValue : cell.scorecardValue) ?? 0
        }
        for cell in ratingDiscrepancies {
            ratingChoices[cell.id] = choice
        }
    }
}
