/// Broad silhouettes for the map. ICAO type designators can disambiguate
/// aircraft such as a Bell 407 broadcasting the light airplane category A1.
enum AircraftShape: Hashable, Sendable {
    case large, small, helicopter, unknown

    init(typeCode: String?, category: String?) {
        let code = typeCode?.uppercased() ?? ""
        if Self.rotorcraft.contains(code) {
            self = .helicopter
        } else if Self.smallPlanes.contains(code) {
            self = .small
        } else if Self.largePlanes.contains(code) {
            self = .large
        } else {
            self = switch category?.uppercased() {
            case "A1", "A2": .small
            case "A3", "A4", "A5": .large
            case "A7": .helicopter
            default: .unknown
            }
        }
    }

    // Common exact matches only. Prefixes overlap across aircraft classes.
    private static let rotorcraft: Set<String> = [
        "A109", "A119", "A139", "A169", "A189", "AS32", "AS50", "AS55", "AS65",
        "B06", "B105", "B212", "B222", "B407", "B412", "B429", "B430", "B505",
        "EC20", "EC25", "EC30", "EC35", "EC45", "EC55", "EH10", "EN28", "EXEC",
        "H47", "H60", "H64", "H160", "H269", "H500", "H53", "LYNX", "MD52", "MD60",
        "MI8", "MI17", "MM16", "MM24", "R22", "R44", "R66", "S61", "S76", "S92", "UH1"
    ]
    private static let smallPlanes: Set<String> = [
        "A210", "BE20", "BE36", "BE58", "BE76", "BE99", "B350", "C150", "C152", "C172",
        "C182", "C206", "C208", "C210", "C310", "C402", "DA40", "DA42", "DA62", "DHC2",
        "DR40", "DV20", "G115", "LJ35", "P28A", "P28R", "P32R", "P68", "PA34", "PA44",
        "PA46", "PC12", "PC24", "SR20", "SR22", "SW4", "TB20"
    ]
    private static let largePlanes: Set<String> = [
        "A20N", "A21N", "A318", "A319", "A320", "A321", "A332", "A333", "A339", "A343",
        "A346", "A359", "A35K", "A388", "B38M", "B39M", "B3XM", "B733", "B737", "B738",
        "B739", "B744", "B748", "B752", "B753", "B763", "B764", "B772", "B773", "B77L",
        "B77W", "B788", "B789", "B78X", "BCS1", "BCS3", "C17", "E170", "E190", "E195", "E75L"
    ]
}
