# 09-MAPA-AFTER-EFFECTS — o que do AE existe no app

Fonte: manual do After Effects (helpx.adobe.com/after-effects/using/animating-text.html, keyframe/graph editor, layer timing), consultado em 2026-12-07.
Status: ✅ feito (compila + teste automático) · 🟡 feito, só verificado por leitura/compilação · ⏳ planejado (fase) · ❌ fora do escopo.

## Timeline e tempo
| Recurso AE | Status | Onde |
|---|---|---|
| Régua de tempo + cursor (arrastar = scrub) | 🟡 | UI/Timeline.swift `RulerView` |
| Navegador de tempo (janela visível) | 🟡 | `NavigatorBar` |
| Zoom da timeline (pinça, +/−, encaixar) | 🟡 | `TimelinePanel.setZoom/fit` |
| Barra da camada: mover com keyframes | ✅ | `EditorModel.shiftLayer` (teste: editAllTracks) |
| Aparar entrada/saída arrastando a ponta | 🟡 | `trimIn/trimOut` |
| Alt+[ / Alt+] (entrada/saída no cursor) | 🟡 | menu de camada |
| Dividir camada (Ctrl+Shift+D) | 🟡 | `splitSelected` |
| Ordem das camadas, duplicar, apagar, olho | 🟡 | menu de camada |
| Avançar/voltar 1 quadro, ir ao keyframe anterior/seguinte | 🟡 | `TransportBar`, `jumpToKey` |
| Mostrar só propriedades animadas (tecla U) | 🟡 | botão de filtro |
| Keyframes caem em quadros inteiros | ✅ | `EditorModel.snap` |

## Keyframes
| Recurso AE | Status | Onde |
|---|---|---|
| Cronômetro (liga/desliga animação) | ✅ | `Track.toggleAnimation` |
| Mudar valor com cronômetro ligado = keyframe automático | ✅ | `Track.setValue` |
| Adicionar/remover keyframe no cursor | ✅ | `toggleKey` |
| Arrastar keyframe no tempo | ✅ | `moveKey` |
| Seleção múltipla, apagar selecionados | 🟡 | `selectKey(additive:)`, `deleteSelectedKeys` |
| Linear / Easy Ease (F9) / Ease In / Ease Out / Hold | ✅ | `EasePreset` |
| Graph Editor (curva com alças) | 🟡 | UI/CurveEditor.swift (forma normalizada cubic-bezier) |
| Overshoot/antecipação (alça além de 0–1) | ✅ | `easeOutY/easeInY` |
| Ícones losango/círculo/quadrado por tipo | 🟡 | `KeyDiamond` |
| Copiar/colar keyframes | ⏳ F3 | |
| Roving keyframes, separar dimensões, caminho de movimento espacial | ⏳ F3 | |
| Expressões livres | ❌ (só wiggle) | |

## Transformar (por camada)
| Recurso AE | Status |
|---|---|
| Ancoragem, Posição XYZ, Escala XYZ (%), Rotação XYZ, Opacidade (%) | ✅ animáveis |
| wiggle(freq, amp) com semente | 🟡 |
| Camada 3D com câmera do vídeo | 🟡 câmera fixa; tracking na F2 |

## Texto
| Recurso AE | Status |
|---|---|
| Fonte, tamanho, tracking, entrelinha, alinhamento | ✅ (estáticos: mudam a malha) |
| Extrusão 3D animável, cor animável, material | ✅ |
| Animadores: Posição, Escala, Rotação, Opacidade, Cor, Tracking | ✅ |
| Seletor de intervalo: Início, Fim, Deslocamento, Quantidade | ✅ |
| Baseado em: letras, palavras, linhas | ✅ (letras sem espaços: ⏳) |
| Formas: quadrado, rampa ↑/↓, triângulo, redondo, suave; suavidade | ✅ |
| Ordem aleatória com semente | ✅ |
| Seletor wiggly / por expressão | ⏳ F3 |
| Texto em caminho | ⏳ F4 |

## Presets
23 presets (inclui Desfocado entrando/Desfocar saindo) que viram keyframes/animadores visíveis e editáveis na timeline (entrada, saída, ênfase). ✅ teste: todos criam keyframes; Surgir e Máquina de escrever conferidos por valor.

## Efeitos e render
| Recurso AE | Status |
|---|---|
| Glow, Sombra projetada, Desfoque, Desfoque de movimento | ✅ animáveis, teste de render (EffectsTests) |
| Modos de mesclagem, máscaras, track matte | ⏳ F3 |
| Oclusão atrás de pessoas (Roto automático) | 🟡 Vision + cache + shader (testado com máscara sintética) |
| Camera tracker 3D | 🟡 planar por superfície (testado com plano sintético); SfM completo ⏳ |
| Export H.264/HEVC no tamanho/fps do original, com áudio | ✅ simulador |
