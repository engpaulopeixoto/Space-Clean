# Contribuindo com o Space-Clean

## Preparação

```bash
# Instala as ferramentas de desenvolvimento
brew install shfmt shellcheck bats-core golangci-lint

# Instala o goimports para formatar melhor o Go
go install golang.org/x/tools/cmd/goimports@latest

# Instala o hook de pre-commit (roda formatação/lint a cada commit)
git config core.hooksPath .githooks
```

## Desenvolvimento

Rode as verificações de qualidade antes de commitar (formata o código automaticamente):

```bash
./scripts/check.sh
```

Rode os testes:

```bash
./scripts/test.sh
```

## Estilo de código

### Regras básicas

- Compatível com Bash 3.2+ (padrão do macOS)
- Indentação de 4 espaços
- Use `set -euo pipefail` em todos os scripts
- Coloque todas as variáveis entre aspas: `"$variable"`
- Use `[[ ]]`, não `[ ]`, nos testes
- Use `local` para variáveis de função e `readonly` para constantes
- Nomes de funções: `snake_case`
- Comandos BSD, não GNU (por exemplo, `stat -f%z`, não `stat --format`)

Config: `.editorconfig` and `.shellcheckrc`

### Operações com arquivos

**Use sempre as funções seguras, nunca `rm -rf` diretamente:**

```bash
# Um arquivo/pasta
safe_remove "/path/to/file"

# Remove arquivos com mais de 7 dias
safe_find_delete "$dir" "*.log" 7 "f"

# Com sudo
safe_sudo_remove "/Library/Caches/com.example"
```

Veja todas as funções seguras em `lib/core/file_ops.sh`.

### Segurança com pipefail

Todo comando que pode falhar precisa ser tratado:

```bash
# Correto: trata a falha
find /nonexistent -name "*.cache" 2>/dev/null || true

# Correto: verifica o array antes de usar
if [[ ${#array[@]} -gt 0 ]]; then
    for item in "${array[@]}"; do
        process "$item"
    done
fi

# Correto: operações aritméticas
((count++)) || true
```

### Tratamento de erros

```bash
# Requisições de rede com limite de tempo
result=$(curl -fsSL --connect-timeout 2 --max-time 3 "$url" 2>/dev/null || echo "")

# Verifica se o comando existe
if ! command -v brew >/dev/null 2>&1; then
    log_warning "Homebrew not installed"
    return 0
fi
```

### Interface e logs

```bash
# Logging
log_info "Starting cleanup"
log_success "Cache cleaned"
log_warning "Some files skipped"
log_error "Operation failed"

# Indicadores de progresso
with_spinner "Cleaning cache" rm -rf "$cache_dir"

# Ou na mesma linha
start_inline_spinner "Processing..."
# ... work ...
stop_inline_spinner "Complete"
```

### Modo de depuração

Ative a saída de depuração com `--debug`:

```bash
sc --debug clean
./bin/clean.sh --debug
```

Os módulos verificam a variável interna `MO_DEBUG`:

```bash
if [[ "${MO_DEBUG:-0}" == "1" ]]; then
    echo "[MODULE] Debug message" >&2
fi
```

Formato: `[MODULE_NAME] mensagem`, enviado para o stderr.

## Textos da interface (português)

A interface é em português por padrão; o inglês fica disponível com `SPACECLEAN_LANG=en`. Todo texto novo exibido ao usuário segue esta regra:

1. Escreva a mensagem **em inglês** no código; o texto em inglês é a chave do catálogo.
   - Shell: `mole_tr 'Texto fixo'` ou `mole_t 'Removed %s items' "$n"` (os `%s` são preenchidos em ordem).
   - Go: `i18n.T("Texto")` ou `i18n.Tf("Removed %d items", n)`.
2. Adicione a tradução em `lib/i18n/pt.tsv` (`inglês<TAB>português`), mantendo os mesmos `%s`/`%d`, `\n` e espaços iniciais, na mesma ordem.
3. Rode `python3 scripts/i18n_build.py` para gerar `lib/i18n/pt.sh` e `internal/i18n/catalog_pt.go`. `scripts/i18n_build.py --check` falha se faltar tradução.

Saídas lidas por máquinas (JSON, linhas separadas por tab ou `|`, a linha `Space-Clean version`) **não** passam pelo catálogo. Os testes rodam em inglês (`SPACECLEAN_LANG=en`).

## Requisitos

- macOS 12 ou mais recente, em Intel e Apple Silicon
- Bash 3.2+ padrão do macOS; privilégios de administrador são necessários para as limpezas de sistema
- Command Line Tools (`xcode-select --install`) para curl, tar e utilitários padrão
- Go 1.26+ é necessário para compilar localmente os binários `sc status` e `sc analyze`.

## Componentes em Go

`sc status` e `sc analyze` usam Go com Bubble Tea para os painéis interativos.

**Organização do código:**

- Cada módulo é dividido em arquivos por responsabilidade.
- `cmd/analyze/` cuida da varredura do disco, cache, exclusão, navegação e renderização.
- `cmd/status/` mantém separados a coleta, a saída para automação, as preferências e a renderização.

**Fluxo de desenvolvimento:**

- Formate o código com `./scripts/check.sh --format`
- Rode `go vet ./cmd/...` para procurar problemas
- Compile com `go build ./...` para conferir que todos os pacotes compilam

**Compilando os binários Go:**

Para desenvolvimento local:

```bash
# Compila os binários para a arquitetura atual
make build

# Ou roda direto sem compilar
go run ./cmd/analyze
go run ./cmd/status
```

Nas versões publicadas, o GitHub Actions compila automaticamente os binários de cada arquitetura.

**Diretrizes:**

- Mantenha cada arquivo com uma única responsabilidade
- Use constantes nomeadas em vez de números mágicos
- Use context para controlar o tempo limite de comandos externos
- Escreva comentários explicando o **porquê** da lógica não óbvia, não só o que o código faz

## Pull requests

1. Faça um fork e crie uma branch a partir da `main`
2. Faça as alterações
3. Rode as verificações: `./scripts/check.sh`
4. Faça commit e push
5. Abra o PR para a `main`

A CI verifica formatação, lint e testes.

## Licença

O Space-Clean é GPL-3.0, e essa é a licença da sua contribuição. Não há CLA. Você mantém seus direitos autorais, e seu código não pode ser relicenciado em outros termos.
