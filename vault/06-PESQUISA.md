# 06-PESQUISA

Formato: data · pergunta · fontes · confirmou · NÃO confirmou

## 2026-12-07 · Runner do GitHub (Xcode/SDK)
- Fontes: https://github.blog/changelog/2026-10-16-xcode-27-runner-image-generally-available/ ; https://github.blog/changelog/2026-02-26-macos-26-is-now-generally-available-for-github-hosted-runners/ ; https://developer.apple.com/forums/thread/849096
- Confirmou: existe imagem com Xcode 27 (labels `xcode-27`, `xcode-27-xlarge`). macos-26 GA desde fev/2026.
- NÃO confirmou: para qual imagem `macos-latest` aponta hoje. Há relato de simuladores iOS 27 faltando no Xcode 27.
- 2026-12-07: `macos-latest` = Xcode 26.6 (visto no log). Compila para iOS 17+ sem problema; instala no iOS 27.
- Ação: workflow imprime `xcodebuild -version` e `xcrun simctl list runtimes`; testes usam o primeiro iPhone disponível (não fixo).

## 2026-12-07 · §6.3 Triangulação do texto
- Fontes: https://github.com/memononen/libtess2 ; https://lists.fedoraproject.org/archives/list/legal@lists.fedoraproject.org/message/B7UH6BMDAQT2AALLWAKEA7QPVJ4NPJBR/
- Confirmou: libtess2 = SGI Free Software License B v2.0, tratada como equivalente MIT/X11 (Fedora). Usada por Qt WebEngine, Flutter, Unity. Suporta regras de preenchimento (ODD, NONZERO...) e contornos que se cruzam: exatamente o que falta para fontes com contornos sobrepostos.
- earcut: precisa saber de antemão quem é furo e não lida bem com contornos que se cruzam → descartado como principal.

## 2026-12-07 · §6.2 Oclusão
- Fontes: https://developer.apple.com/documentation/vision/vngeneratepersonsegmentationrequest ; https://developer.apple.com/documentation/vision/generatepersonsegmentationrequest ; https://www.kodeco.com/29650263-person-segmentation-in-the-vision-framework?page=2 ; https://huggingface.co/apple/coreml-depth-anything-v2-small
- Confirmou: Vision tem segmentação de pessoas com níveis fast/balanced/accurate (accurate ~64x a resolução do fast); API nova `GeneratePersonSegmentationRequest` (iOS 18+). Depth Anything V2 Small em CoreML pela Apple, metadado apache-2.0, F16 ≈ 50 MB.
- NÃO confirmou: estabilidade temporal da máscara (nenhuma fonte). Custo por quadro no iPhone 15 Pro Max. Licença dos pesos originais do DA-V2 Small (só o metadado do repo da Apple).
- Plano: export offline usa `accurate` (tempo não é crítico) + suavização temporal própria; medir jitter no aparelho.

## 2026-12-07 · §6.1 Câmera 3D de vídeo existente (conhecimento técnico, sem fonte nova)
- José grava com a Câmera nativa, quer movimento → não dá para depender da Captura AR.
- Caminho escolhido em camadas:
  1. Tracking planar (homografia por quadro) + intrínsecos conhecidos (lente do iPhone 15 Pro Max) → decompõe em pose 6DOF da câmera relativa ao plano. Cobre o caso principal (nome na parede, câmera andando). Fase 2.
  2. Solve 3D geral (pontos KLT + matriz essencial + PnP + bundle adjustment, implementação própria) para objetos "no ar". Fase 2b, maior risco.
  3. Importar câmera do After Effects (3D Camera Tracker no PC) via script .jsx → fallback de qualidade máxima.
  4. Captura AR no app continua no roadmap (câmera exata + LiDAR), mas não é o fluxo principal.
- Riscos: estabilização da Câmera nativa distorce o quadro (não é pinhole puro); troca automática de lente (macro) no meio do vídeo; rolling shutter. Recomendação ao José: Modo Ação desligado, lente fixa, sem zoom durante o take.
- Ideia P2: iPhone 15 Pro Max grava vídeo espacial (estéreo, MV-HEVC) → profundidade por quadro. Não verificado.

## 2026-12-07 · §6.4 Renderer (decisão técnica)
- Metal próprio: controle total do render offline determinístico (renderiza em textura no tempo t, sem relógio), composição com vídeo e máscara no mesmo shader, MSAA. ModelIO carrega USDZ/OBJ para Metal mais tarde.
- RealityKit: render vinculado a ARView/relógio; render offline não é caminho documentado no iOS; composição com máscara por quadro difícil.
- SceneKit: excluído (descontinuado).

## 2026-12-07 · §6.5 Exportação (conhecimento técnico)
- AVAssetReader (BGRA, convertido para Rec.709) → Metal (CVMetalTextureCache) → AVAssetWriterInputPixelBufferAdaptor (H.264/HEVC) com o MESMO PTS de cada quadro de origem (lida com VFR) + áudio por passthrough.
- Câmera do iPhone 15 Pro grava HDR (HLG/Dolby Vision 10-bit) por padrão → Fase 1 exporta SDR Rec.709 (conversão do AVAssetReader). HDR fica para depois.
- Memória: um quadro por vez, autoreleasepool por quadro.

## §6.6 Projeto e sandbox
- PHPicker (vídeo) copia para Documents/Projects/<id>/; JSON `project.json` com `schemaVersion`. Undo por snapshots do struct (valor). Fontes: CTFontManagerRegisterFontsForURL (Fase 4).
