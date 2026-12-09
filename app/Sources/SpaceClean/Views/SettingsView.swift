import SwiftUI

/// Ajustes do Space Clean (⌘,): what the app does on its own while it is open.
struct SettingsView: View {
    @AppStorage(Prefs.watchApps) private var watchApps = true
    @AppStorage(Prefs.lowDiskAlert) private var lowDiskAlert = true
    @AppStorage(Prefs.lowDiskGB) private var lowDiskGB = 15
    @AppStorage(Prefs.schedule) private var schedule = CleanSchedule.Frequency.off.rawValue
    @AppStorage(Prefs.checkAppUpdates) private var checkAppUpdates = true
    @AppStorage("uninstallWithData") private var uninstallWithData = true
    @AppStorage(Prefs.appearance) private var appearance = AppAppearance.system.rawValue
    @State private var versions = AppVersionCheck.shared
    @State private var authorization = PrivilegedRunner.Status.notInstalled
    @State private var authorizing = false

    var body: some View {
        Form {
            Section("Aparência") {
                Picker("Tema", selection: $appearance) {
                    ForEach(AppAppearance.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.radioGroup)
                Text("Automática segue o modo claro ou escuro do Mac e muda junto com ele.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Desinstalar") {
                Toggle("Remoção completa por padrão", isOn: $uninstallWithData)
                Text("Remove também os dados, preferências e caches dos apps desinstalados.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Avisar quando um app for para o Lixo", isOn: $watchApps)
                Text("O Space Clean confere a pasta Aplicativos e oferece limpar o que o app removido deixou para trás.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Disco") {
                Toggle("Avisar quando o espaço livre estiver acabando", isOn: $lowDiskAlert)
                Stepper(value: $lowDiskGB, in: 5...200, step: 5) {
                    Text("Avisar abaixo de \(lowDiskGB) GB livres")
                }
                .disabled(!lowDiskAlert)
                if let status = DiskWatch.status() {
                    Text("Livre agora: \(ByteFormat.string(status.free))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            Section("Limpeza agendada") {
                Picker("Verificar", selection: $schedule) {
                    ForEach(CleanSchedule.Frequency.allCases) { Text($0.title).tag($0.rawValue) }
                }
                Text("No horário marcado o Space Clean faz só a prévia e avisa quanto dá para liberar. Nada é apagado sem você abrir a tela Limpar e confirmar.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if schedule != CleanSchedule.Frequency.off.rawValue, let next = CleanSchedule.nextRun {
                    Text("Próxima verificação: \(next.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text("O app precisa estar aberto (na barra de menus basta). Ative “Abrir ao iniciar” no painel da barra de menus.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("Autorização de administrador") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(authorizationTitle)
                        Text("Com a autorização, o Space Clean limpa os arquivos do sistema sem pedir a senha de novo, mesmo depois de reiniciar. Ela vale só para o Space Clean.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    switch authorization {
                    case .ready:
                        Button("Remover") {
                            PrivilegedRunner.uninstall()
                            authorization = PrivilegedRunner.status()
                        }
                    case .notInstalled, .outdated:
                        Button(authorization == .outdated ? "Atualizar" : "Autorizar") { authorizing = true }
                    }
                }
            }

            Section("Atualizações") {
                Toggle("Procurar novas versões do app uma vez por dia", isOn: $checkAppUpdates)
                HStack {
                    Text("Versão instalada: \(AppVersionCheck.current)")
                    Spacer()
                    if versions.checking {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("Procurar agora") { Task { await versions.checkAndReport() } }
                    }
                }
                if versions.updateAvailable, let latest = versions.latest {
                    Link("Baixar a versão \(latest)", destination: versions.pageURL ?? AppVersionCheck.releasesURL)
                }
            }
        }
        .formStyle(.grouped)
        .task { authorization = await Task.detached { PrivilegedRunner.status() }.value }
        .sheet(isPresented: $authorizing) {
            AdminAuthSheet { authorization = PrivilegedRunner.status() }
        }
        .onChange(of: appearance) { AppAppearance.apply(AppAppearance(rawValue: appearance) ?? .system) }
        .frame(width: 520)
        .frame(minHeight: 560)
    }

    private var authorizationTitle: String {
        switch authorization {
        case .ready: return "Autorizado: o Space Clean não pede mais a senha"
        case .outdated: return "Esta versão do app precisa autorizar de novo"
        case .notInstalled: return "Pede a senha quando precisa limpar o sistema"
        }
    }
}
