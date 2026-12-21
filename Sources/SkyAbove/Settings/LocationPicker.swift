import SwiftUI

struct LocationPicker: View {
    let model: AppModel
    let done: () -> Void
    @State private var query = ""
    @State private var matches: [MapData.City] = []
    @FocusState private var searching: Bool

    var body: some View {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let point = PlaceSearch.coordinates(term)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("Search cities or coordinates", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .focused($searching)
                    .onExitCommand(perform: done)
                    .help("Search offline by city name or enter latitude, longitude in decimal degrees.")
                    .onChange(of: term) {
                        matches = point == nil ? PlaceSearch.cities(for: term, in: model.atlas) : []
                    }
                    .onSubmit {
                        guard !term.isEmpty else { return }
                        if let point { choose(point, name: "Custom location") }
                        else if let city = matches.first { choose(city.position, name: city.name) }
                    }
                Button("Cancel", action: done)
                    .settingsButton()
                    .keyboardShortcut(.cancelAction)
            }

            if let point {
                Button("Set center to \(term)", systemImage: "mappin") {
                    choose(point, name: "Custom location")
                }
                .buttonStyle(.plain)
            } else if !matches.isEmpty {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(matches, id: \.self) { city in
                            Button {
                                choose(city.position, name: city.name)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(city.name).font(.headline)
                                        Text([city.state, city.country].filter { !$0.isEmpty }.joined(separator: ", "))
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "arrow.up.right").foregroundStyle(.secondary)
                                        .accessibilityHidden(true)
                                }
                                .frame(minHeight: 51)
                                .contentShape(.rect)
                            }
                            Divider()
                        }
                    }
                    .buttonStyle(.plain)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: CGFloat(min(3, matches.count)) * 52)
            } else if !term.isEmpty {
                Text("No matching city. Try decimal coordinates, such as 47.61, -122.33.")
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.bottom, 8)
        .onAppear { searching = true }
    }

    private func choose(_ point: GeoPoint, name: String) {
        model.choose(point: point, name: name)
        done()
    }
}
