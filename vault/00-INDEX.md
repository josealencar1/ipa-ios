# 00-INDEX — leia isto primeiro em TODA sessão

Depois leia, nesta ordem: 08-LOG (última entrada) → 04-ROADMAP → 02-ARQUITETURA → 05-BUGS → o resto se precisar.

| Arquivo | Conteúdo |
|---|---|
| 01-VISAO.md | objetivo, uso real, princípios |
| 02-ARQUITETURA.md | módulos, fluxo de dados, decisões vigentes |
| 03-DECISOES.md | registro de decisões (data, decisão, alternativas, motivo) |
| 04-ROADMAP.md | fases e status |
| 05-BUGS.md | bugs abertos/resolvidos com causa raiz |
| 06-PESQUISA.md | pesquisas com link, data, o que confirmou |
| 07-BUILD-E-INSTALACAO.md | como compila, instala, armadilhas |
| 08-LOG.md | uma entrada por sessão |
| 09-MAPA-AFTER-EFFECTS.md | recursos do AE x status no app |

## Estado atual (máx. 10 linhas)
- 2026-12-07: Fase 0 feita. Fase 1 (núcleo) escrita: Metal + texto libtess2 + projeto/undo + import + preview + export.
- José: iPhone 15 Pro Max (LiDAR), grava na Câmera nativa EM MOVIMENTO, exporta 1080p30. Quer nível AE.
- build-6: editor estilo AE (timeline, keyframes, curvas, animadores, presets); 14 testes ok no simulador. Ver 09-MAPA.
- build-8: Fase 2 escrita (rastreamento por superfície + oclusão por pessoas), 20 testes ok no simulador; falta validar com vídeo real.
- build-12: efeitos por camada (brilho, sombra, desfoque, desfoque de movimento) + ícone minimalista; 22 testes ok.
- build-16: interface nova + texto flutuante + rastreador com âncora; 24 testes ok.
- build-17+: LEGENDAS (transcrição no aparelho, divisão por letras, 14 animações, faixa na timeline). Ver 08-LOG.
- Próximo: José testar legendas e rastreamento no aparelho; superfície por toque; modo gravar com AR; modos de mesclagem.
- Builds lidos com `gh run list` / `gh run view <id> --log-failed`.
