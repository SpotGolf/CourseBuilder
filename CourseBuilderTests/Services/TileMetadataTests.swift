import Foundation
import Testing
@testable import CourseBuilder
import CourseDataSwift

@Suite("Tile metadata")
struct TileMetadataTests {
    /// An `identify` answer as the World Imagery service sends it: every value is text.
    private let identifyJSON = """
    {"results":[
      {"layerId":0,"attributes":{"DATE (YYYYMMDD)":"20200101","FROM_CACHE_LEVEL":"0","TO_CACHE_LEVEL":"23"}},
      {"layerId":4,"attributes":{"DATE (YYYYMMDD)":"20251116","RESOLUTION (M)":"0.34","ACCURACY (M)":"8.47","FROM_CACHE_LEVEL":"12","TO_CACHE_LEVEL":"19","SOURCE_INFO":"Vivid Advanced","DRAW_ORDER":"80","SOURCE":"Vantor"}},
      {"layerId":4,"attributes":{"DATE (YYYYMMDD)":"20251001","RESOLUTION (M)":"0.3","ACCURACY (M)":"5","FROM_CACHE_LEVEL":"20","TO_CACHE_LEVEL":"20","SOURCE_INFO":"Vivid Premium","DRAW_ORDER":"80","SOURCE":"Vantor"}},
      {"layerId":4,"attributes":{"DATE (YYYYMMDD)":"Null","RESOLUTION (M)":"15","ACCURACY (M)":"12","FROM_CACHE_LEVEL":"0","TO_CACHE_LEVEL":"11","SOURCE_INFO":"TerraColor NextGen","DRAW_ORDER":"70","SOURCE":"Earthstar Geographics"}}
    ]}
    """

    @Test func citationsComeFromTheCitationsLayerOnly() throws {
        let citations = try TileMetadataFetch.parseEsriCitations(data: Data(identifyJSON.utf8))

        #expect(citations.count == 3)
        #expect(citations[0] == TileMetadataFetch.EsriCitation(
            date: "2025-11-16", source: "Vantor (Vivid Advanced)", resolutionMeters: 0.34, accuracyMeters: 8.47,
            fromLevel: 12, toLevel: 19, drawOrder: 80
        ))
        // "Null" is no value.
        #expect(citations[2].date == nil)
        #expect(citations[2].source == "Earthstar Geographics (TerraColor NextGen)")
    }

    @Test func citationIsPickedByTileZoom() throws {
        let citations = try TileMetadataFetch.parseEsriCitations(data: Data(identifyJSON.utf8))

        #expect(TileMetadataFetch.pick(citations, zoom: 10)?.resolutionMeters == 15)
        #expect(TileMetadataFetch.pick(citations, zoom: 19)?.date == "2025-11-16")
        #expect(TileMetadataFetch.pick(citations, zoom: 20)?.date == "2025-10-01")
        // Past every capture, the most detailed one is shown scaled up.
        #expect(TileMetadataFetch.pick(citations, zoom: 22)?.date == "2025-10-01")
        #expect(TileMetadataFetch.pick([], zoom: 18) == nil)
    }

    @Test func newestCaptureWinsWhenTwoAreDrawnAtTheSameZoom() {
        let old = TileMetadataFetch.EsriCitation(date: "2021-05-01", fromLevel: 12, toLevel: 19, drawOrder: 80)
        let new = TileMetadataFetch.EsriCitation(date: "2024-05-01", fromLevel: 12, toLevel: 19, drawOrder: 80)
        let onTop = TileMetadataFetch.EsriCitation(date: "2019-05-01", fromLevel: 12, toLevel: 19, drawOrder: 90)

        #expect(TileMetadataFetch.pick([old, new], zoom: 18) == new)
        #expect(TileMetadataFetch.pick([old, new, onTop], zoom: 18) == onTop)
    }

    @Test func badAnswerIsAnError() {
        #expect(throws: (any Error).self) { try TileMetadataFetch.parseEsriCitations(data: Data(#"{"error":{}}"#.utf8)) }
    }

    @Test func identifyAsksForTheMiddleOfTheTile() throws {
        let key = MapTileKey(layer: .esri, zoom: 1, x: 0, y: 0)
        let url = TileMetadataFetch.esriIdentifyURL(for: key)
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        let values = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })

        #expect(url.path.hasSuffix("/World_Imagery/MapServer/identify"))
        #expect(values["layers"] == "all:4")
        #expect(values["returnGeometry"] == "false")
        let point = try #require(values["geometry"]?.split(separator: ",").compactMap { Double($0) })
        #expect(abs(point[0] - -90) < 1e-6)
        #expect(point[1] > 0 && point[1] < 85.06)
    }

    @Test func sheetText() {
        let key = MapTileKey(layer: .naip, zoom: 18, x: 54321, y: 98765)
        let tile = TileMetadata(key: key, captureDates: ["2023-09-25", "2023-09-26"], resolutionMeters: 0.3)

        #expect(tile.name == "18/54321/98765")
        #expect(TileInfoSheet.dates(tile) == "2023-09-25, 2023-09-26")
        #expect(TileInfoSheet.dates(TileMetadata(key: key)) == "—")
        #expect(TileInfoSheet.meters(0.3) == "0.3 m")
        #expect(TileInfoSheet.meters(8.468) == "8.47 m")
        #expect(TileInfoSheet.meters(nil) == "—")
    }
}

