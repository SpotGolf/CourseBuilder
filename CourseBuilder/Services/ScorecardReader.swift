import Foundation

/// What was read from a course's scorecard.
struct ScorecardReading: Equatable {
    /// One nine of the scorecard. A value that could not be read is nil.
    struct Nine: Equatable {
        var name: String
        var par: [Int?] = []
        var menHandicap: [Int?] = []
        var womenHandicap: [Int?] = []
        var tees: [Tee] = []

        var holeCount: Int {
            max(par.count, menHandicap.count, womenHandicap.count, tees.map(\.yardages.count).max() ?? 0)
        }
    }

    struct Tee: Equatable {
        var name: String
        var yardages: [Int?]
    }

    /// The rating and slope of a round from one tee. A round is one nine, or two played together.
    struct Rating: Equatable {
        var tee: String
        var isWomens = false
        /// The names of the round's nines. Empty when the rating is for the whole course.
        var nines: [String] = []
        var rating: Double?
        var slope: Int?
    }

    var nines: [Nine]
    var ratings: [Rating] = []
}

/// What the user gave to check a course against: the address of a web page that has the course's
/// scorecard, and scorecard image or PDF files. More than one address can be given, one on each
/// line, and an address can also be of an image or a PDF.
struct ScorecardInput: Equatable {
    var text = ""
    var files: [URL] = []

    var isEmpty: Bool {
        files.isEmpty && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The web addresses and then the files. Throws when a line is not a web address.
    func sources() throws -> [URL] {
        let lines = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let urls = try lines.map { line -> URL in
            guard let url = URL(string: line), let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https", url.host != nil else {
                throw ScorecardReader.ReadError.invalidURL(line)
            }
            return url
        }
        return urls + files
    }
}

/// Reads scorecards with Claude Code, which the user has installed and signed in to. Scorecards
/// are laid out in too many ways for plain text recognition: several nines in one image, a nine
/// in each image, names printed behind the grid.
///
/// The files are saved to a temporary folder and Claude Code is run there, without a terminal,
/// to read them and reply with the scorecard as JSON. For a web page, the page's text is saved
/// along with the images and PDFs it shows or links to, since most clubs post the scorecard as
/// an image.
enum ScorecardReader {
    enum ReadError: LocalizedError, Equatable {
        case invalidURL(String)
        case downloadFailed(URL, Int)
        case notAnImageOrPDF(String)
        case claudeNotFound
        case notSignedIn
        case timedOut
        case failed(String)
        case unreadable

        var errorDescription: String? {
            switch self {
            case .invalidURL(let text):
                "\"\(text)\" is not a web address. A web address starts with http:// or https://."
            case .downloadFailed(let url, let status):
                "\(url.host ?? url.absoluteString) refused the download (HTTP \(status)). Save the scorecard from a web browser and add it as a file."
            case .notAnImageOrPDF(let name):
                "\(name) is not a web page, an image, or a PDF."
            case .claudeNotFound:
                "Claude Code is not installed. It reads the scorecard. Install it from claude.com/claude-code, then run \"claude\" in Terminal and sign in."
            case .notSignedIn:
                "Claude Code is not signed in. Run \"claude\" in Terminal, sign in with /login, and try again."
            case .timedOut:
                "Claude Code took too long to read the scorecard."
            case .failed(let message):
                "Claude Code could not read the scorecard: \(message)"
            case .unreadable:
                "No scorecard data, ratings, or slopes could be found."
            }
        }
    }

    /// Runs Claude Code with a prompt in a folder and returns what it wrote to standard output.
    typealias Runner = @Sendable (_ prompt: String, _ folder: URL) async throws -> Data

