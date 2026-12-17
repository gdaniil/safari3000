import AppKit
import ApplicationServices

struct SafariNamedGroupState {
    let names: [String]
    let selectedIndex: Int
}

/// Читает именованные группы из штатного сайдбара указанного окна Safari.
@MainActor
func namedSafariGroups(in window: AXUIElement) -> SafariNamedGroupState? {
    guard AX.role(window) == "AXWindow" else { return nil }
    var queue: [(AXUIElement, Int)] = [(window, 0)]
    var outlines: [AXUIElement] = []
    var offset = 0
    while offset < queue.count {
        guard queue.count <= 500 else { return nil }
        let (node, depth) = queue[offset]
        offset += 1
        let identifier = AX.identifier(node) ?? ""
        let role = AX.role(node)
        if role == "AXWebArea" || identifier.hasPrefix("TabBar") || identifier.hasPrefix("BrowserView") { continue }
        if identifier == "LibraryView", role == "AXOutline" { outlines.append(node); continue }
        if depth < 12 { for child in AX.children(node) { queue.append((child, depth + 1)) } }
    }
    guard outlines.count == 1, let outline = outlines.first,
          let selected = AX.elements(outline, kAXSelectedRowsAttribute), selected.count == 1,
          let row = selected.first, AX.bool(row, kAXSelectedAttribute) == true,
          AX.int(row, kAXDisclosureLevelAttribute) == 1,
          let parent = AX.element(row, kAXDisclosedByRowAttribute),
          AX.int(parent, kAXDisclosureLevelAttribute) == 0,
          AX.bool(parent, kAXDisclosingAttribute) == true,
          let rows = AX.elements(parent, kAXDisclosedRowsAttribute), !rows.isEmpty, rows.count <= 200 else { return nil }
    let pattern = try? NSRegularExpression(pattern: #"^(.+), Tab Group with ([0-9]+) Tabs?$"#)
    func labels(in row: AXUIElement) -> (texts: Set<String>, descriptions: Set<String>) {
        var texts: Set<String> = []
        var descriptions: Set<String> = []
        var budget = 24
        func collect(_ node: AXUIElement, depth: Int) {
            guard budget > 0 else { return }
            budget -= 1
            for attribute in [kAXTitleAttribute, kAXValueAttribute] {
                if let text = AX.string(node, attribute), !text.isEmpty { texts.insert(text) }
            }
            if let text = AX.string(node, kAXDescriptionAttribute), !text.isEmpty { descriptions.insert(text) }
            guard depth < 2 else { return }
            for child in AX.children(node).prefix(budget) {
                let role = AX.role(child)
                if role == "AXCell" || role == "AXGroup" || role == "AXStaticText" { collect(child, depth: depth + 1) }
            }
        }
        collect(row, depth: 0)
        return (texts, descriptions)
    }
    let heading = labels(in: parent)
    let isGroupSection = heading.texts.union(heading.descriptions).contains {
        $0 == "Tab Groups" || $0.hasSuffix(" Tab Groups")
    }
    var names: [String] = []
    var index: Int?
    for sibling in rows {
        guard AX.role(sibling) == "AXRow",
              AX.int(sibling, kAXDisclosureLevelAttribute) == 1,
              let owner = AX.element(sibling, kAXDisclosedByRowAttribute), CFEqual(owner, parent) else { return nil }
        let labels = labels(in: sibling)
        let namesFromDescription = Set(labels.descriptions.compactMap { description -> String? in
            let range = NSRange(description.startIndex..., in: description)
            guard let match = pattern?.firstMatch(in: description, range: range),
                  let titleRange = Range(match.range(at: 1), in: description) else { return nil }
            return String(description[titleRange])
        })
        let candidates = namesFromDescription.isEmpty && isGroupSection ? labels.texts : namesFromDescription
        guard candidates.count == 1, let name = candidates.first,
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !names.contains(name) else { return nil }
        if CFEqual(sibling, row) {
            guard index == nil else { return nil }
            index = names.count
        }
        names.append(name)
    }
    // Окно должно всё ещё существовать.
    guard let index, AX.role(window) != nil else { return nil }
    return SafariNamedGroupState(names: names, selectedIndex: index)
}