@Suite("NAIP scenes")
struct NAIPSceneTests {
    typealias BoundingBox = OverpassAPIClient.BoundingBox

    @Test func scenesAreParsedFromASearch() throws {
        let json = """
        {"features":[
          {"id":"co_sw_2023","bbox":[-105.13,39.87,-105.06,39.94],"properties":{"datetime":"2023-09-25T16:00:00Z","gsd":0.3}},
          {"id":"no_bbox","properties":{"datetime":"2023-09-25T16:00:00Z"}},
          {"id":"co_sw_2021","bbox":[-105.13,39.87,-105.06,39.94],"properties":{"datetime":"2021-08-13T16:00:00Z"}}
        ]}
        """
        let scenes = try NAIPImageryClient.parseScenes(data: Data(json.utf8))

        #expect(scenes == [
            NAIPImageryClient.Scene(id: "co_sw_2023", date: "2023-09-25", year: 2023, gsd: 0.3, box: BoundingBox(south: 39.87, west: -105.13, north: 39.94, east: -105.06)),
            NAIPImageryClient.Scene(id: "co_sw_2021", date: "2021-08-13", year: 2021, gsd: 1.0, box: BoundingBox(south: 39.87, west: -105.13, north: 39.94, east: -105.06)),
        ])
    }

    @Test func searchCanBeLimitedToYears() throws {
        let box = BoundingBox(south: 39.99, west: -105.05, north: 40.02, east: -105.0)
        let limited = NAIPImageryClient.buildSearchRequest(for: box, years: 2021...2023)
        let limitedData = try #require(limited.httpBody)
        let body = try #require(try JSONSerialization.jsonObject(with: limitedData) as? [String: Any])

        #expect(body["datetime"] as? String == "2021-01-01T00:00:00Z/2023-12-31T23:59:59Z")
        let plainData = try #require(NAIPImageryClient.buildSearchRequest(for: box).httpBody)
        let plain = try #require(try JSONSerialization.jsonObject(with: plainData) as? [String: Any])
        #expect(plain["datetime"] == nil)
    }

    @Test func boxesThatOnlyTouchDoNotIntersect() {
        let box = BoundingBox(south: 0, west: 0, north: 1, east: 1)

        #expect(box.intersects(BoundingBox(south: 0.5, west: 0.5, north: 2, east: 2)))
        #expect(!box.intersects(BoundingBox(south: 1, west: 0, north: 2, east: 1)))
        #expect(!box.intersects(BoundingBox(south: 2, west: 2, north: 3, east: 3)))
    }

    @Test func tileBoxIsTheTilesArea() {
        let box = NAIPImageryClient.tileBox(zoom: 1, x: 1, y: 1)

        #expect(abs(box.west) < 1e-9 && abs(box.east - 180) < 1e-9)
        #expect(abs(box.north) < 1e-9 && box.south < -85)
    }
}