    /// Fetches the scorecards and reads them.
    static func read(_ sources: [URL], session: URLSession = .shared, runner: Runner = runClaude) async throws -> ScorecardReading {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CourseBuilder-scorecard-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        var names: [String] = []
        func save(_ data: Data, as fileExtension: String, prefix: String = "scorecard") throws {
            let name = "\(prefix)-\(names.count + 1).\(fileExtension)"
            try data.write(to: folder.appendingPathComponent(name))
            names.append(name)
        }

        for source in sources {
            if source.isFileURL {
                let data = try Data(contentsOf: source)
                guard let fileExtension = fileExtension(for: data) else {
                    throw ReadError.notAnImageOrPDF(source.lastPathComponent)
                }
                try save(data, as: fileExtension)
                continue
            }

            let (data, response) = try await download(source, session: session)
            // The type comes from the data. Web addresses often have no file extension, or the
            // wrong one.
            if let fileExtension = fileExtension(for: data) {
                try save(data, as: fileExtension)
                continue
            }
            guard let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1), html.contains("<") else {
                throw ReadError.notAnImageOrPDF(source.absoluteString)
            }
            try save(Data(cleaned(html: html).utf8), as: "html", prefix: "page")
            // An image that cannot be fetched is left out. The page may still have what is needed.
            for link in imageLinks(inHTML: html, baseURL: response.url ?? source) {
                guard let (image, _) = try? await download(link, session: session),
                      image.count >= minimumImageBytes, let fileExtension = fileExtension(for: image) else { continue }
                try save(image, as: fileExtension)
            }
        }

