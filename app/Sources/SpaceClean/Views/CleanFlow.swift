import SwiftUI

/// The `sc clean` sections as the app shows them: a key the CLI understands in
/// SPACECLEAN_CLEAN_SKIP, a friendly title and what the category holds.
enum CleanCategory {
    static let trashSection = "Lixo"

    /// Every key `sc clean` accepts in SPACECLEAN_CLEAN_SKIP.
    static let allKeys = [
        "system", "user", "app_caches", "browsers", "cloud_office", "developer",
        "apps_utilities", "virtualization", "app_support", "leftovers",
        "apple_silicon", "device_backups", "time_machine", "trash",
    ]

    /// Section titles as the CLI prints them (pt-BR and English) to keys.
    private static let sectionKeys: [String: String] = [
        "System": "system", "Sistema": "system",
        "Essenciais do usuário": "user", "User essentials": "user",
        "Caches de apps": "app_caches", "App caches": "app_caches",
        "Browsers": "browsers", "Navegadores": "browsers",
        "Nuvem e Office": "cloud_office", "Cloud & Office": "cloud_office",
        "Ferramentas de desenvolvimento": "developer", "Developer tools": "developer",
        "Apps e utilitários": "apps_utilities", "Apps & utilities": "apps_utilities",
        "Virtualization": "virtualization", "Virtualização": "virtualization",
        "Application Support": "app_support",
        "Restos de apps": "leftovers", "App leftovers": "leftovers",
        "Atualizações do Apple Silicon": "apple_silicon", "Apple Silicon updates": "apple_silicon",
        "Backups e firmware de dispositivos": "device_backups", "Device backups & firmware": "device_backups",
        "Time Machine": "time_machine",
        trashSection: "trash",
    ]

    static func key(forSection name: String) -> String? { sectionKeys[name] }

    static func title(for key: String?, section: String) -> String {
        switch key {
        case "system": "Dados do sistema"
        case "user": "Caches e logs da sua conta"
        case "browsers": "Navegadores"
        case "virtualization": "Virtualização"
        default: section
        }
    }

    static func detail(for key: String?) -> String {
        switch key {
        case "system": "Caches e logs do sistema, lidos com a permissão de administrador."
        case "user": "Caches de apps e logs antigos da sua conta. Sessões e histórico são mantidos."
        case "app_caches": "Caches que os apps recriam sozinhos quando precisam."
        case "browsers": "Caches de navegação. Histórico, senhas, abas e extensões são mantidos."
        case "cloud_office": "Caches do iCloud, OneDrive, Office e similares. Seus arquivos são mantidos."
        case "developer": "Caches do Xcode, SwiftPM, Node.js e outras ferramentas. A próxima compilação demora um pouco mais."
        case "apps_utilities": "Caches de apps e utilitários instalados."
        case "virtualization": "Caches de Docker, Parallels e outras máquinas virtuais. As máquinas são mantidas."
        case "app_support": "Logs e caches guardados em Application Support."
        case "leftovers": "Arquivos de apps que já foram removidos do Mac."
        case "apple_silicon": "Atualizações já instaladas que ficaram baixadas."
        case "device_backups": "Firmwares antigos de iPhone e iPad."
        case "time_machine": "Backups do Time Machine que não terminaram."
        case "trash": "Tudo o que está no Lixo. Não pode ser recuperado depois de esvaziado."
        default: "Só mostra o espaço ocupado; o Space-Clean não apaga isso. Revise no Finder ou no app correspondente."
        }
    }
}

// MARK: - Real run

/// Runs `sc clean` without a terminal, skipping the categories left unticked,
/// and follows its output. Sudo comes from the session the user already
/// authenticated; without one the CLI skips the system caches on its own.
@MainActor
@Observable
final class CleanRunModel {
    enum Phase: Equatable { case idle, running, finished, failed(String) }

