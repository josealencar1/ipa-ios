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

## 2026-12-08 · Fase 2 · Rastreamento de câmera + oclusão por pessoas
- José escolheu tracking antes de efeitos.
- Feito: Sources/Tracking (Homography, KLT, PlaneTracker, CameraSolver, MaskStore, VideoAnalyzer), CameraTrack no projeto, renderer com câmera rastreada e máscara no shader, aba Rastrear com superfície editável no preview.
- Verificado (run 47975251838, build-8, simulador): 20/20 testes. Plano sintético com câmera girando e andando: 30/30 quadros, pior erro de canto 0,47 px, normal com erro 0,20°, rotação ≤ 0,06°, translação ≤ 0,002 (d=1). Oclusão no renderer: texto 11,4% visível sem pessoa, 0% com máscara cheia.
- NÃO verificado: vídeo real (Vision no aparelho, critério ≥90% com pessoa passando), desempenho da análise no 15 Pro Max, deriva em clipes longos, rolling shutter, lente com estabilização.
- Próximo: José testar com vídeo real; depois efeitos (glow/sombra/blur/motion blur).

## 2026-12-08 · Efeitos por camada + ícone do app (build-12)
- Feito: Core/Effects.swift (Brilho, Sombra projetada, Desfoque, Desfoque de movimento; animáveis, na Timeline), caminho de render por camada em RGBA16F (Renderer + shaders fx_*), seção EFEITOS na aba Ajustes com estilos rápidos (Neon, Sombra suave, Sem efeitos), presets Desfocado entrando / Desfocar saindo.
- Ícone: 1ª versão (gradiente + grade) recusada pelo José ("muito feia"); trocada por "T" branco extrudado em azul sobre preto. Conferido dentro do IPA (AppIcon60x60@2x + Assets.car).
- Verificado (run 12, simulador): 22/22 testes. Quadro 320x180: caminho separado idêntico ao direto; brilho 2496→4214 px acesos; sombra vermelha deslocada 1198 px; desfoque 2024→1116 px claros; desfoque de movimento 472→6222 px parciais.
- Corrigido no caminho: limite do teste de desfoque estava rígido demais (pedia queda de 50%, deu 45%).
- NÃO verificado: aparência e desempenho no iPhone (preview com desfoque de movimento faz N renders por quadro), export 4K com efeitos.


## 2026-12-08 · Copiar/colar keyframes, interface nova, rastreador e LEGENDAS
- Copiar/recortar/colar keyframes (entre propriedades, camadas e animadores); CI 23/23.
- Interface nova estilo editores de celular: cursor fixo no meio, miniaturas, barra de ferramentas por contexto, painéis em folha, botão Marcar, tutorial. Apagar camada visível (botão vermelho + toque longo).
- Texto flutuante: rastrear câmera não exige mais superfície (quadro inteiro); superfície virou opcional.
- Rastreador: refina contra quadro âncora (menos deriva) e aguenta até 8 quadros ruins. Verificado (build-16): 30/30 quadros, erro 0,45 px; com quadro cinza no meio segue 29/30, diferença no fim ≈ 0.
- LEGENDAS (pedido do José: "legenda PERFEITA identica as do premiere… limite de letras… palavra inteira vai pro próximo… palavra por palavra… animações prontas… editáveis na timeline"):
  - Transcrição no aparelho: iOS 26 SpeechAnalyzer/SpeechTranscriber (tempo por palavra); iOS 17–25 SFSpeechRecognizer offline em pedaços de ~20 s cortados no silêncio. Fallback: digitar o texto e o app espalha no trecho com voz.
  - Divisão: limite de letras por linha, palavra nunca cortada, quebra em ponto/vírgula/pausa, conjunção começa o próximo bloco (exemplo do José com 12 letras dá exatamente "eu andei de | bicicleta | e cai na | escola."), 1 ou 2 linhas.
  - 14 animações prontas (Surgir, Pop, Destaque, Karaokê, Caixa na palavra, Pop + destaque, Digitando, Subir, Uma por vez, Quicar, Zoom, Cair, Clássica, Deslizar frase) + 8 estilos; ajuste fino de tudo.
  - Faixa laranja na timeline: tocar, arrastar, aparar, dividir, juntar, apagar; painel de correção com sincronia por palavra ("Começa aqui"); lista editável; exporta .srt; sai no vídeo exportado.
- NÃO verificado no aparelho: qualidade da transcrição em pt-BR, nomes exatos da API do iOS 26 (só pelo compilador), desempenho do preview com legenda.
