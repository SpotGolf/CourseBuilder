import Foundation
import CourseDataSwift

/// What is known about the imagery in one map tile: when it was captured and by whom.
struct TileMetadata: Identifiable, Equatable {
    let key: MapTileKey
    /// The days the imagery was captured, as `yyyy-MM-dd`, oldest first. A tile can hold more
    /// than one capture. Empty when the source does not say.
    var captureDates: [String] = []
    /// Who the imagery is from, such as "Vantor (Vivid Advanced)".
    var source: String?
    /// The size of one pixel of the source imagery, in meters.
    var resolutionMeters: Double?
    /// How far the imagery may be from its true place, in meters.
    var accuracyMeters: Double?

    var id: MapTileKey { key }

    /// The tile as `zoom/x/y`.
    var name: String { "\(key.zoom)/\(key.x)/\(key.y)" }
}

extension MapTileKey {
    /// The area the tile covers.
    var box: OverpassAPIClient.BoundingBox {
        NAIPImageryClient.tileBox(zoom: zoom, x: x, y: y)
    }
}

/// Looks up the metadata of map tiles from the service their imagery comes from.
enum TileMetadataFetch {
    static let maxConcurrentRequests = 8

    /// The metadata of each tile, in the order given. All tiles must be of the same layer.
    static func run(for keys: [MapTileKey], naip: NAIPImageryClient, session: URLSession = .shared) async throws -> [TileMetadata] {
        guard let layer = keys.first?.layer else { return [] }
        switch layer {
        case .esri: return try await esri(for: keys, session: session)
        case .naip: return try await naip.metadata(for: keys)
        }
    }

    // MARK: - Esri

    /// One capture in the World Imagery service's Citations layer.
    struct EsriCitation: Equatable {
        var date: String?
        var source: String?
        var resolutionMeters: Double?
        var accuracyMeters: Double?
        /// The tile zooms the capture is shown at.
        var fromLevel: Int
        var toLevel: Int
        var drawOrder: Int
    }

    /// The Citations layer of the World Imagery map service.
    static let esriCitationsLayer = 4

    private static func esri(for keys: [MapTileKey], session: URLSession) async throws -> [TileMetadata] {
        var results: [MapTileKey: TileMetadata] = [:]
        try await withThrowingTaskGroup(of: TileMetadata.self) { group in
            var next = 0
            while next < keys.count || !group.isEmpty {
                while next < keys.count, next - results.count < maxConcurrentRequests {
                    let key = keys[next]
                    next += 1
                    group.addTask {
                        var request = URLRequest(url: esriIdentifyURL(for: key))
                        request.setValue(TileLoader.userAgent, forHTTPHeaderField: "User-Agent")
                        let (data, response) = try await session.data(for: request)
                        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                        guard status == 200 else { throw FetchError.serverError(statusCode: status) }
                        return metadata(for: key, citation: pick(try parseEsriCitations(data: data), zoom: key.zoom))
                    }
                }
                if let metadata = try await group.next() {
                    results[metadata.key] = metadata
                }
            }
        }
        return keys.compactMap { results[$0] }
    }

    enum FetchError: LocalizedError {
        case serverError(statusCode: Int)
        case badResponse

        var errorDescription: String? {
            switch self {
            case .serverError(let code): "The imagery server returned HTTP \(code). Try again in a moment."
            case .badResponse: "The imagery server sent an unexpected response."
            }
        }
    }

    /// Asks the Citations layer what imagery is at the middle of the tile.
    static func esriIdentifyURL(for key: MapTileKey) -> URL {
        let box = key.box
        var components = URLComponents(string: "https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/identify")!
        components.queryItems = [
            URLQueryItem(name: "geometry", value: "\((box.west + box.east) / 2),\((box.south + box.north) / 2)"),
            URLQueryItem(name: "geometryType", value: "esriGeometryPoint"),
            URLQueryItem(name: "sr", value: "4326"),
            URLQueryItem(name: "layers", value: "all:\(esriCitationsLayer)"),
            URLQueryItem(name: "tolerance", value: "0"),
            URLQueryItem(name: "mapExtent", value: "\(box.west),\(box.south),\(box.east),\(box.north)"),
            URLQueryItem(name: "imageDisplay", value: "\(WebMercator.tileSize),\(WebMercator.tileSize),96"),
            URLQueryItem(name: "returnGeometry", value: "false"),
            URLQueryItem(name: "f", value: "json"),
        ]
        return components.url!
    }

    /// The captures in an `identify` response. The service writes every value as text, and
    /// "Null" where it has none.
    static func parseEsriCitations(data: Data) throws -> [EsriCitation] {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]] else { throw FetchError.badResponse }
        return results.compactMap { result in
            guard result["layerId"] as? Int == esriCitationsLayer,
                  let attributes = result["attributes"] as? [String: Any] else { return nil }
            func text(_ name: String) -> String? {
                guard let value = attributes[name] as? String, !value.isEmpty, value != "Null" else { return nil }
                return value
            }
            guard let from = text("FROM_CACHE_LEVEL").flatMap(Int.init), let to = text("TO_CACHE_LEVEL").flatMap(Int.init) else { return nil }
            let date = text("DATE (YYYYMMDD)").flatMap { value -> String? in
                guard value.count == 8, Int(value) != nil else { return nil }
                return "\(value.prefix(4))-\(value.dropFirst(4).prefix(2))-\(value.suffix(2))"
            }
            let source: String? = switch (text("SOURCE"), text("SOURCE_INFO")) {
            case (let provider?, let product?) where provider != product: "\(provider) (\(product))"
            case (let provider?, _): provider
            case (nil, let product): product
            }
            return EsriCitation(
                date: date,
                source: source,
                resolutionMeters: text("RESOLUTION (M)").flatMap(Double.init),
                accuracyMeters: text("ACCURACY (M)").flatMap(Double.init),
                fromLevel: from,
                toLevel: to,
                drawOrder: text("DRAW_ORDER").flatMap(Int.init) ?? 0
            )
        }
    }

    /// The capture shown at the tile zoom: the one drawn on top, and of those the newest. A tile
    /// zoomed past every capture shows the most detailed one, scaled up.
    static func pick(_ citations: [EsriCitation], zoom: Int) -> EsriCitation? {
        var candidates = citations.filter { ($0.fromLevel...max($0.fromLevel, $0.toLevel)).contains(zoom) }
        if candidates.isEmpty, let top = citations.filter({ $0.toLevel < zoom }).map(\.toLevel).max() {
            candidates = citations.filter { $0.toLevel == top }
        }
        return candidates.max { ($0.drawOrder, $0.date ?? "") < ($1.drawOrder, $1.date ?? "") }
    }

    private static func metadata(for key: MapTileKey, citation: EsriCitation?) -> TileMetadata {
        TileMetadata(
            key: key,
            captureDates: citation?.date.map { [$0] } ?? [],
            source: citation?.source,
            resolutionMeters: citation?.resolutionMeters,
            accuracyMeters: citation?.accuracyMeters
        )
    }
}
