# 08-LOG

## 2026-12-07 · Sessão 1 · Fase 0 início
- Feito: li o prompt; clonei `josealencar1/ipa-ios` em `3d EDITOR IOS/ipa-ios`; li todo o código (5 arquivos Swift, 648 linhas) e o workflow; criei o vault; diagnostiquei a causa raiz provável dos 4 problemas (05-BUGS); confirmei que consigo ler os logs do Actions via `gh`.
- Não verificado: nada foi testado no aparelho; diagnóstico é por leitura de código.
- Falta: respostas do José; pesquisa §6; decidir renderer e estratégia de câmera; resumo de 1 página.
- Próximo passo: com as respostas, fazer a pesquisa §6 e fechar a arquitetura.
- Vault ainda não commitado no repo (aguardando ok do José).

## 2026-12-07 · Sessão 1 (cont.) · Fase 0 fechada, Fase 1 escrita
- Respostas do José: 15 Pro Max; vídeos da Câmera nativa, preferência por movimento; 1080p30; pode commitar à vontade, quer o .ipa na conversa.
- Pesquisa §6 registrada (06-PESQUISA). Decisões em 03-DECISOES.
- Escrito: Sources/{App,Core,Text,Render,Media,UI}, libtess2 vendorizada, testes (glifos + export), workflow com job de teste no simulador.
- NÃO verificado no aparelho. Verificação automática = job `test` do Actions.

## 2026-12-07 · Sessão 1 (cont.) · Editor estilo After Effects
- Pedido do José: "ver na timeline tudo e ajustar tudo com keyframe… entrada saída efeito… opções do After".
- Feito: Track/Keyframe (bezier, hold, cronômetro), animadores de texto, PropertyRegistry, timeline (régua, navegador, mover/aparar, keyframes arrastáveis, zoom), editor de curva, 21 presets, abas Timeline/Propriedades/Texto/Animar. Mapa em 09-MAPA-AFTER-EFFECTS.
- Corrigido bug #7: fundo preto no export (buffer do AVAssetReader sem IOSurface → cópia CPU).
- Verificado (Actions run 47968130397, build-6): compila; 14 testes passam no simulador (10 animação, 3 glifos, export com fundo azul 156 e texto 11,1%).
- NÃO verificado: interface no aparelho (gestos, timeline, curva), desempenho com muitos animadores.
- Próximo: efeitos (glow, sombra, blur, motion blur) via offscreen por camada; depois Fase 2 (tracking + oclusão).