    private(set) var phase: Phase = .idle
    private(set) var section: String?
    private(set) var lastItem: String?
    private(set) var itemsDone = 0
    private(set) var removedBytes: Int64?
    private(set) var freeBefore: Int64?
    private(set) var freeAfter: Int64?
    private var task: Task<Void, Never>?

    var freedOnDisk: Int64? {
        guard let freeBefore, let freeAfter else { return nil }
        return max(freeAfter - freeBefore, 0)
    }

    func start(engine: SCEngine, skip: [String]) {
        let env = skip.isEmpty ? [:] : ["SPACECLEAN_CLEAN_SKIP": skip.joined(separator: ",")]
        start(engine: engine, arguments: ["clean"], environment: env)
    }

    /// Any command that runs on its own once started (`clean`, `optimize`).
    func start(engine: SCEngine, arguments: [String], environment env: [String: String] = [:]) {
        phase = .running
        section = nil
        lastItem = nil
        itemsDone = 0
        removedBytes = nil
        freeBefore = DiskSpace.free()
        freeAfter = nil
        task = Task {
            do {
                for try await line in engine.stream(arguments, environment: env) {
                    consume(line)
                }
                freeAfter = DiskSpace.free()
                phase = .finished
            } catch {
                freeAfter = DiskSpace.free()
                phase = Task.isCancelled ? .finished : .failed(error.localizedDescription)
            }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
    }

    func reset() {
        cancel()
        phase = .idle
    }

    private func consume(_ raw: String) {
        let line = raw.trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("➤") {
            section = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
            return
        }
        if line.hasPrefix("Removed:") || line.hasPrefix("Removido:") {
            let head = line.components(separatedBy: " · ").first ?? line
            removedBytes = ByteParse.lastSize(in: head)
            return
        }
        if line.hasPrefix("✓") {
            itemsDone += 1
            lastItem = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
                .components(separatedBy: " · ").first
        }
    }
}

enum DiskSpace {
    /// Free space on the startup disk as Finder counts it (purgeable included).
    static func free() -> Int64? {
        let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }
}

// MARK: - Screens

/// The preview as a list of categories to tick, like a checkout before the run.
struct CleanReviewView: View {
    @Bindable var model: ScanModel
    let onClean: () -> Void
    @Environment(SCEngine.self) private var engine
    @State private var expanded: Set<UUID> = []
    @State private var confirming = false
    @State private var authorizing = false

