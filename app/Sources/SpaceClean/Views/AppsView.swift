import AppKit
import SwiftUI

/// One row of `sc uninstall --list` (JSON when piped).
struct InstalledApp: Decodable, Hashable {
    let name: String
    let bundleID: String
    let source: String
    let uninstallName: String
    let path: String
    let size: String

    enum CodingKeys: String, CodingKey {
        case name, source, path, size
        case bundleID = "bundle_id"
        case uninstallName = "uninstall_name"
    }
}

/// An installed app plus what the app reads from the bundle and Spotlight.
struct AppRecord: Identifiable {
    let app: InstalledApp
    let version: String?
    let lastUsed: Date?
    let bytes: Int64

    var id: String { app.path }
}

@Observable
final class AppsModel {
    enum Sort: String, CaseIterable {
        case name = "Nome", size = "Tamanho", lastUsed = "Último uso"
    }

    enum Tab: String, CaseIterable {
        case uninstall = "Desinstalar", update = "Atualizar", leftovers = "Resíduos"
    }

    var tab: Tab = switch ProcessInfo.processInfo.environment["SPACECLEAN_APPS_TAB"] {
    case "update": .update
    case "leftovers": .leftovers
    default: .uninstall
    }
    let updates = UpdatesModel()
    let leftovers = LeftoversModel()

    private(set) var records: [AppRecord] = []
    private(set) var running: Set<String> = []
    private(set) var loading = false
    private(set) var loaded = false
    var errorText: String?
    var selection = Set<String>()
    var search = ""
    var sort: Sort = .size
    var ascending = false

    var visible: [AppRecord] {
        let filtered = search.isEmpty
            ? records
            : records.filter { $0.app.name.localizedCaseInsensitiveContains(search) }
        let sorted: [AppRecord] = switch sort {
        case .name:
            filtered.sorted { $0.app.name.localizedStandardCompare($1.app.name) == .orderedAscending }
        case .size:
            filtered.sorted { $0.bytes < $1.bytes }
        case .lastUsed:
            filtered.sorted { ($0.lastUsed ?? .distantPast) < ($1.lastUsed ?? .distantPast) }
        }
        return ascending ? sorted : sorted.reversed()
    }

    var totalBytes: Int64 { records.reduce(0) { $0 + $1.bytes } }
    var selected: [AppRecord] { records.filter { selection.contains($0.id) } }

    func toggleSort(_ value: Sort) {
        if sort == value {
            ascending.toggle()
        } else {
            sort = value
            ascending = value == .name
        }
    }

    @MainActor
    func load(engine: SCEngine) async {
        loading = true
        errorText = nil
        defer { loading = false; loaded = true }
        do {
            let apps = try await engine.json([InstalledApp].self, ["uninstall", "--list"])
            records = await Task.detached(priority: .userInitiated) {
                apps.map { app in
                    let url = URL(fileURLWithPath: app.path)
                    let info = Bundle(url: url)?.infoDictionary
                    let version = info?["CFBundleShortVersionString"] as? String
                    let lastUsed = NSMetadataItem(url: url)?.value(forAttribute: "kMDItemLastUsedDate") as? Date
                    return AppRecord(app: app, version: version, lastUsed: lastUsed, bytes: ByteParse.lastSize(in: app.size) ?? 0)
                }
            }.value
            running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
            selection.formIntersection(records.map(\.id))
        } catch {
            errorText = error.localizedDescription
        }
    }
}

struct AppsView: View {
    @Bindable var model: AppsModel
    @Environment(SCEngine.self) private var engine
    @State private var uninstall = UninstallRunModel()
    @State private var pendingUninstall: [InstalledApp] = []
    /// Remove each app's data along with it (`--with-data`). On by default:
    /// an uninstall should leave nothing behind.
    @AppStorage("uninstallWithData") private var uninstallWithData = true
    @State private var authorizing = false

