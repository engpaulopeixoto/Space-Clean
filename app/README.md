# Space Clean para Mac (app de janela)

**Versão 1.0.** App em SwiftUI que mostra o Space Clean numa janela, com as abas **Limpar**, **Apps**, **Otimizar**, **Analisar**, **Status** e **Histórico**, mais um painel na barra de menus. Limpar, otimizar e desinstalar são feitos pelo comando `spaceclean` (o mesmo do terminal), com as mesmas proteções. O próprio app só move para a Lixeira o que você marcou nas telas dele (resíduos de apps removidos, duplicados, arquivos grandes antigos), registra cada item como a linha de comando faz e permite restaurar pelo Histórico.

## O que tem na 1.0

- **Apps › Desinstalar**: o plano da linha de comando aparece item por item; você marca ou desmarca cada dado pessoal antes de confirmar (`--select-data`).
- **Apps › Resíduos**: restos de apps que já saíram do Mac (pastas com o identificador de um app que não está mais instalado, App Groups de fabricantes sem app, agentes e itens de início de sessão que apontam para nada). Também avisa quando um app é arrastado para o Lixo fora do Space Clean e oferece limpar o que ele deixou.
- **Analisar**: mapa do disco, **Duplicados** (idênticos byte a byte), **Grandes e antigos** (acima de 100 MB sem uso há 6 meses), **Projetos** (prévia do `sc purge`) e **Instaladores** (prévia do `sc installer`). A limpeza de projetos e instaladores abre no Terminal, onde a linha de comando confirma.
- **Histórico**: cada execução e cada item removido; o que ainda está na Lixeira volta para o lugar com um clique.
- **Barra de menus**: o app fica só nela, sem ícone no Dock; abrir o Space Clean pela pasta Aplicativos mostra a janela. Traz aviso de pouco espaço, apps removidos com resíduos e atalhos para Limpar, Resíduos e Histórico.
- **Ajustes (⌘,)**: aviso de disco cheio, verificação agendada semanal ou mensal (só prévia, nunca apaga sozinha) e busca de novas versões do app (releases `app-v*` no GitHub).

## Testes

```bash
cd app
swift test
```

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

`app/build_app.sh --install` copia o app para /Applications e `--dmg` gera `app/build/Space Clean <versão>.dmg` (dá para passar os dois). A versão fica em `VERSION`, no começo do script.

Sem mais nada, o app é assinado com o certificado local "Space-Clean Dev" (ou sem identidade); em outro Mac, a primeira abertura pede clique direito › Abrir. Para distribuir sem esse aviso:

```bash
xcrun notarytool store-credentials spaceclean-notary
SPACECLEAN_DEVELOPER_ID="Developer ID Application: Seu Nome (TEAMID)" \
SPACECLEAN_NOTARY_PROFILE=spaceclean-notary app/build_app.sh --dmg
```

Com `SPACECLEAN_DEVELOPER_ID` o app e o .dmg são assinados com runtime endurecido e carimbo de tempo; com `SPACECLEAN_NOTARY_PROFILE` o .dmg também vai para a notarização da Apple e recebe o ticket (`stapler`). Para o app avisar de novas versões, publique o .dmg num release do GitHub com a tag `app-v<versão>` (por exemplo `app-v1.0.0`). O app também precisa do comando `spaceclean` instalado nesse Mac (veja abaixo onde ele é procurado).

## Onde o app procura o `spaceclean`

1. Variável `SPACECLEAN_PATH`
2. `~/.local/bin/spaceclean`, `/opt/homebrew/bin/spaceclean`, `/usr/local/bin/spaceclean`
3. A pasta do repositório de onde o app foi compilado

As telas **Analisar** e **Status** usam os binários Go (`bin/analyze-go`, `bin/status-go`); gere-os com `make build` (precisa do Go: `brew install go`).

## Logo

O logo provisório fica em `Sources/SpaceClean/Brand/Brand.swift` (`LogoView`), junto com as cores. Quando o logo final existir, é só trocar ali.

## Visual (Liquid Glass)

