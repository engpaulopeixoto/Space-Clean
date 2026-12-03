# Space-Clean para Mac (app de janela)

App em SwiftUI que mostra o Space-Clean numa janela: barra lateral com **Limpar**, **Desinstalar**, **Otimizar**, **Analisar** e **Status**. Todo o trabalho é feito pelo comando `spaceclean` (o mesmo do terminal); o app só mostra prévias e dados, e as ações que apagam algo abrem no Terminal para você confirmar.

## Rodar durante o desenvolvimento

```bash
cd app
swift run
```

Ou abra `app/Package.swift` no Xcode e clique em Run.

## Gerar o Space-Clean.app

```bash
app/build_app.sh
open app/build/Space-Clean.app
```

## Onde o app procura o `spaceclean`

1. Variável `SPACECLEAN_PATH`
2. `~/.local/bin/spaceclean`, `/opt/homebrew/bin/spaceclean`, `/usr/local/bin/spaceclean`
3. A pasta do repositório de onde o app foi compilado

As telas **Analisar** e **Status** usam os binários Go (`bin/analyze-go`, `bin/status-go`); gere-os com `make build` (precisa do Go: `brew install go`).

## Logo

O logo provisório fica em `Sources/SpaceClean/Brand/Brand.swift` (`LogoView`), junto com as cores. Quando o logo final existir, é só trocar ali.