    var body: some View {
        switch model.tab {
        case .uninstall: uninstallBody
        case .update: UpdatesView(model: model.updates, tabPicker: AnyView(tabPicker))
        case .leftovers: LeftoversView(model: model.leftovers, tabPicker: AnyView(tabPicker))
        }
    }

    /// The two sub-tabs of Apps: remove apps, or bring them up to date.
    private var tabPicker: some View {
        HStack(spacing: 2) {
            ForEach(AppsModel.Tab.allCases, id: \.self) { tab in
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { model.tab = tab }
                } label: {
                    HStack(spacing: 5) {
                        Text(tab.rawValue)
                        if tab == .leftovers, !AppWatcher.shared.pending.isEmpty {
                            Circle().fill(Color(hex: 0xF5C26B)).frame(width: 6, height: 6)
                        }
                        if tab == .update, model.updates.phase == .ready, !model.updates.updates.isEmpty {
                            Text("\(model.updates.updates.count)")
                                .font(.system(size: 10, weight: .bold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Theme.accent.opacity(0.35), in: Capsule())
                        }
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background {
                        if model.tab == tab {
                            Capsule().fill(.white.opacity(0.18)).overlay(Capsule().strokeBorder(.white.opacity(0.12)))
                        }
                    }
                    .foregroundStyle(model.tab == tab ? .white : .white.opacity(0.68))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .glassSurface(Capsule())
    }

    private var uninstallBody: some View {
        VStack(spacing: 0) {
            toolbar
                .padding(.horizontal, 28)
                .padding(.top, 8)
                .padding(.bottom, 10)

            if model.loading && model.records.isEmpty {
                ProgressView("Lendo os apps instalados...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = model.errorText, model.records.isEmpty {
                FailureView(message: error) { Task { await model.load(engine: engine) } }
            } else {
                list
            }
        }
        .overlay(alignment: .bottom) {
            if !model.selection.isEmpty { selectionBar.transition(.move(edge: .bottom).combined(with: .opacity)) }
        }
        .animation(.spring(duration: 0.3), value: model.selection.isEmpty)
        .task {
            if !model.loaded { await model.load(engine: engine) }
        }
        .sheet(isPresented: Binding(get: { uninstall.isActive }, set: { if !$0 { uninstall.close() } })) {
            UninstallSheet(run: uninstall) {
                model.selection.removeAll()
                Task { await model.load(engine: engine) }
            }
            .interactiveDismissDisabled()
        }
        .sheet(isPresented: $authorizing) {
            AdminAuthSheet { uninstall.start(engine: engine, apps: pendingUninstall, withData: uninstallWithData) }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 6) {
            tabPicker
            Button {
                Task { await model.load(engine: engine) }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .rotationEffect(.degrees(model.loading ? 360 : 0))
                    .animation(model.loading ? .linear(duration: 1).repeatForever(autoreverses: false) : .default, value: model.loading)
            }
            .buttonStyle(GlassIconButtonStyle(size: 34))
            .help("Atualizar a lista")

            Spacer()

            HStack(spacing: 2) {
            ForEach(AppsModel.Sort.allCases, id: \.self) { sort in
                Button {
                    model.toggleSort(sort)
                } label: {
                    HStack(spacing: 3) {
                        Text(sort.rawValue)
                        if model.sort == sort {
                            Image(systemName: model.ascending ? "arrow.up" : "arrow.down")
                                .font(.system(size: 9, weight: .bold))
                        }
                    }
                }
                .buttonStyle(ChipButtonStyle(active: model.sort == sort))
            }
            }
            .padding(4)
            .environment(\.insideGlassPanel, true)
            .glassSurface(Capsule())

            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.5))
                TextField("Buscar", text: $model.search)
                    .textFieldStyle(.plain)
                    .frame(width: 130)
            }
            .font(.system(size: 12))
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .glassSurface(Capsule(), interactive: true)
            .padding(.leading, 6)
        }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                HStack {
                    Text("Apps instalados").font(.system(size: 12, weight: .semibold))
                    Text("\(model.records.count)").font(.system(size: 12)).foregroundStyle(.white.opacity(0.5))
                    Spacer()
                    Text(ByteFormat.string(model.totalBytes))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.7))
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 6)

                ForEach(model.visible) { record in
                    AppRow(
                        record: record,
                        running: model.running.contains(record.app.bundleID),
                        selected: model.selection.contains(record.id)
                    ) {
                        if model.selection.contains(record.id) {
                            model.selection.remove(record.id)
                        } else {
                            model.selection.insert(record.id)
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, model.selection.isEmpty ? 16 : 90)
        }
    }

    /// The CLI may need sudo, and on the app's terminal its password prompt
    /// would be invisible, so the app asks first when sudo has no session.
    private func startUninstall(_ apps: [InstalledApp]) {
        pendingUninstall = apps
        Task {
            let ready = await Task.detached { AdminAuthSheet.sudoReady() }.value
            if ready {
                uninstall.start(engine: engine, apps: apps, withData: uninstallWithData)
            } else {
                authorizing = true
            }
        }
    }

    private var selectionBar: some View {
        let chosen = model.selected
        let bytes = chosen.reduce(Int64(0)) { $0 + $1.bytes }
        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(chosen.count == 1 ? "1 app selecionado" : "\(chosen.count) apps selecionados")
                    .font(.system(size: 14, weight: .semibold))
                Text("\(ByteFormat.string(bytes)) mais os arquivos que eles deixam")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.6))
            }
            Spacer()
            Toggle("Remoção completa", isOn: $uninstallWithData)
                .toggleStyle(.switch)
                .controlSize(.small)
                .font(.system(size: 12, weight: .medium))
                .help("Remove também os dados, preferências e caches dos apps, sem deixar resíduos. Desligado, só o app e os arquivos temporários saem.")
            Button("Limpar seleção") { model.selection.removeAll() }
                .buttonStyle(ChipButtonStyle())
            Button {
                startUninstall(chosen.map(\.app))
            } label: {
                Label("Desinstalar", systemImage: "trash")
            }
            .buttonStyle(PillButtonStyle(tint: Color(hex: 0xFF8A8A)))
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .glassSurface(RoundedRectangle(cornerRadius: GlassRadius.card, style: .continuous))
        .padding(.horizontal, 28)
        .padding(.bottom, 18)
    }
}

