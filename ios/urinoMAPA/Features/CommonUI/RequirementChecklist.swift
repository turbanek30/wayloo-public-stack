import SwiftUI

/// What still keeps a form's save button disabled, ticked off as each step is done
/// (design review S31). A grey Save with no reason given leaves people guessing, so forms show
/// this as a section footer while anything is missing and read `accessibilitySummary` as the
/// button's hint.
struct RequirementChecklist: View {
    struct Item: Identifiable {
        let label: String
        let isMet: Bool
        var id: String { label }
    }

    /// Short lead-in, such as "To save:".
    let title: String
    let items: [Item]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
            ForEach(items) { item in
                Label {
                    Text(item.label)
                } icon: {
                    Image(systemName: item.isMet ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(item.isMet ? AppTheme.statusOpen : Color.secondary)
                }
            }
        }
        .font(.footnote)
        .fixedSize(horizontal: false, vertical: true)
        // One element that names only what is missing; the ticked steps are visual progress.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.accessibilitySummary(title: title, items: items) ?? title)
    }

    /// "To save: Pick a location on the map and Enter a name", or nil when nothing is missing.
    static func accessibilitySummary(title: String, items: [Item]) -> String? {
        let missing = items.filter { !$0.isMet }.map(\.label)
        guard !missing.isEmpty else { return nil }
        return "\(title) \(ListFormatter.localizedString(byJoining: missing))"
    }
}

#Preview {
    Form {
        Section {
            Text("Map")
        } footer: {
            RequirementChecklist(title: "To save:", items: [
                .init(label: "Pick a location on the map", isMet: true),
                .init(label: "Enter a name", isMet: false),
            ])
        }
    }
}
