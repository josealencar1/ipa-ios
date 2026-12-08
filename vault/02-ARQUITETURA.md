# 02-ARQUITETURA

> Status: RASCUNHO da Fase 0. Nada aqui está implementado. Será fechado após a pesquisa do §6.

## v1 atual (a ser substituída), lida em 2026-12-07
```
ARTexto3DApp → ContentView (SwiftUI) → ARViewContainer → ARController (441 linhas, tudo junto)
  ARController: ARSession ao vivo + RealityKit ARView + gestos + ReplayKit (grava tela)
  TextItem: pivot > root(yaw+escala) > animNode > model(MeshResource.generateText) + frame
```
Build: XcodeGen (`project.yml`) → xcodebuild sem assinatura → zip Payload → Release no GitHub.

## Proposta (provisória)
```
                ┌────────────── Projeto (JSON versionado, autosave, undo) ─────────────┐
Importar vídeo ─┤ Clip(s) + CameraTrack(pose/intrínsecos por quadro) + Layers + Keyframes│
Captura AR ─────┤ MaskTrack(pessoas por quadro) + DepthTrack(opcional)                 │
Câmera AE/Blender┘                                                                      │
                                     │
          ┌──────────────────────────┼──────────────────────────┐
          ▼                          ▼                          ▼
  Avaliador de tempo t       Gerador de malhas           Análise (offline)
  (keyframes, curvas,        (CoreText→CGPath→           Vision: pessoas, tracking
   animadores de texto)       triangulação→extrusão)     planar/pontos; profundidade
          │                          │                          │
          └──────────────► Renderer(t) ◄────────────────────────┘
                     vídeo de fundo + cena 3D com câmera(t) + máscara de oclusão(t)
                              │                       │
                         Preview (tempo real)    Export (AVAssetWriter, quadro a quadro)
```

## Módulos previstos
- `Core/Project`: modelo de dados Codable, versão de schema, undo/redo (pilha de comandos).
- `Core/Timeline`: tempo racional (CMTime), keyframes, curvas bezier, animadores de texto.
- `Media/Import`: PHPicker + document picker, normalização (rotação, VFR → tempo por quadro).
- `Media/Export`: AVAssetReader → render → AVAssetWriter (+ áudio passthrough).
- `Text/MeshBuilder`: pipeline próprio de malha de texto (sem `generateText`), cache por glifo.
- `Render`: decidir entre Metal próprio x RealityKit (ver 03-DECISOES, pendente).
- `Tracking`: Captura AR (ARKit grava vídeo+pose+intrínsecos+depth), planar/pontos (Vision), import de câmera externa.
- `Occlusion`: máscara de pessoas (Vision) com suavização temporal; profundidade opcional.
- `UI`: SwiftUI, viewport, timeline, inspetor, gizmos.
