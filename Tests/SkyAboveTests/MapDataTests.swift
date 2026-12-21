import Foundation
import Testing
@testable import SkyAbove

struct MapDataTests {
    @Test func gazetteerIncludesDistinctCitiesWithTheSameName() throws {
        let cities = try MapData().cities
        #expect(cities.count == 7_342)
        let portlands = cities.filter { $0.name == "Portland" && $0.country == "United States" }
        #expect(Set(portlands.map(\.state)).isSuperset(of: ["Maine", "Oregon"]))
        #expect(cities.allSatisfy { $0.position.isValid && !$0.name.isEmpty })
    }

    @Test func citiesAreRankedByPopulationForLabelPlacement() throws {
        let cities = try MapData().cities
        #expect(zip(cities, cities.dropFirst()).allSatisfy { $0.population >= $1.population })
        let seattle = try #require(cities.first { $0.name == "Seattle" })
        #expect(seattle.position.distance(to: .seattle) < 2)
        #expect(seattle.population > 300_000)
    }

    @Test(arguments: [
        Data("SKY1".utf8),                   // Wrong version
        Data("SKY2".utf8),                   // Missing count
        Data("SKY2".utf8) + Data([0, 0]),    // Empty gazetteer
        Data("SKY2".utf8) + Data([1, 0])     // Missing city
    ])
    func malformedCityDataThrows(data: Data) {
        #expect(throws: CocoaError(.fileReadCorruptFile)) {
            try MapData(data: data)
        }
    }
}