private struct AppRow: View {
    let record: AppRecord
    let running: Bool
    let selected: Bool
    let toggle: () -> Void
    @State private var hovering = false

    private static let relative: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "pt_BR")
        formatter.unitsStyle = .full
        return formatter
    }()

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 14) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: record.app.path))
                    .resizable()
                    .frame(width: 38, height: 38)
                VStack(alignment: .leading, spacing: 3) {
                    Text(record.app.name).font(.system(size: 14, weight: .semibold))
                    HStack(spacing: 0) {
                        Text(meta)
                        if running {
                            Text(" · ").foregroundStyle(.white.opacity(0.4))
                            Text("aberto agora").foregroundStyle(Color(hex: 0x5FD38D))
                        }
                    }
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.55))
                }
                Spacer()
                Image(systemName: selected ? "checkmark.square.fill" : "square")
                    .font(.system(size: 18))
                    .foregroundStyle(selected ? Theme.accent : .white.opacity(0.35))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: GlassRadius.row, style: .continuous)
                    .fill(.white.opacity(selected ? 0.10 : (hovering ? 0.05 : 0)))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Mostrar no Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: record.app.path)])
            }
        }
    }

    private var meta: String {
        var parts: [String] = []
        if let version = record.version, !version.isEmpty { parts.append(version) }
        parts.append(ByteFormat.string(record.bytes))
        if let date = record.lastUsed, !running {
            parts.append("aberto " + Self.relative.localizedString(for: date, relativeTo: .now))
        }
        if record.app.source != "App" { parts.append(record.app.source) }
        return parts.joined(separator: " · ")
    }
}
