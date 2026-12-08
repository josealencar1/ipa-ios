# 05-BUGS

Formato: #id · título · status · causa raiz · correção

## Abertos (v1, diagnosticados lendo o código em 2026-12-07, NÃO verificados no aparelho)

### #1 · Texto aparece na frente de pessoas · aberto
- Causa raiz: `ARController.init` só liga oclusão pela malha LiDAR (`sceneUnderstanding.options.insert(.occlusion)`), e só se o aparelho tiver LiDAR. Nunca liga `config.frameSemantics.insert(.personSegmentationWithDepth)`, então não existe oclusão por pessoas. Além disso a malha LiDAR é estática/lenta e não acompanha gente andando.
- Correção (v2): máscara de pessoas por quadro (Vision na edição; ARKit person segmentation na Captura AR) aplicada no compositor.

### #2 · Só funciona em paredes, sem mover/girar/escalar nos 3 eixos · aberto
- Causa raiz: posição vem só de `raycast` em planos detectados (`placementMatrix`); o arrasto re-faz raycast e cola de novo na superfície; o único giro é `yaw` em torno do eixo Z do texto (`applyTransforms`); escala uniforme. Não há gizmo nem posição livre no ar.
- Correção (v2): transform completo (posição, rotação quaternion, escala xyz) por camada + gizmos 3 eixos + "alinhar à superfície" como ação opcional.

### #3 · Letras com "furo" · aberto
- Causa raiz provável: `MeshResource.generateText` triangulando contraformas/contornos sobrepostos com regra de preenchimento errada (comum em fontes cujos contornos se cruzam, ex. variáveis/cursivas como SnellRoundhand). Não confirmado sem aparelho.
- Correção (v2): pipeline próprio CoreText → CGPath → triangulação com regra non-zero/even-odd correta.

### #4 · App grava a tela em vez de editar vídeo existente · aberto (é de produto, não de código)
- Causa raiz: arquitetura baseada em sessão AR ao vivo + ReplayKit (`toggleRecording`). Qualidade limitada à tela, sem edição posterior.
- Correção (v2): editor com import de vídeo + render offline + export com AVAssetWriter.

## Resolvidos
### #0 · Build falhou: ambiguidade `Material` (SwiftUI x RealityKit) · resolvido 2026-12-07 (commit 28dd5f6)
- Causa raiz: `import SwiftUI` e `import RealityKit` no mesmo arquivo; `Material` existe nos dois.
- Correção: qualificar `RealityKit.Material`. Lição: qualificar tipos ambíguos (`Material`, `Entity`?, `Transform`) sempre.

### #5 · Build "verde" falso publicou .ipa quebrado (build-4) · resolvido 2026-12-07
- Causa raiz: no workflow, `xcodebuild | tee | grep ... || true` engolia o código de saída; o teste `test -d Editor3D.app` passava porque o Xcode cria a pasta .app antes de compilar.
- Correção: saída do xcodebuild direto para arquivo com `|| exit 1`; checagem do BINÁRIO `Editor3D.app/Editor3D`. Release build-4 apagado.

### #6 · libtess2 não compilava: '../Include/tesselator.h' not found · resolvido 2026-12-07
- Causa raiz: a libtess2 upstream usa layout Source/ + Include/; vendorizei tudo numa pasta só.
- Correção: includes trocados para "tesselator.h" (única modificação feita na libtess2).

## #7 Export com fundo preto — RESOLVIDO (build-6)
- Causa: `CVMetalTextureCacheCreateTextureFromImage` falha com buffers do AVAssetReader que não são IOSurface.
- Correção: `Renderer.texture(from:)` cai para cópia CPU (`replace(region:)`). Teste de export confere azul do canto (156).