    private var cleanable: [ScanSection] { model.filledSections.filter { $0.key != nil } }
    private var reviewOnly: [ScanItem] { model.filledSections.filter { $0.key == nil }.flatMap(\.items) }
    private var selectedBytes: Int64 {
        cleanable.filter { model.selected.contains($0.key!) }.reduce(0) { $0 + $1.bytes }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            ScrollView {
                VStack(spacing: 8) {
                    if model.needsAdmin {
                        AdminBanner { authorizing = true }
                    }
                    ForEach(cleanable) { section in
                        row(section)
                    }
                    if !reviewOnly.isEmpty {
                        reviewRow
                    }
                }
                .padding(.vertical, 4)
            }
            .scrollIndicators(.never)
            footer
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 20)
        .confirmationDialog(
            "Apagar \(ByteFormat.string(selectedBytes)) permanentemente?",
            isPresented: $confirming
        ) {
            Button("Apagar", role: .destructive, action: onClean)
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Os itens das \(model.selected.count) categorias marcadas serão apagados. Caches são recriados pelos apps quando precisarem.")
        }
        .sheet(isPresented: $authorizing) {
            AdminAuthSheet { model.start(engine: engine, command: "clean") }
        }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Pronto para limpar")
                    .font(.system(size: 24, weight: .bold))
                Text(subtitle)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.white.opacity(0.6))
            }
            Spacer()
            HStack(spacing: 6) {
                iconButton("arrow.clockwise", help: "Analisar de novo") { model.start(engine: engine, command: "clean") }
                iconButton("xmark", help: "Fechar") { model.reset() }
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 14)
    }

    private var subtitle: String {
        var text = "\(ByteFormat.string(selectedBytes)) selecionados para limpeza"
        if let free = DiskSpace.free() {
            text += " · \(ByteFormat.string(free + selectedBytes)) livres depois"
        }
        return text
    }

    private func iconButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 30, height: 30)
                .background(.white.opacity(0.08), in: Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func row(_ section: ScanSection) -> some View {
        let key = section.key!
        let isOn = model.selected.contains(key)
        let isOpen = expanded.contains(section.id)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Button {
                    if isOn { model.selected.remove(key) } else { model.selected.insert(key) }
                } label: {
                    Image(systemName: isOn ? "checkmark.square.fill" : "square")
                        .font(.system(size: 17))
                        .foregroundStyle(isOn ? Color(hex: 0x5B9BFF) : .white.opacity(0.45))
                }
                .buttonStyle(.plain)
                VStack(alignment: .leading, spacing: 3) {
                    Text(CleanCategory.title(for: key, section: section.name))
                        .font(.system(size: 13.5, weight: .semibold))
                    Text(CleanCategory.detail(for: key))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
                Spacer(minLength: 12)
                Text(ByteFormat.string(section.bytes))
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(isOn ? Color(hex: 0x7FB2FF) : .white.opacity(0.4))
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.5))
                    .rotationEffect(.degrees(isOpen ? 180 : 0))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
            .onTapGesture { toggleExpanded(section.id) }
            if isOpen { itemList(section.items) }
        }
        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
        .opacity(isOn ? 1 : 0.75)
    }

    private var reviewRow: some View {
        let id = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let isOpen = expanded.contains(id)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: "eye")
                    .font(.system(size: 14))
                    .foregroundStyle(.white.opacity(0.45))
                    .frame(width: 17)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Revisar por conta própria").font(.system(size: 13.5, weight: .semibold))
                    Text(CleanCategory.detail(for: nil))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
                Spacer(minLength: 12)
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.5))
                    .rotationEffect(.degrees(isOpen ? 180 : 0))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
            .onTapGesture { toggleExpanded(id) }
            if isOpen { itemList(reviewOnly) }
        }
        .background(.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 12))
    }

    private func itemList(_ items: [ScanItem]) -> some View {
        VStack(spacing: 0) {
            ForEach(items) { item in
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.label).font(.system(size: 12))
                        if !item.detail.isEmpty {
                            Text(item.detail).font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.45))
                        }
                    }
                    Spacer()
                    if let bytes = item.bytes {
                        Text(ByteFormat.string(bytes))
                            .font(.system(size: 11.5, design: .rounded))
                            .foregroundStyle(.white.opacity(0.6))
                    }
                }
                .padding(.vertical, 5)
            }
        }
        .padding(.leading, 47)
        .padding(.trailing, 44)
        .padding(.bottom, 10)
    }

    private func toggleExpanded(_ id: UUID) {
        withAnimation(.easeInOut(duration: 0.2)) {
            if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) }
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Text("\(model.selected.count) de \(cleanable.count) categorias")
                .font(.system(size: 12, weight: .semibold))
            Button("Todas") { model.selected = Set(cleanable.compactMap(\.key)) }
                .buttonStyle(.link)
            Button("Nenhuma") { model.selected = [] }
                .buttonStyle(.link)
            Spacer()
            Button("Apagar \(ByteFormat.string(selectedBytes)) permanentemente") { confirming = true }
                .buttonStyle(PillButtonStyle())
                .disabled(model.selected.isEmpty)
                .opacity(model.selected.isEmpty ? 0.5 : 1)
                .keyboardShortcut(.defaultAction)
        }
        .font(.system(size: 12))
        .padding(.top, 14)
    }
}

