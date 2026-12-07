# Space Clean para Mac (app de janela)

App em SwiftUI que mostra o Space Clean numa janela: barra lateral com **Limpar**, **Desinstalar**, **Otimizar**, **Analisar** e **Status**. Todo o trabalho é feito pelo comando `spaceclean` (o mesmo do terminal); o app só mostra prévias e dados, e as ações que apagam algo abrem no Terminal para você confirmar.

## Rodar durante o desenvolvimento

```bash
cd app
swift run
```

Ou abra `app/Package.swift` no Xcode e clique em Run.

## Gerar o Space Clean.app

```bash
app/build_app.sh
open app/build/Space Clean.app
```

Para distribuir, `app/build_app.sh --dmg` gera também `app/build/Space Clean <versão>.dmg`: ao abrir, basta arrastar o Space Clean para a pasta Aplicativos. A versão fica em `VERSION`, no começo do script. O app é assinado com o certificado local "Space-Clean Dev" (ou sem identidade), não com um Developer ID da Apple; em outro Mac, a primeira abertura pede clique direito › Abrir. O app também precisa do comando `spaceclean` instalado nesse Mac (veja abaixo onde ele é procurado).

## Onde o app procura o `spaceclean`

1. Variável `SPACECLEAN_PATH`
2. `~/.local/bin/spaceclean`, `/opt/homebrew/bin/spaceclean`, `/usr/local/bin/spaceclean`
3. A pasta do repositório de onde o app foi compilado

As telas **Analisar** e **Status** usam os binários Go (`bin/analyze-go`, `bin/status-go`); gere-os com `make build` (precisa do Go: `brew install go`).

## Logo

O logo provisório fica em `Sources/SpaceClean/Brand/Brand.swift` (`LogoView`), junto com as cores. Quando o logo final existir, é só trocar ali.

## Visual (Liquid Glass)

O app segue o design Liquid Glass da Apple: a barra de abas, os cartões e os botões são vidro sobre um céu noturno neutro, com uma única cor de destaque (`Theme.accent`). Os componentes ficam em `Sources/SpaceClean/Brand/Glass.swift` e `Theme.swift`. No macOS 26 ou mais novo eles usam o vidro nativo do sistema (`glassEffect`); no macOS 14 e 15, um material translúcido com o mesmo formato.

O ícone também é Liquid Glass: `design/AppIcon.icon/icon.json` guarda os ajustes do Icon Composer, e as camadas (planeta e brilhos) saem do mesmo código do logo. O `build_app.sh` compila esse ícone com o `actool` do Xcode 26 ou mais novo; sem ele, o app usa só o ícone clássico.

## Desinstalar sem deixar resíduos

Na aba **Apps › Desinstalar**, a opção **Remoção completa** (ligada por padrão) roda `spaceclean uninstall --with-data`: o app vai para a Lixeira junto com os dados, preferências, caches, contêineres e agentes dele. Ficam marcados com ⊙ só os itens que podem ser de outro app ou guardar coisas suas (perfis de navegador, bibliotecas de jogos e de máquinas virtuais, Group Containers compartilhados). Desligada, só saem o app e os dados com o identificador exato dele.

Depois da remoção, o app confere o que restou (`Engine/Residue.swift`): procura só caminhos exatos (o identificador do app como nome inteiro, ou o nome completo do app em `Application Support`, `Caches` e `Logs`) e mostra cada item com a origem. Os do próprio app já vêm marcados; os compartilhados e os achados pelo nome ficam para você decidir; os de `/Library` só aparecem, porque pedem administrador. Nada é oferecido se ainda existir outra cópia do app instalada ou aberta. Os itens escolhidos vão para a Lixeira e ficam registrados em `~/Library/Logs/spaceclean/operations.log`.
