import SwiftUI

/// The Trackpad page: the edge sliders and the corners.
struct TrackpadView: View {
    @ObservedObject var model: TrackpadModel

    var body: some View {
        SettingsPage(page: .trackpad, status: model.saveStatus,
                     permissionDetail: "The sliders and corners work, but the pointer is held still and a corner's tap kept from clicking only once HyperSpace is allowed in \(Wording.accessibilityPane).") {
            Section {
                SwitchRow(title: "Edge sliders", detail: "Slide one finger along an edge: up and down on the sides, sideways on the top and bottom.",
                          isOn: model.edgeSliders, set: model.setEdgeSliders)
                ForEach(TrackpadModel.Edge.allCases, id: \.self) { edge in
                    edgePicker(edge)
                }
            } header: {
                Text("Edges")
            } footer: {
                SectionFooter("The pointer stays still while you slide; moving across the edge, a second finger or pressing the trackpad leaves it as usual. Seek sends the arrow keys, up or right going forward: videos jump back and forward, editors move the playhead. Brightness changes the built-in display and Apple displays.")
            }

            Section {
                ForEach(TrackpadCorner.allCases, id: \.self) { corner in
                    SettingRow(title: TrackpadModel.cornerTitle(corner)) {
                        // The ready-made actions of the mouse buttons, or nothing.
                        SettingPicker("Action of a double tap in the \(TrackpadModel.cornerTitle(corner).lowercased()) corner",
                                      selection: model.corners[corner] ?? "none",
                                      groups: TrackpadModel.cornerChoices(current: model.corners[corner])) {
                            model.setCorner($0, for: corner)
                        }
                    }
                }
            } header: {
                Text("Corners")
            } footer: {
                SectionFooter("Double-tap a corner with one finger to run its action. A tap or click in a corner with an action does nothing else.")
            }
        }
    }

    /// A row like every other setting's (`SettingRow`), its menu sized to its choice, as the corners'.
    private func edgePicker(_ edge: TrackpadModel.Edge) -> some View {
        SettingRow(title: edge.title) {
            SettingPicker(edge.title, selection: model.edge(edge), groups: TrackpadModel.edgeChoices) {
                model.setEdge($0, for: edge)
            }
        }
        .disabled(!model.edgeSliders)
    }
}
