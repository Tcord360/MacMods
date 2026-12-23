// The updates listed in Settings › General. Clicking one opens a popup with what's new in it.

import SwiftUI

struct UpdateRow: View {
    static let height: CGFloat = 24
    let item: UpdateItem
    @ObservedObject var updater: AppUpdater

    var body: some View {
        Button { updater.showing = item.id } label: {
            HStack(spacing: 6) {
                Label(item.summary, systemImage: "arrow.down.circle")
                Spacer(minLength: 8)
                Text("What's New").foregroundStyle(.secondary)
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .font(.callout)
            .frame(height: Self.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("See what's new in \(item.title) \(item.toVersion)")
        .popover(isPresented: Binding(get: { updater.showing == item.id },
                                      set: { if !$0, updater.showing == item.id { updater.showing = nil } }),
                 arrowEdge: .bottom) {
            WhatsNewView(item: item, updater: updater)
        }
    }
}

struct WhatsNewView: View {
    let item: UpdateItem
    @ObservedObject var updater: AppUpdater
    @State private var notes: ReleaseNotes?
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("What's new in \(item.title)").font(.headline)
                Text(item.fromVersion.map { "\($0) → \(item.toVersion)" } ?? "\(item.toVersion), not installed yet")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            if let notes {
                if notes.isEmpty {
                    Text("Only small work behind the scenes, nothing you'd notice.").foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            if !notes.sinceInstalled, item.fromVersion != nil {
                                Text("These are the latest changes. You may have some of them already.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            section("New features", "sparkles", notes.features)
                            section("Changes and fixes", "wrench.and.screwdriver", notes.changes)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 340)
                    .fixedSize(horizontal: false, vertical: true)
                }
            } else if let problem {
                Text("Couldn't get the changes. \(problem)")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Try Again") { Task { await load() } }
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Getting the changes…").foregroundStyle(.secondary)
                }
            }
        }
        .padding(16)
        .frame(width: 380, alignment: .leading)
        .task { await load() }
    }

    private func load() async {
        problem = nil
        do {
            notes = try await updater.releaseNotes(for: item)
        } catch {
            problem = error.localizedDescription
        }
    }

    @ViewBuilder private func section(_ title: String, _ symbol: String, _ entries: [ReleaseNotes.Entry]) -> some View {
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Label(title, systemImage: symbol).font(.subheadline.bold())
                ForEach(entries.indices, id: \.self) { i in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("•").foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entries[i].title)
                            if let detail = entries[i].detail {
                                Text(detail).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}