        let output = try await runner(prompt(for: names), folder)
        return try reading(fromOutput: output)
    }

    private static func download(_ url: URL, session: URLSession) async throws -> (Data, URLResponse) {
        let (data, response) = try await session.data(from: url)
        if let status = (response as? HTTPURLResponse)?.statusCode, !(200...299).contains(status) {
            throw ReadError.downloadFailed(url, status)
        }
        return (data, response)
    }

    // MARK: - Web pages

    /// Images smaller than this are icons and buttons, not scorecards.
    private static let minimumImageBytes = 10_000
    /// The most images and PDFs taken from one page.
    private static let maximumLinks = 10
    /// The most text kept from one page, in characters.
    private static let maximumPageLength = 400_000

    /// Words in an address, or in the tag around it, that point to scorecard data.
    private static let scorecardWords = ["scorecard", "score-card", "score_card", "score card", "rating", "slope", "yardage"]

    /// The images a page shows and the images and PDFs it links to, as full addresses.
    ///
    /// When any of them is marked as a scorecard, by its address or the text of its tag, only
    /// those are returned. Otherwise the first few of the page are, and Claude picks out the
    /// scorecard.
    static func imageLinks(inHTML html: String, baseURL: URL) -> [URL] {
        let patterns = [
            #"<img\b[^>]*?\b(?:data-)?src\s*=\s*["']([^"']+)["'][^>]*>"#,
            #"<a\b[^>]*?\bhref\s*=\s*["']([^"']+\.(?:pdf|png|jpe?g|gif|webp)(?:\?[^"']*)?)["'][^>]*>"#
        ]
        var links: [(url: URL, marked: Bool)] = []
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            let range = NSRange(html.startIndex..., in: html)
            for match in regex.matches(in: html, range: range) {
                guard let tagRange = Range(match.range, in: html), let linkRange = Range(match.range(at: 1), in: html) else { continue }
                let address = html[linkRange].replacingOccurrences(of: "&amp;", with: "&").trimmingCharacters(in: .whitespaces)
                guard !address.lowercased().hasPrefix("data:"), !address.lowercased().contains(".svg"),
                      let url = URL(string: address, relativeTo: baseURL)?.absoluteURL,
                      let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
                      !links.contains(where: { $0.url == url }) else { continue }
                let tag = html[tagRange].lowercased()
                links.append((url, scorecardWords.contains { tag.contains($0) }))
            }
        }
        let marked = links.filter(\.marked)
        return Array((marked.isEmpty ? links : marked).map(\.url).prefix(maximumLinks))
    }

    /// A page's HTML without its scripts, styles, and drawings, which hold no course data.
    static func cleaned(html: String) -> String {
        var text = html
        for pattern in [#"<script\b[\s\S]*?</script>"#, #"<style\b[\s\S]*?</style>"#, #"<svg\b[\s\S]*?</svg>"#, #"<!--[\s\S]*?-->"#] {
            text = text.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
        }
        return String(text.prefix(maximumPageLength))
    }

    /// The file extension for image or PDF data. Nil when the data is neither.
    static func fileExtension(for data: Data) -> String? {
        let bytes = [UInt8](data.prefix(12))
        func starts(_ signature: [UInt8]) -> Bool { bytes.starts(with: signature) }
        if starts([0x89, 0x50, 0x4E, 0x47]) { return "png" }
        if starts([0xFF, 0xD8, 0xFF]) { return "jpg" }
        if starts(Array("GIF8".utf8)) { return "gif" }
        if starts(Array("%PDF".utf8)) { return "pdf" }
        if starts(Array("RIFF".utf8)), bytes.count >= 12, Array(bytes[8..<12]) == Array("WEBP".utf8) { return "webp" }
        return nil
    }

    static func prompt(for fileNames: [String]) -> String {
        """
        Read the file(s) listed below with the Read tool. They are in the current folder and \
        hold a golf course's scorecard. A file named page-N.html is the text of a web page about \
        the course, and the images and PDFs listed after it came from that page. Some of them \
        may be photos or logos: ignore those. Use every file that shows scorecard data.

        Transcribe the scorecard exactly as printed. Do not guess: use null for any value you \
        cannot read.

        Reply with JSON only, no prose and no code fence, in this shape:
        {"subCourses":[{"name":"<name of the nine as printed, or Front or Back>","par":[9 ints],\
        "menHandicap":[9 ints],"womenHandicap":[9 ints or null],\
        "tees":[{"name":"<tee name>","yardages":[9 ints]}]}],
        "ratings":[{"tee":"<tee name>","gender":"M or W","nines":["<name of a nine>"],\
        "rating":<course rating>,"slope":<slope rating>}]}

        One subCourses entry for each nine, in the order printed. Include every tee row, with \
        combination tees. A second handicap row with no label is the women's handicap. When the \
        files show the same nine more than once, give it once.

        One ratings entry for each course rating and slope given, in the files' text or images. \
        "nines" names the nines the rating is for, with the names used in subCourses: two names \
        for a pair of nines such as "Vista/Sunshine", one name for a single nine, and [] when \
        the rating is for the whole course. A rating marked for women, such as "Blue (w)" or \
        "73.9W", has gender "W" and the tee name without the mark.

        The files often lack some of this. That is expected and is not an error. Give what is \
        there: use [] for subCourses or ratings that are not given, and null or an empty list \
        for any part of an entry that is not given.

        Files:
        \(fileNames.joined(separator: "\n"))
        """
    }

    // MARK: - Claude Code

    /// Where Claude Code is installed. Nil when it is not found. An app does not get the PATH of
    /// the user's shell, so the usual places are checked too.
    static func claudeExecutable(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        isExecutable: (String) -> Bool = FileManager.default.isExecutableFile(atPath:)
    ) -> URL? {
        var folders = [
            home.appendingPathComponent(".local/bin").path,
            home.appendingPathComponent(".claude/local").path,
            "/opt/homebrew/bin",
            "/usr/local/bin"
        ]
        folders += (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        return folders.map { URL(fileURLWithPath: $0).appendingPathComponent("claude") }.first { isExecutable($0.path) }
    }

    /// How long Claude Code gets to read the scorecard, in seconds.
    private static let timeout: TimeInterval = 300

    @Sendable static func runClaude(prompt: String, folder: URL) async throws -> Data {
        try await runClaude(arguments: ["-p", prompt, "--allowedTools", "Read", "--output-format", "json"], folder: folder, timeout: timeout)
    }

    /// Runs Claude Code with the given arguments and returns what it prints.
    static func runClaude(arguments: [String], folder: URL, timeout: TimeInterval) async throws -> Data {
        guard let executable = claudeExecutable() else { throw ReadError.claudeNotFound }
        return try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = executable
            process.arguments = arguments
            process.currentDirectoryURL = folder
            process.standardInput = FileHandle.nullDevice
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            var environment = ProcessInfo.processInfo.environment
            let path = [executable.deletingLastPathComponent().path, "/opt/homebrew/bin", "/usr/local/bin", environment["PATH"] ?? "/usr/bin:/bin"]
            environment["PATH"] = path.joined(separator: ":")
            process.environment = environment

            try process.run()
            let timer = DispatchWorkItem { if process.isRunning { process.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let timedOut = !timer.isCancelled && process.terminationReason == .uncaughtSignal
            timer.cancel()
            if timedOut { throw ReadError.timedOut }
            return data
        }.value
    }

    // MARK: - Reply

    /// What Claude Code prints with `--output-format json`.
    private struct Output: Decodable {
        let isError: Bool?
        let result: String?

        enum CodingKeys: String, CodingKey {
            case isError = "is_error"
            case result
        }
    }

    private struct Reply: Decodable {
        struct SubCourse: Decodable {
            let name: String?
            let par: [Int?]?
            let menHandicap: [Int?]?
            let womenHandicap: [Int?]?
            let tees: [Tee]?
        }

        struct Tee: Decodable {
            let name: String?
            let yardages: [Int?]?
        }

        struct Rating: Decodable {
            let tee: String?
            let gender: String?
            let nines: [String]?
            let rating: Double?
            let slope: Int?

            enum CodingKeys: String, CodingKey { case tee, gender, nines, rating, slope }

            /// A part with the wrong type is left out, so the rest of the reply is still used.
            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                tee = try? container.decodeIfPresent(String.self, forKey: .tee)
                gender = try? container.decodeIfPresent(String.self, forKey: .gender)
                nines = try? container.decodeIfPresent([String].self, forKey: .nines)
                if let number = try? container.decodeIfPresent(Double.self, forKey: .rating) {
                    rating = number
                } else {
                    rating = (try? container.decodeIfPresent(String.self, forKey: .rating)).flatMap { Double($0) }
                }
                if let number = try? container.decodeIfPresent(Double.self, forKey: .slope) {
                    slope = Int(number.rounded())
                } else {
                    slope = (try? container.decodeIfPresent(String.self, forKey: .slope)).flatMap { Int($0) }
                }
            }
        }

        let subCourses: [SubCourse]?
        let ratings: [Rating]?
    }

    /// The scorecard in what Claude Code printed.
    static func reading(fromOutput data: Data) throws -> ScorecardReading {
        guard let output = try? JSONDecoder().decode(Output.self, from: data) else {
            throw ReadError.failed("It gave no answer.")
        }
        let result = output.result ?? ""
        if output.isError == true {
            let lowercased = result.lowercased()
            if lowercased.contains("authenticate") || lowercased.contains("/login") || lowercased.contains("oauth") {
                throw ReadError.notSignedIn
            }
            throw ReadError.failed(result.isEmpty ? "It gave no answer." : result)
        }
        return try reading(fromReply: result)
    }

    /// The scorecard in Claude's reply. The JSON is found inside any text or code fence around it.
    static func reading(fromReply reply: String) throws -> ScorecardReading {
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
              let decoded = try? JSONDecoder().decode(Reply.self, from: Data(reply[start...end].utf8)) else {
            throw ReadError.unreadable
        }

        var nines: [ScorecardReading.Nine] = []
        for subCourse in decoded.subCourses ?? [] {
            let nine = ScorecardReading.Nine(
                name: (subCourse.name ?? "").trimmingCharacters(in: .whitespaces),
                par: subCourse.par ?? [],
                menHandicap: subCourse.menHandicap ?? [],
                womenHandicap: subCourse.womenHandicap ?? [],
                tees: (subCourse.tees ?? []).compactMap { tee in
                    guard let name = tee.name?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return nil }
                    return ScorecardReading.Tee(name: name, yardages: tee.yardages ?? [])
                }
            )
            nines += split(nine)
        }
        nines.removeAll { $0.holeCount == 0 }

        let ratings = (decoded.ratings ?? []).compactMap { rating -> ScorecardReading.Rating? in
            guard let tee = rating.tee?.trimmingCharacters(in: .whitespaces), !tee.isEmpty,
                  rating.rating != nil || rating.slope != nil else { return nil }
            let gender = (rating.gender ?? "").lowercased()
            return ScorecardReading.Rating(
                tee: tee,
                isWomens: gender.hasPrefix("w") || gender.hasPrefix("f") || gender.hasPrefix("l"),
                nines: (rating.nines ?? []).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty },
                rating: rating.rating,
                slope: rating.slope
            )
        }
        // The files do not have to hold everything, but they have to hold something.
        guard !nines.isEmpty || !ratings.isEmpty else { throw ReadError.unreadable }
        return ScorecardReading(nines: nines, ratings: ratings)
    }

    /// A round of 18 holes given as one entry becomes a Front and a Back.
    private static func split(_ nine: ScorecardReading.Nine) -> [ScorecardReading.Nine] {
        guard nine.holeCount == 18 else { return [nine] }
        func half(_ values: [Int?], _ second: Bool) -> [Int?] {
            Array(second ? values.dropFirst(9) : values.prefix(9))
        }
        return [false, true].map { second in
            ScorecardReading.Nine(
                name: second ? "Back" : "Front",
                par: half(nine.par, second),
                menHandicap: half(nine.menHandicap, second),
                womenHandicap: half(nine.womenHandicap, second),
                tees: nine.tees.map { ScorecardReading.Tee(name: $0.name, yardages: half($0.yardages, second)) }
            )
        }
    }
}
