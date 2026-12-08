# 03-DECISÕES

Formato: data · decisão · alternativas · motivo · status (vigente/provisória/revogada)

## 2026-12-07 · Memória do projeto na pasta `vault/` (não CLAUDE.md) · vigente
- Motivo: pedido explícito do José; versionado junto com o código.

## 2026-12-07 · Reescrever o núcleo da v1 · vigente
- Alternativas: evoluir o `ARController`.
- Motivo: v1 = AR ao vivo + gravação de tela. Produto = editor de vídeo existente com render offline. Código v1 removido (fica no histórico git, commit e711c40).

## 2026-12-07 · Renderer Metal próprio · vigente
- Alternativas: RealityKit (LowLevelMesh), SceneKit (excluído, descontinuado).
- Motivo: render offline determinístico (função pura de FrameDescription → imagem), composição com vídeo/máscara no mesmo passe, MSAA, controle total. Preview e export usam o MESMO `Renderer.encode`.

## 2026-12-07 · Malha de texto própria com libtess2 (regra NONZERO) · vigente
- Alternativas: `MeshResource.generateText` (causa dos furos), earcut (não lida com contornos que se cruzam).
- Motivo: fontes TrueType/OpenType usam nonzero; libtess2 resolve sobreposição e contraformas. Licença SGI-B 2.0 (≈MIT). Fonte vendorizada em `ThirdParty/libtess2` (commit upstream 8dbd648).
- Tampas: TESS_POLYGONS. Laterais: TESS_BOUNDARY_CONTOURS (contornos já sem sobreposição). Normais laterais suavizadas abaixo de 35°.

## 2026-12-07 · Câmera 3D do vídeo importado: planar primeiro, solve 3D depois, AE como ponte · vigente
- José grava com a Câmera nativa, em movimento, e quer nível "absurdo". Captura AR não é o fluxo principal.
- Ordem: (1) tracking planar + intrínsecos conhecidos → pose 6DOF; (2) solve 3D próprio (KLT + essencial + PnP + bundle adjustment); (3) import de câmera do After Effects (.jsx). Ver 06-PESQUISA §6.1.

## 2026-12-07 · Export SDR Rec.709, H.264/HEVC em .mp4, mesmo PTS da origem · vigente (Fase 1)
- HDR (HLG/Dolby Vision do iPhone) convertido para SDR na leitura. HDR de saída fica para depois.
- Bitrate: pixels × fps × 0,15 (HEVC) ou 0,25 (H.264). 1080p30 ≈ 9,3 / 15,5 Mbps.

## 2026-12-07 · iOS mínimo 17.0, Swift 5 language mode · vigente
- Motivo: APIs SwiftUI (MagnifyGesture/RotateGesture, onChange novo), Vision de instâncias. iPhone do José está no 27. Swift 5 mode evita erros de concorrência estrita compilando às cegas.

## 2026-12-07 · Manter bundle id `com.jose.artexto3d` · vigente
- Motivo: v2 substitui a v1 no iPhone sem gastar outra das 3 vagas do Apple ID gratuito. Nome exibido: "Editor 3D".

## 2026-12-07 · Testes automáticos no simulador do Actions · vigente
- `GlyphCoverageTests`: compara pixel a pixel o preenchimento oficial do glifo com nossos triângulos (10 fontes, 14 caracteres, limite 3%).
- `ExportTests`: gera vídeo sintético, exporta com texto, confere tamanho, nº de quadros, texto visível e fundo preservado.
- Job de teste separado: falha de teste não bloqueia o .ipa, mas precisa ser corrigida.

## 2026-12-08 · Rastreamento de câmera por superfície (planar) · vigente
- Decisão: o usuário marca 4 cantos numa superfície (piso/parede/mesa); KLT piramidal próprio (Shi-Tomasi, ida e volta) + RANSAC de homografia por par de quadros, encadeado a partir do quadro de referência (para frente e para trás). Pessoas (máscara) ficam fora dos pontos.
- Câmera: lente conhecida (CameraSettings, 26 mm padrão); para cada normal candidata, K⁻¹HK deve ser R + t·nᵀ; busca em grade + refino; prior leve de "retângulo" desempata quando a câmera quase não anda. Mundo = câmera do quadro de referência (texto já posicionado não muda nesse quadro). Distância da superfície é ajustável sem rastrear de novo (t escala com d); lente exige recálculo, mas usa as homografias guardadas.
- Alternativas: Vision VNHomographicImageRegistration (global, não restringe à superfície), SfM completo (fica para depois), importar câmera do AE (depois).
- Limite conhecido: deriva por encadeamento em clipes longos; sem correção de rolling shutter; superfície precisa de textura.

## 2026-12-08 · Oclusão por pessoas · vigente
- VNGeneratePersonSegmentationRequest (.accurate) em todos os quadros, reamostrado para orientação de exibição (lado maior 384), suavização temporal 1-2-1, cache `people.mask` na pasta do projeto. Shader multiplica a opacidade por 1 − smoothstep(0,35; 0,65; máscara) nas camadas marcadas "atrás das pessoas". Mesmo caminho no preview e no export.

## Dependências (todas permissivas)
| Lib | Licença | Onde |
|---|---|---|
| libtess2 | SGI Free Software License B 2.0 (≈MIT) | ThirdParty/libtess2 (LICENSE.txt vai junto no app) |

## Pendentes
- Formato do arquivo de câmera importada do AE — Fase 2.

## Efeitos por camada (2026-12-08)
- Camada com efeito é desenhada num quadro próprio RGBA16F (MSAA), processada e composta por cima. Camadas sem efeito continuam no passe direto com profundidade.
- Consequência aceita: camada com efeito fica sempre na frente das camadas sem efeito (não se cruzam em 3D). Avisado na UI.
- Desfoque gaussiano próprio em shader (separável, com reduções pela metade para raios grandes). Não usei MetalPerformanceShaders para não depender do suporte no simulador e manter o resultado igual em toda GPU.
- Tamanhos em px de referência 1080p (lado menor), escalados pela resolução do alvo: preview e export 4K iguais.
- Sombra e brilho saem da camada já desfocada; máscara de pessoas aplicada na composição (sombra e brilho também ficam atrás da pessoa).
- Desfoque de movimento: N subquadros dentro do obturador (centrado, 180° padrão), média em RGBA16F. Inclui o movimento da câmera rastreada.
- Ícone do app: minimalista, "T" branco extrudado em azul do sistema (#0A84FF) sobre quase preto (#0B0B0E). Gerado por script (Pillow), arte original; José pediu "minimalista e impactante" depois de recusar a 1ª versão (gradiente + grade).


## Legendas (2026-12-08)
- Desenho 2D por Core Graphics (contornos de glifo via CoreText) numa faixa do quadro, enviado como textura e composto por cima de tudo. Alternativa (malha 3D do texto) descartada: contorno, caixa e destaque por palavra ficam bem mais fáceis e nítidos em 2D.
- Legendas guardadas como blocos com palavras e tempos (Project.captions, opcional p/ projetos antigos). Reorganizar com outro limite junta todas as palavras e divide de novo: correções no texto são mantidas.
- Regra pt-BR padrão: conjunções (e, mas, ou, que…) começam o próximo bloco; artigos/preposições junto da próxima palavra é opcional (desligado) para bater com o exemplo do José.
- Transcrição só no aparelho (requiresOnDeviceRecognition / SpeechTranscriber local). Sem servidor. Permissão NSSpeechRecognitionUsageDescription (não é entitlement pago).
