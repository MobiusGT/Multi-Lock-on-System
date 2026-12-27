import MultiLockOnSystemKit
import SwiftUI

/// Keep the snapshot read below the window and every page, including Theater QC.
struct ActivityBar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    @State private var showsQueue = false

    var body: some View {
        let items = model.activityCenter.items
        HStack(spacing: Space.md) {
            if let first = items.first {
                row(first)
                if first.failure == nil, let failed = items.first(where: { $0.failure != nil }), let error = failed.failure {
                    Divider().padding(.vertical, Space.sm)
                    Text(failed.summary)
                        .lineLimit(1)
                        .foregroundStyle(Surface.danger)
                        .frame(maxWidth: LayoutMetric.sidebarMin)
                        .help(failed.title)
                    FailureDetails(title: failed.title, message: error)
                }
                if items.count > 1 {
                    let failures = items.count { $0.failure != nil }
                    Button {
                        showsQueue.toggle()
                    } label: {
                        Label("\(items.count)", systemImage: failures > 0 ? "exclamationmark.triangle.fill" : "list.bullet")
                            .monospacedDigit()
                            .foregroundStyle(failures > 0 ? Surface.danger : .secondary)
                    }
                    .buttonBorderShape(.capsule)
                    .help("Show all jobs (\(failures) failed)")
                    .accessibilityLabel("\(items.count) jobs, \(failures) failed")
                    .popover(isPresented: $showsQueue, arrowEdge: .top) {
                        ScrollView {
                            LazyVStack(spacing: Space.md) {
                                ForEach(items) { item in row(item) }
                            }
                            .padding(Space.lg)
                        }
                        .frame(width: LayoutMetric.sheetWide, height: min(CGFloat(items.count) * 48 + Space.lg, LayoutMetric.sheetCompact))
                    }
                }
            } else {
                Text("Ready").foregroundStyle(.secondary)
                Spacer()
            }
        }
        .font(.callout)
        .controlSize(.small)
        .padding(.horizontal, Space.margin)
        .frame(height: LayoutMetric.activityBarHeight)
        .gridProbe("activity-bar", area: "window", edge: nil)
        .frame(maxWidth: .infinity)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .onChange(of: items.count) { if items.count < 2 { showsQueue = false } }
    }

    private func row(_ item: ActivityCenter.Item) -> some View {
        HStack(spacing: Space.sm) {
            Button {
                showsQueue = false
                if let tab = item.settings {
                    model.settingsTab = tab
                    openSettings()
                } else {
                    model.showActivity(item)
                }
            } label: {
                HStack(spacing: Space.sm) {
                    Text(item.title).fontWeight(.medium).truncationMode(.middle).layoutPriority(1)
                    Text(item.summary)
                        .foregroundStyle(item.failure == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(Surface.danger))
                        .layoutPriority(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
            }
            .buttonStyle(.plain)
            .help("\(item.title) — \(item.summary)")
            if let failure = item.failure {
                FailureDetails(title: item.title, message: failure)
                Button("Dismiss") { model.activityCenter.dismiss(item.id) }
            } else {
                if item.waiting == nil {
                    ProgressView(value: item.fraction)
                        .progressViewStyle(.linear)
                        .frame(width: Space.section * 3)
                        .accessibilityLabel(item.name)
                    if let value = item.fraction {
                        Text("\(Int(value * 100))%").monospacedDigit()
                        Text(EWMAETAEstimator.formatETA(item.eta)).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                Button("Stop") { model.activityCenter.stop(item.id) }
                    .help("Stop \(item.title)")
            }
        }
        .controlSize(.small)
        .lineLimit(1)
    }
}

private struct FailureDetails: View {
    let title: String
    let message: String
    @State private var isPresented = false

    var body: some View {
        Button("Details") { isPresented.toggle() }
            .popover(isPresented: $isPresented) {
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.sm) {
                        Text(title).font(.headline)
                        Text(message).textSelection(.enabled)
                    }
                    .lineLimit(nil)
                    .padding(Space.lg)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(width: LayoutMetric.sheetRegular, height: LayoutMetric.sheetSeriesContentHeight)
            }
    }
}
