import Foundation

enum PlaceSearch {
    static func coordinates(_ query: String) -> GeoPoint? {
        let parts = query.split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let latitude = Double(parts[0].trimmingCharacters(in: .whitespaces)),
              let longitude = Double(parts[1].trimmingCharacters(in: .whitespaces)) else { return nil }
        let point = GeoPoint(latitude: latitude, longitude: longitude)
        return point.isValid ? point : nil
    }

    static func cities(for query: String, in atlas: MapData) -> [MapData.City] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return [] }
        let matches = atlas.cities.filter { $0.name.localizedStandardContains(term) }
        let prefix = matches.filter { $0.name.localizedStandardRange(of: term)?.lowerBound == $0.name.startIndex }
        let remaining = matches.filter { $0.name.localizedStandardRange(of: term)?.lowerBound != $0.name.startIndex }
        return Array((prefix + remaining).prefix(12))
    }
}
