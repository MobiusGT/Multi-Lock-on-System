#!/usr/bin/env swift
// Checks the layout files that snapshot mode writes next to each PNG.
// Usage: swift tools/check-layout.swift [--unit 4] /tmp/__APP_NAME__-shots/*-layout.json
// --unit sets the grid step for rules 2 and 5. A design kit measured from
// another app keeps that app's numbers: pass its step, or 0.5 to check only
// edges, insets, and overlaps.
//
// Rules, for views marked with .gridArea and .gridProbe (UI/Grid.swift):
//   1. Every view starts on a whole or half point across, so edges stay sharp.
//      (Heights of text have fractions, so y is checked through the gaps in rule 5.)
//   2. A probe starts a multiple of the unit (4 pt) from its area's leading edge.
//   3. A probe stays at least the area's inset from both sides.
//   4. Probes with the same area and edge share one leading edge.
//   5. Stacked probes on one edge are a multiple of the unit apart. Text heights
//      have fractions and SwiftUI rounds positions, so gaps get 0.5 pt of room.
//   6. Probes in one area never overlap.
//   7. Probes whose edge starts with "=" line up across areas, and rules 2 to 6 skip them:
//      "=name" same left and right, "=name<" same left, "=name>" same right,
//      "=name|" same center, "=name_" same bottom.
//   8. The page area fits between the toolbar and the bottom of the window. Only an area
//      marked "scrolls" (the content of a scroll view) may run past the bottom.
//      The page area also stays inside the window's left and right edges.
//   9. No probe in the page starts under the toolbar.
//  10. Sub Compare shows at least 160 pt of its rows.
// Rules 8 and 9 read "contentTop" (where the toolbar ends) from the file. Sheets and
// Settings have none, so 8 and 9 skip them. A main window file without it still fails
// rule 8 when the page is taller than the window.
// Prints PASS or FAIL per file and exits with 1 on any failure.

import Foundation

struct Probe: Decodable {
    var kind: String
    var name: String
    var area: String
    var edge: String?
    var inset: Double
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    var scrolls: Bool?
    var maxX: Double { x + width }
    var maxY: Double { y + height }
}

struct LayoutFile: Decodable {
    var window: [String: Double]?
    var probes: [Probe]
}

let tolerance = 0.26
let gapTolerance = 0.51
let pixelTolerance = 0.05
let minimumVisibleRows = 160.0

func onGrid(_ value: Double, step: Double, within: Double = tolerance) -> Bool {
    let rest = value.truncatingRemainder(dividingBy: step)
    return abs(rest) < within || abs(abs(rest) - step) < within
}

func fmt(_ value: Double) -> String { String(format: "%g", value) }

var paths = Array(CommandLine.arguments.dropFirst())
var unit = 4.0
if let index = paths.firstIndex(of: "--unit"), index + 1 < paths.count, let value = Double(paths[index + 1]) {
    unit = value
    paths.removeSubrange(index...(index + 1))
}

