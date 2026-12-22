<div align="center">
  <h1>Space-Clean</h1>
  <p><b>Limpeza profunda, desinstalação, otimização, análise de disco e monitoramento do seu Mac pelo terminal.</b></p>
  <p><a href="README_EN.md">English</a> · Português</p>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL_v3-blue.svg?style=flat-square" alt="Licença"></a>
</div>

> 💡 O Space-Clean é um fork do [Mole](https://github.com/tw93/Mole), de [tw93](https://github.com/tw93), o limpador de Mac open source para linha de comando. Não tem afiliação nem endosso do projeto Mole.

A interface do Space-Clean é em **português** por padrão. A documentação detalhada de cada comando, em inglês, está no [README_EN.md](README_EN.md).

## Recursos

- **Limpeza profunda**: remove caches, logs, restos de apps desinstalados e dados órfãos para liberar espaço
- **Desinstalador inteligente**: remove apps junto com LaunchAgents, preferências e arquivos residuais
- **Analisador de disco**: mostra o uso do disco numa interface interativa no terminal e encontra arquivos grandes
- **Manutenção do sistema**: limpa o cache de DNS, atualiza QuickLook e ícones e otimiza bancos de dados do sistema
- **Monitoramento ao vivo**: CPU, memória, disco, rede e processos em tempo real

## Instalação

Requer macOS 12 ou mais recente, em Mac Intel ou Apple Silicon.

```bash
git clone https://github.com/engpaulopeixoto/Space-Clean.git
cd Space-Clean
./install.sh --prefix "$HOME/.local/bin"
```

Depois adicione `export PATH="$HOME/.local/bin:$PATH"` ao seu `~/.zshrc`. Com o [Go](https://go.dev/dl/) instalado (`brew install go`), o instalador também compila os módulos `sc analyze` e `sc status`. Para testar sem instalar, rode `./sc` dentro da pasta do projeto.

O `sc update` passa a funcionar quando a primeira versão for publicada. Até lá, para atualizar, rode `git pull` e depois `./install.sh` de novo.

## Uso

```bash
sc                           # Menu interativo
sc clean                     # Limpeza profunda + restos de apps já desinstalados
sc uninstall                 # Remove apps instalados + seus resíduos
sc optimize                  # Atualiza caches e serviços
sc analyze                   # Explorador visual do disco
sc status                    # Painel de saúde do sistema ao vivo
sc purge                     # Limpa artefatos de build de projetos
sc installer                 # Encontra e remove instaladores (DMG, PKG...)
sc slim                      # Remove código Intel de apps universais
sc history                   # Histórico de limpezas

sc touchid                   # Configura Touch ID para sudo
sc completion                # Configura autocompletar no shell
sc remove                    # Remove o Space-Clean do sistema
sc --help                    # Ajuda
```

**Sempre dá para ver antes o que seria feito:**

```bash
sc clean --dry-run
sc uninstall --dry-run
sc optimize --dry-run
sc purge --dry-run
```

> ⚠️ **O `sc clean` esvazia a sua Lixeira por padrão**, e o que estava nela é apagado de vez. Para mantê-la, rode `sc clean --whitelist` e marque a opção **Lixeira**; a escolha fica salva. As Lixeiras de discos externos não são esvaziadas.

O comando principal também se chama `spaceclean`; `sc` é o atalho.

## Idioma

Todas as mensagens, menus e telas de ajuda saem em português do Brasil. Para usar em inglês:

```bash
SPACECLEAN_LANG=en sc clean --dry-run          # só neste comando
echo en > ~/.config/spaceclean/language        # sempre em inglês
rm ~/.config/spaceclean/language               # volta para o português
```

Saídas lidas por máquinas (`--json`, `sc history --json`, `sc status --json`) continuam em inglês, para não quebrar scripts.

## Créditos

O Space-Clean é construído sobre o [Mole](https://github.com/tw93/Mole), criado por [tw93](https://github.com/tw93) e seus colaboradores.

## Licença

GPL-3.0, herdada do Mole; veja [LICENSE](LICENSE). Qualquer versão modificada que você distribuir precisa manter a mesma licença e incluir o código-fonte. O nome e o logo "Mole" pertencem ao projeto Mole; veja [TRADEMARK.md](TRADEMARK.md).