O app segue o design Liquid Glass da Apple: a barra de abas, os cartões e os botões são vidro sobre um fundo neutro, com uma única cor de destaque (`Theme.accent`). Há duas versões: a **escura** (céu noturno com estrelas) e a **clara** (cinza-claro, sem estrelas). Em **Ajustes › Aparência** dá para escolher Automática (segue o modo claro/escuro do Mac), Clara ou Escura. Todas as cores ficam em `Theme` com uma versão para cada modo (`Color(dark:light:)`); o texto usa `.ink`, branco no escuro e grafite no claro. Para tirar prints de um modo só: `SPACECLEAN_APPEARANCE=light` ou `dark`. Os componentes ficam em `Sources/SpaceClean/Brand/Glass.swift` e `Theme.swift`. No macOS 26 ou mais novo eles usam o vidro nativo do sistema (`glassEffect`); no macOS 14 e 15, um material translúcido com o mesmo formato.

O ícone também é Liquid Glass: `design/AppIcon.icon/icon.json` guarda os ajustes do Icon Composer, e as camadas (planeta e brilhos) saem do mesmo código do logo. O `build_app.sh` compila esse ícone com o `actool` do Xcode 26 ou mais novo; sem ele, o app usa só o ícone clássico.

## Desinstalar sem deixar resíduos

Na aba **Apps › Desinstalar**, a opção **Remoção completa** (ligada por padrão) roda `spaceclean uninstall --with-data`: o app vai para a Lixeira junto com os dados, preferências, caches, contêineres e agentes dele. Ficam marcados com ⊙ só os itens que podem ser de outro app ou guardar coisas suas (perfis de navegador, bibliotecas de jogos e de máquinas virtuais, Group Containers compartilhados). Desligada, só saem o app e os dados com o identificador exato dele.

Depois da remoção, o app confere o que restou (`Engine/Residue.swift`): procura só caminhos exatos (o identificador do app como nome inteiro, ou o nome completo do app em `Application Support`, `Caches` e `Logs`) e mostra cada item com a origem. Os do próprio app já vêm marcados; os compartilhados e os achados pelo nome ficam para você decidir; os de `/Library` só aparecem, porque pedem administrador. Nada é oferecido se ainda existir outra cópia do app instalada ou aberta. Os itens escolhidos vão para a Lixeira e ficam registrados em `~/Library/Logs/spaceclean/operations.log`.

## Autorização de administrador (uma única vez)

Na primeira vez que o Space Clean precisa limpar arquivos do sistema, ele pede a
senha do Mac uma única vez. Com ela, instala um executor pequeno do Space Clean
(`/Library/Application Support/SpaceClean/spaceclean-priv`, de root) e uma regra
em `/etc/sudoers.d/spaceclean-priv` que deixa **só esse executor** rodar sem
senha, e só para o seu usuário. A partir daí o app não pede mais a senha, nem
depois de reiniciar.

O executor só faz o que o Space Clean faz como administrador e recusa o resto:
apaga apenas dentro de uma lista fixa de pastas (caches e logs de `/Library`,
`/private/var/log`, alguns diagnósticos de `/private/var/db`, `/usr/local`) e só
abaixo de pastas que você não consegue alterar, roda os comandos fixos do
Otimizar e lê tamanhos. Não copia, não escreve conteúdo, não roda programas
escolhidos por quem chama. O que ele recusa volta para o `sudo` normal, que pede
a senha como antes. Detalhes em `.claude/rules/priv-runner.md`.

Caches, logs e pastas temporárias do sistema são limpos sem perguntar. Para
apagar ou mandar para a Lixeira um app de `/Applications`, arquivos de outro
programa em `/Library` ou `/usr/local`, parar o serviço de outro programa ou
encerrar um processo de administrador, o executor mostra antes uma janela do
macOS com o que vai sair (Cancelar ou Remover). O "sim" vale 10 minutos para
aquele item. Assim, nenhum outro programa do seu usuário consegue usar a
autorização para apagar coisas sem você ver. Se não houver janela para mostrar
(por exemplo, numa sessão SSH), o pedido volta para o `sudo` normal, que pede a
senha.

Antes de instalar, o app confere o executor e o instalador contra a impressão
digital (SHA-256) gravada no próprio app; se algum arquivo tiver sido alterado
depois da compilação, a instalação é recusada.

Instalar ou remover pelo Terminal (na pasta do repositório):

```bash
sudo /bin/bash lib/priv/install-priv.sh "$(id -un)" lib/priv/spaceclean-priv   # instalar
sudo "/Library/Application Support/SpaceClean/spaceclean-priv" --uninstall      # remover (sem senha)
sudo /bin/bash lib/priv/install-priv.sh --uninstall                              # remover (alternativa)
```

No app: Ajustes → Autorização de administrador → Autorizar / Remover.