var failedFiles = 0
for path in paths {
    guard let data = FileManager.default.contents(atPath: path),
          let file = try? JSONDecoder().decode(LayoutFile.self, from: data) else {
        print("FAIL \(path): cannot read")
        failedFiles += 1
        continue
    }
    var problems: [String] = []
    let areas = Dictionary(file.probes.filter { $0.kind == "area" }.map { ($0.area, $0) },
                           uniquingKeysWith: { first, _ in first })
    let probes = file.probes.filter { $0.kind == "probe" && !($0.edge ?? "").hasPrefix("=") }
    let shared = Dictionary(grouping: file.probes.filter { ($0.edge ?? "").hasPrefix("=") }) { $0.edge! }
    let name = (path as NSString).lastPathComponent
    if name.hasPrefix("settings-") {
        if let form = probes.first(where: { $0.area == "settings" && $0.name == "settings-form" }),
           let width = file.window?["width"], let height = file.window?["height"] {
            if form.width <= 0 || form.height <= 0 || form.width > width + tolerance || form.height > height + tolerance {
                problems.append("Settings form does not fit the captured window")
            }
        } else {
            problems.append("missing Settings window or form probe")
        }
    }

    let isSheet = name.hasPrefix("batch-folder-import-")
    if let page = areas["page"], !name.hasPrefix("settings-"), !isSheet {
        guard let windowHeight = file.window?["height"] else {
            print("FAIL \(name)\n  - missing window height")
            failedFiles += 1
            continue
        }
        if page.scrolls != true, page.maxY > windowHeight + gapTolerance {
            problems.append("page ends at \(fmt(page.maxY)), \(fmt(page.maxY - windowHeight)) pt below the \(fmt(windowHeight)) pt window")
        }
        if let windowWidth = file.window?["width"], page.x < -gapTolerance || page.maxX > windowWidth + gapTolerance {
            problems.append("page spans \(fmt(page.x)) to \(fmt(page.maxX)), wider than the \(fmt(windowWidth)) pt window")
        }
        if let contentTop = file.window?["contentTop"] {
            if page.y < contentTop - gapTolerance {
                problems.append("page starts at \(fmt(page.y)), under the toolbar that ends at \(fmt(contentTop))")
            }
            for probe in probes where probe.area == "page" && probe.height > 0 && probe.y < contentTop - gapTolerance {
                problems.append("\(probe.name) starts at \(fmt(probe.y)), under the toolbar that ends at \(fmt(contentTop))")
            }
        }
        if name.hasPrefix("sub-compare-") {
            if let rows = probes.first(where: { $0.name == "sub-compare-rows" }) {
                let visible = min(rows.maxY, page.maxY, windowHeight) - max(rows.y, page.y)
                if visible < min(minimumVisibleRows, rows.height) - tolerance {
                    problems.append("sub-compare-rows shows \(fmt(max(0, visible))) pt, less than \(fmt(minimumVisibleRows)) pt")
                }
            } else {
                problems.append("missing sub-compare-rows probe")
            }
        }
    }

    for (edge, group) in shared.sorted(by: { $0.key < $1.key }) where group.count > 1 {
        func differ(_ what: String, _ value: (Probe) -> Double) {
            let low = group.map(value).min()!, high = group.map(value).max()!
            if high - low > tolerance {
                let list = group.map { "\($0.name) \(fmt(value($0)))" }.joined(separator: ", ")
                problems.append("\(edge) has different \(what): \(list)")
            }
        }
        switch edge.last {
        case "<": differ("left edges") { $0.x }
        case ">": differ("right edges") { $0.maxX }
        case "|": differ("centers") { $0.x + $0.width / 2 }
        case "_": differ("bottoms") { $0.maxY }
        default:
            differ("left edges") { $0.x }
            differ("right edges") { $0.maxX }
        }
    }

    for probe in file.probes where probe.width > 0 {
        if !onGrid(probe.x, step: 0.5, within: pixelTolerance) {
            problems.append("\(probe.name): x \(fmt(probe.x)) is between pixels")
        }
    }

    for probe in probes {
        guard let area = areas[probe.area] else {
            problems.append("\(probe.name): area \"\(probe.area)\" has no .gridArea")
            continue
        }
        let lead = probe.x - area.x
        if !onGrid(lead, step: unit) {
            problems.append("\(probe.name): starts \(fmt(lead)) pt into \(area.name), not a multiple of \(fmt(unit))")
        }
        if lead < area.inset - tolerance {
            problems.append("\(probe.name): starts \(fmt(lead)) pt into \(area.name), inside its \(fmt(area.inset)) pt inset")
        }
        let trail = area.maxX - probe.maxX
        if trail < area.inset - tolerance {
            problems.append("\(probe.name): ends \(fmt(trail)) pt from the right of \(area.name), inside its \(fmt(area.inset)) pt inset")
        }
    }

    let edges = Dictionary(grouping: probes.filter { $0.edge != nil }) { "\($0.area)/\($0.edge!)" }
    for (key, group) in edges.sorted(by: { $0.key < $1.key }) {
        let xs = Set(group.map { ($0.x * 2).rounded() / 2 })
        if xs.count > 1 {
            let list = group.map { "\($0.name) \(fmt($0.x))" }.joined(separator: ", ")
            problems.append("edge \(key) has \(xs.count) leading edges: \(list)")
        }
        let stacked = group.sorted { $0.y < $1.y }
        for (above, below) in zip(stacked, stacked.dropFirst()) where below.y >= above.maxY - tolerance {
            let gap = below.y - above.maxY
            if !onGrid(gap, step: unit, within: min(gapTolerance, unit / 2 - 0.01)) {
                problems.append("\(above.name) to \(below.name): gap \(fmt(gap)) pt, not a multiple of \(fmt(unit))")
            }
        }
    }

    for (area, group) in Dictionary(grouping: probes, by: \.area) {
        for (index, first) in group.enumerated() {
            for second in group.dropFirst(index + 1) {
                let overlapX = min(first.maxX, second.maxX) - max(first.x, second.x)
                let overlapY = min(first.maxY, second.maxY) - max(first.y, second.y)
                if overlapX > tolerance && overlapY > tolerance {
                    problems.append("\(first.name) and \(second.name) overlap in \(area)")
                }
            }
        }
    }

    if problems.isEmpty {
        print("PASS \(name): \(probes.count) probes in \(areas.count) areas, \(shared.values.joined().count) lined up across areas")
    } else {
        failedFiles += 1
        print("FAIL \(name)")
        for problem in problems { print("  - \(problem)") }
    }
}

exit(failedFiles == 0 ? 0 : 1)
