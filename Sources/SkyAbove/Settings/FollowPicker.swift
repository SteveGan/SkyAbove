import SwiftUI

struct FollowPicker: View {
    let model: AppModel
    let cancel: () -> Void
    @FocusState private var searching: Bool
    @State private var query = ""
    @State private var kind: Marker.Kind?
    @State private var submittedTerm: String?
    @State private var field: FlightLookup.Kind?

    private struct Filter: Hashable {
        let term: String
        let kind: Marker.Kind?
        let flights: Bool
        let satellites: Bool
        let online: Bool
        let display: String
    }

    var body: some View {
        let filter = Filter(term: query.trimmingCharacters(in: .whitespacesAndNewlines), kind: kind,
                            flights: model.settings.flights, satellites: model.settings.satellites,
                            online: model.followSearch.online, display: model.selectedDisplayID)
        VStack(spacing: 10) {
            HStack {
                TextField("Call sign, registration, name or ID", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .focused($searching)
                    .onExitCommand(perform: cancel)
                    .onChange(of: query) { if query.isEmpty { field = nil } }
                    .onSubmit { submittedTerm = query.trimmingCharacters(in: .whitespacesAndNewlines) }
                Button("Cancel", action: cancel)
                    .settingsButton()
                    .keyboardShortcut(.cancelAction)
            }
            Picker("Object type", selection: $kind) {
                Text("All").tag(nil as Marker.Kind?)
                Text("Flights").tag(Marker.Kind.aircraft as Marker.Kind?)
                Text("Satellites").tag(Marker.Kind.satellite as Marker.Kind?)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if model.panelVisible {
                // A new filter retires the previous results and cancels both
                // requests without taking focus away from the search field.
                FollowResults(model: model, term: filter.term, kind: kind, submittedTerm: $submittedTerm, field: $field)
                    .id(filter)
            }
        }
        .padding(.bottom, 8)
        .onAppear { searching = true }
    }
}
