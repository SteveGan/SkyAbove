import Foundation

/// Natural Earth populated places, largest first, for search and labels.
struct MapData: Sendable {
    struct City: Hashable, Sendable {
        let name: String
        let state: String
        let country: String
        let position: GeoPoint
        let population: Int
    }

    let cities: [City]

    init() throws {
        guard let url = Bundle.module.url(forResource: "cities", withExtension: "bin") else {
            throw CocoaError(.fileNoSuchFile)
        }
        try self.init(data: Data(contentsOf: url))
    }

    init(data: Data) throws {
        guard data.starts(with: "SKY2".utf8) else { throw CocoaError(.fileReadCorruptFile) }
        cities = try data.withUnsafeBytes { bytes in
            var reader = Reader(bytes: bytes, cursor: 4)
            let count = Int(try reader.next(UInt16.self))
            var cities = [City]()
            cities.reserveCapacity(count)
            for _ in 0..<count {
                let population = Int(try reader.next(UInt32.self))
                let latitude = Double(Float(bitPattern: try reader.next(UInt32.self)))
                let longitude = Double(Float(bitPattern: try reader.next(UInt32.self)))
                let position = GeoPoint(latitude: latitude, longitude: longitude)
                let name = try reader.string()
                guard position.isValid, !name.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
                cities.append(try City(name: name, state: reader.string(), country: reader.string(),
                                       position: position, population: population))
            }
            guard !cities.isEmpty, reader.cursor == bytes.count else { throw CocoaError(.fileReadCorruptFile) }
            return cities
        }
    }

    /// Bounded little-endian reader for prepare-map.py.
    private struct Reader {
        let bytes: UnsafeRawBufferPointer
        var cursor: Int

        mutating func next<T: FixedWidthInteger>(_ type: T.Type) throws -> T {
            guard bytes.count - cursor >= MemoryLayout<T>.size else { throw CocoaError(.fileReadCorruptFile) }
            defer { cursor += MemoryLayout<T>.size }
            return T(littleEndian: bytes.loadUnaligned(fromByteOffset: cursor, as: T.self))
        }

        mutating func string() throws -> String {
            let length = Int(try next(UInt8.self))
            guard length <= bytes.count - cursor,
                  let text = String(bytes: bytes[cursor..<(cursor + length)], encoding: .utf8)
            else { throw CocoaError(.fileReadCorruptFile) }
            cursor += length
            return text
        }
    }
}
