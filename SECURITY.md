# Política de Segurança

O Space-Clean é uma ferramenta local de manutenção do sistema. Ele inclui operações de alto risco, como limpeza, desinstalação, otimização e remoção de artefatos. Tratamos os limites de segurança, a lógica de exclusão e a integridade das versões publicadas como áreas sensíveis.

## Como relatar uma vulnerabilidade

Relate suspeitas de problemas de segurança de forma privada.

Use o relato privado de vulnerabilidades do GitHub neste repositório (aba Security, "Report a vulnerability"). Não abra uma issue pública para uma vulnerabilidade ainda não corrigida.

Se o problema também afetar o [Mole](https://github.com/tw93/Mole) original, relate-o ao projeto Mole conforme o SECURITY.md dele.

Inclua o máximo possível das informações abaixo:

- Versão do Space-Clean e forma de instalação
- Versão do macOS
- Comando ou fluxo exato envolvido
- Passos para reproduzir ou prova de conceito
- Se o problema envolve limites de exclusão, links simbólicos, sudo, validação de caminhos ou integridade da instalação/versão

## Prazos de resposta

- Buscamos confirmar o recebimento de novos relatos em até 7 dias corridos.
- Buscamos enviar uma atualização em até 30 dias se ainda não houver correção ou mitigação.
- Coordenamos a divulgação depois que houver correção, mitigação ou orientação clara para os usuários.

Os prazos são de melhor esforço, por ser um projeto open source mantido por poucas pessoas, mas relatos de segurança têm prioridade sobre bugs comuns.

## Versões suportadas

Correções de segurança só são garantidas para:

- A versão publicada mais recente
- A branch `main` atual

Versões antigas podem não receber correções. Quem usa comandos de alto risco deve se manter atualizado.

## O que consideramos problema de segurança

Exemplos de problemas relevantes para a segurança:

- Contornar a validação de caminhos
- Exclusão fora dos limites previstos da limpeza
- Tratamento inseguro de links simbólicos ou travessia de caminhos
- Escalonamento de privilégios inesperado ou uso inseguro do sudo
- Remoção de dados sensíveis que contorna as proteções documentadas
- Problemas de integridade em versões, instalação, atualização ou checksums
- Falhas de lógica que possam causar comportamento destrutivo não intencional

## O que normalmente não se qualifica

Os itens abaixo costumam ser bugs comuns, pedidos de recurso ou problemas de documentação, e não de segurança:

- Limpeza que deixa para trás lixo recuperável
- Falsos negativos em que o Space-Clean se recusa a limpar algo
- Problemas visuais na interface
- Pedidos de limpeza mais ampla ou agressiva
- Problemas de compatibilidade sem impacto plausível na segurança

Se não tiver certeza de que algo é relevante para a segurança, relate de forma privada primeiro.

## Áreas de atenção no Space-Clean

O projeto dá atenção especial a:

- Limites de comandos destrutivos
- Validação de caminhos e regras de pastas protegidas
- Limites de sudo e privilégios
- Tratamento de links simbólicos e travessia de caminhos
- Exclusões de dados sensíveis
- Empacotamento, artefatos de versão, checksums e fluxos de instalação/atualização

Para o design técnico atual e as limitações conhecidas, veja [SECURITY_DESIGN.md](docs/SECURITY_DESIGN.md) e [SECURITY_AUDIT.md](SECURITY_AUDIT.md) (em inglês).
