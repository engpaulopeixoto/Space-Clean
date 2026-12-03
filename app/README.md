# Space-Clean para Mac (app de janela)

App em SwiftUI que mostra o Space-Clean numa janela: barra lateral com **Limpar**, **Desinstalar**, **Otimizar**, **Analisar** e **Status**. Todo o trabalho é feito pelo comando `spaceclean` (o mesmo do terminal); o app só mostra prévias e dados, e as ações que apagam algo abrem no Terminal para você confirmar.

## Organizar a barra de menus

No painel da barra de menus, **Organizar a barra de menus** coloca dois itens na barra: uma seta, ao lado dos ícones do sistema, e um separador `|` logo à esquerda dela. Ao ocultar, somem os ícones à esquerda do separador; segure ⌘ e arraste para a direita dele os que devem ficar sempre à vista. A seta mostra e oculta (clique direito nela abre as opções, inclusive **Repor a seta e o separador**). O botão de relógio faz os ícones se esconderem sozinhos 10 segundos depois de aparecerem. O separador se estica só até o notch (ou até os menus do app ativo, numa tela sem notch), porque o macOS ignora um item maior que o espaço livre. Para testar sem mexer nas suas preferências: `SPACECLEAN_ORGANIZER_TEST=1 swift run` liga, oculta e mostra, e imprime a posição dos itens.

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