/// Shown when the preview left the system caches out: asks for the password
/// here, in the app, instead of in Terminal.
private struct AdminBanner: View {
    let authorize: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.fill").foregroundStyle(Color(hex: 0xF5C26B))
            VStack(alignment: .leading, spacing: 2) {
                Text("Os caches do sistema ficaram de fora")
                    .font(.system(size: 12.5, weight: .semibold))
                Text("Eles só podem ser lidos com a permissão de administrador. Autorize uma vez e o Space-Clean analisa de novo.")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.6))
            }
            Spacer()
            Button("Autorizar", action: authorize)
                .buttonStyle(ChipButtonStyle(active: true))
        }
        .padding(12)
        .background(Color(hex: 0xF5C26B).opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color(hex: 0xF5C26B).opacity(0.25)))
    }
}

/// Asks for the administrator password and hands it to `sudo -S -v`, which
/// opens the sudo session the CLI then reuses. The password goes only to sudo,
/// through a pipe, and is not kept.
struct AdminAuthSheet: View {
    let onSuccess: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var working = false
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                LogoView(size: 36, shadow: false)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Permissão de administrador").font(.headline)
                    Text("Para ler e limpar os caches do sistema.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            SecureField("Senha do Mac", text: $password)
                .textFieldStyle(.roundedBorder)
                .onSubmit(authenticate)
            if failed {
                Text("Senha incorreta. Tente de novo.").font(.caption).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Cancelar") { dismiss() }
                Button("Autorizar", action: authenticate)
                    .keyboardShortcut(.defaultAction)
                    .disabled(password.isEmpty || working)
            }
        }
        .padding(20)
        .frame(width: 360)
    }

    private func authenticate() {
        guard !password.isEmpty else { return }
        working = true
        failed = false
        let secret = password
        Task.detached {
            let ok = Self.sudoValidate(secret)
            await MainActor.run {
                working = false
                password = ""
                if ok {
                    dismiss()
                    onSuccess()
                } else {
                    failed = true
                }
            }
        }
    }

    /// True when sudo already has a session (no password needed now).
    nonisolated static func sudoReady() -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        process.arguments = ["-n", "true"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    nonisolated static func sudoValidate(_ secret: String) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        process.arguments = ["-S", "-v", "-p", ""]
        let input = Pipe()
        process.standardInput = input
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            input.fileHandleForWriting.write(Data((secret + "\n").utf8))
            try? input.fileHandleForWriting.close()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }
}

/// The run in progress: the planet turns and the current step shows below.
struct CleanRunningView: View {
    let run: CleanRunModel
    var planet: PlanetStyle = .ocean
    var ring = true
    var verb = "Limpando"

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            ZStack {
                PlanetView(style: planet, size: ring ? 380 : 280, ring: ring)
                OrbitingMoon(radius: ring ? 170 : 150)
            }
            .frame(height: 300)
            Text(verb + (run.section.map { " · \($0)" } ?? "..."))
                .font(.system(size: 24, weight: .bold))
                .padding(.top, 10)
                .contentTransition(.opacity)
            Text(run.lastItem ?? "Preparando...")
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.6))
                .lineLimit(1)
                .padding(.top, 6)
            Text("\(run.itemsDone) etapas concluídas")
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.4))
                .padding(.top, 4)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeInOut, value: run.section)
    }
}

/// After the run: how much went, measured by the CLI and on the disk.
struct CleanFinishedView: View {
    let run: CleanRunModel
    let done: () -> Void

    var body: some View {
        let removed = run.removedBytes ?? run.freedOnDisk ?? 0
        Hero(planet: .ocean, ring: true,
             title: removed > 0 ? "\(ByteFormat.string(removed)) liberados" : "Limpeza concluída",
             message: message) {
            Button("Concluir", action: done)
                .buttonStyle(PillButtonStyle())
                .keyboardShortcut(.defaultAction)
        }
    }

    private var message: String {
        var parts: [String] = []
        if run.itemsDone > 0 { parts.append("\(run.itemsDone) etapas concluídas.") }
        if let free = DiskSpace.free() { parts.append("Agora há \(ByteFormat.string(free)) livres no disco.") }
        return parts.joined(separator: " ")
    }
}
