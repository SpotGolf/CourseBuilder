import SwiftUI

/// The tiles to show metadata for: the ones in view when the user asked.
struct TileInfoRequest: Identifiable {
    let id = UUID()
    let layer: ImageryLayer
    /// Top row first.
    let keys: [MapTileKey]
}

/// A dialog with the metadata of each map tile in view: when its imagery was captured, who it is
/// from, and how detailed and accurate it is.
struct TileInfoSheet: View {
    let request: TileInfoRequest
    let naip: NAIPImageryClient

    private enum Phase {
        case loading
        case loaded([TileMetadata])
        case failed(String)
    }

    @State private var phase: Phase = .loading
    @State private var selection: Set<TileMetadata.ID> = []
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Tile Metadata")
                    .font(.headline)
                Text("\(request.layer.name) · \(request.keys.count) \(request.keys.count == 1 ? "tile" : "tiles") in view")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Group {
                switch phase {
                case .loading:
                    ProgressView("Fetching metadata…")
                case .loaded(let tiles) where tiles.isEmpty:
                    ContentUnavailableView("No tiles in view", systemImage: "square.grid.3x3", description: Text("Zoom in to see \(request.layer.name)."))
                case .loaded(let tiles):
                    table(tiles)
                case .failed(let message):
                    ContentUnavailableView {
                        Label("The metadata could not be fetched.", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(message)
                    } actions: {
                        Button("Retry") { Task { await load() } }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 680, height: 460)
        .task { await load() }
    }

    private func table(_ tiles: [TileMetadata]) -> some View {
        Table(tiles, selection: $selection) {
            TableColumn("Tile") { Text($0.name).monospacedDigit() }
                .width(min: 110, ideal: 130)
            TableColumn("Captured") { Text(Self.dates($0)).monospacedDigit() }
                .width(min: 90, ideal: 110)
            TableColumn("Source") { Text($0.source ?? "—") }
            TableColumn("Resolution") { Text(Self.meters($0.resolutionMeters)).monospacedDigit() }
                .width(min: 70, ideal: 80)
            TableColumn("Accuracy") { Text(Self.meters($0.accuracyMeters)).monospacedDigit() }
                .width(min: 70, ideal: 80)
        }
    }

    private func load() async {
        phase = .loading
        do {
            phase = .loaded(try await TileMetadataFetch.run(for: request.keys, naip: naip))
        } catch is CancellationError {
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// The capture dates, or a dash when the source gives none.
    static func dates(_ tile: TileMetadata) -> String {
        tile.captureDates.isEmpty ? "—" : tile.captureDates.joined(separator: ", ")
    }

    /// A length such as "0.34 m", or a dash for none.
    static func meters(_ value: Double?) -> String {
        guard let value else { return "—" }
        return "\(value.formatted(.number.precision(.fractionLength(0...2)))) m"
    }
}
