# Mapa do código do Space-Clean

Guia rápido de como o projeto está organizado, para decidir o que manter, mudar ou remover. O Space-Clean é um fork do [Mole](https://github.com/tw93/Mole).

## O que é (e o que não é)

O Space-Clean é um **app de terminal**: você abre o Terminal e digita `sc`. Ele tem menus interativos e painéis em modo texto, mas **não é um app com janela** (`.app` com ícone no Dock). O app gráfico "Mole for Mac" é um produto pago e de código fechado do autor original, e **não faz parte deste repositório**.

Para ter um app com janela, o caminho natural é criar uma interface em SwiftUI que chama os comandos do Space-Clean por baixo. Vários comandos já têm saída em JSON pensada para isso: `sc analyze --json`, `sc status --json` e `sc history --json`.

## Duas linguagens

| Parte | Linguagem | Tamanho aprox. | Papel |
|---|---|---|---|
| `spaceclean`, `sc`, `bin/`, `lib/` | Bash (compatível com o Bash 3.2 do macOS) | ~61 mil linhas | Limpeza, desinstalação, otimização, menus |
| `cmd/analyze`, `cmd/status` | Go | ~33 mil linhas | Os dois painéis interativos (TUI) |
| `tests/` | Bats + Python | ~99 mil linhas | Mais de 3.200 testes |

## Ponto de entrada

- **`spaceclean`**: o roteador. Lê o comando (`clean`, `uninstall`…) e chama o script certo em `bin/`. Também desenha o menu principal. A versão (`VERSION=`) fica aqui.
- **`sc`**: atalho de 3 linhas que executa `spaceclean`.
- **`install.sh`**: instala em `/usr/local/bin` ou em `--prefix`. Se o Go estiver instalado, compila os binários de `cmd/`.

## Comandos (`bin/`)

Cada arquivo é um comando:

| Arquivo | Comando | O que faz |
|---|---|---|
| `clean.sh` | `sc clean` | Limpeza profunda de caches, logs e restos de apps |
| `uninstall.sh` | `sc uninstall` | Desinstala apps e seus resíduos |
| `optimize.sh` | `sc optimize` | Manutenção (DNS, QuickLook, Spotlight, bancos do sistema) |
| `analyze.sh` | `sc analyze` | Chama o binário Go `analyze` |
| `status.sh` | `sc status` | Chama o binário Go `status` |
| `purge.sh` | `sc purge` | Apaga `node_modules`, `target/` etc. de projetos antigos |
| `installer.sh` | `sc installer` | Acha DMG/PKG/ZIP de instaladores esquecidos |
| `slim.sh` | `sc slim` | Remove código Intel de apps universais |
| `history.sh` | `sc history` | Mostra o que foi apagado e quando |
| `touchid.sh` | `sc touchid` | Ativa Touch ID para `sudo` |
| `completion.sh` | `sc completion` | Autocompletar no shell |

## Bibliotecas (`lib/`)

- **`lib/core/`**: o coração, e a parte mais sensível.
  - `file_ops.sh` (~4.400 linhas): **todo arquivo apagado passa por aqui**. Valida caminhos, move para a Lixeira, registra em log e recusa caminhos perigosos.
  - `app_protection.sh` e `app_protection_data.sh`: lista de apps e caminhos que nunca podem ser tocados.
  - `base.sh`, `common.sh`, `log.sh`, `ui.sh`: utilitários, cores, logs e spinners.
  - `sudo.sh`: pede senha de administrador só quando necessário.
  - `timeout.sh` e `timeouts.sh`: limites de tempo para nenhuma varredura travar.
- **`lib/clean/`**: o que o `sc clean` limpa. O maior é `dev.sh`, com caches de Xcode, Node, Python, Docker e ferramentas de IA. Os outros: `caches.sh` e `app_caches.sh` (caches de apps), `user.sh` e `system.sh` (logs e lixo do sistema), `brew.sh` (Homebrew), `project.sh` (purge).
- **`lib/uninstall/`**: lógica de desinstalação (lote, Homebrew, Steam, revisão).
- **`lib/optimize/`**: catálogo das tarefas de otimização.
- **`lib/manage/`**: `update.sh` (atualizar e o logo ASCII), `remove.sh` (desinstalar o próprio Space-Clean), `whitelist.sh` (itens protegidos).
- **`lib/ui/`**: menus e o seletor de apps.

## Painéis em Go (`cmd/`)

- **`cmd/analyze/`**: explorador de disco interativo. Mostra o que ocupa espaço e permite apagar com segurança.
- **`cmd/status/`**: painel ao vivo de CPU, memória, disco, rede, bateria e processos.

Os dois usam a biblioteca [Bubble Tea](https://github.com/charmbracelet/bubbletea) para a interface no terminal.

## Onde ficam os dados do usuário

| Caminho | Conteúdo |
|---|---|
| `~/.config/spaceclean/` | Configuração e whitelist |
| `~/.cache/spaceclean/` | Cache (resultados de varredura, checagem de atualização) |
| `~/Library/Logs/spaceclean/` | `operations.log` e `deletions.log`, o histórico do que foi apagado |

## Idioma da interface (i18n)

A interface sai em português por padrão; `SPACECLEAN_LANG=en` (ou `en` em `~/.config/spaceclean/language`) volta para o inglês.

| Arquivo | Papel |
|---|---|
| `lib/i18n/pt.tsv` | **Fonte das traduções**: `texto em inglês<TAB>tradução`. É o único arquivo editado à mão |
| `scripts/i18n_build.py` | Gera os catálogos abaixo; `--check` falha se faltar tradução ou se um `%s` mudar; `--missing` lista o que falta |
| `lib/i18n/pt.sh` | Gerado: busca usada pelo shell |
| `internal/i18n/catalog_pt.go` | Gerado: mapa usado pelos binários Go |
| `lib/core/i18n.sh` | `mole_tr`, `mole_t` e `mole_tr_block`; carregado por `lib/core/base.sh` |
| `internal/i18n/i18n.go` | `i18n.T`, `i18n.Tf` e `i18n.TLines` para `cmd/analyze` e `cmd/status` |

O texto em inglês no código é a chave. Sem tradução, a mensagem sai em inglês. JSON e outras saídas lidas por máquinas não são traduzidas.

## Testes e qualidade

- `scripts/test.sh` roda tudo (em inglês, com `SPACECLEAN_LANG=en`). `scripts/check.sh` roda lint e auditorias.
- Os testes Bats precisam de **macOS** para passar por completo. Em Linux, boa parte falha porque usa ferramentas do macOS.
- `.claude/rules/`, `AGENTS.md` e `.claude/skills/bugs/` guardam as regras de segurança do autor original, com o porquê de cada uma. Vale ler antes de mexer em `lib/core/file_ops.sh` ou `lib/clean/`.

## Nomes internos

Funções e variáveis internas continuam com o nome original (`mole_delete`, `MOLE_DRY_RUN`…). Isso é **proposital**: facilita trazer correções do Mole original com `git merge upstream/main`, com menos conflitos. Só o que o usuário vê foi renomeado.

## O que dá para remover sem medo (se quiser enxugar)

- `plugins/`, `skills/`, `.claude-plugin/`, `.agents/`, `gemini-extension.json`: integrações para agentes de IA (Claude Code, Codex, Gemini) usarem o `sc`.
- `flake.nix`, `package.nix`, `overlay.nix`, `formatter.nix`, `.github/workflows/nix.yml`: instalação via Nix.
- `SECURITY_AUDIT.md`, `docs/weekly-audit.md`, `docs/incidents.md`: histórico de auditorias do projeto original (algumas auditorias automáticas leem `docs/incidents.md`).
- `scripts/setup-quick-launchers.sh`: atalhos para Raycast e Alfred.
