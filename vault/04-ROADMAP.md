# 04-ROADMAP

Cada fase termina com um `.ipa` instalável e critérios de aceite verificados (ou declarados como não verificados).

| Fase | Conteúdo | Status |
|---|---|---|
| 0 Descoberta | ler repo, perguntas ao José, pesquisa §6, vault, arquitetura, resumo de 1 página com riscos | FEITA (2026-12-07) |
| 1 Núcleo | renderer + texto 3D sem furos + projeto/timeline básicos + importar vídeo + exportar com texto estático | FEITA (build-5/6, testes no simulador) |
| 2 Tracking e oclusão | Captura AR com pose, importar câmera externa, tracking planar, oclusão por pessoas, gizmos 3D | PARCIAL (build-8): tracking planar + oclusão por pessoas, testados com dados sintéticos; falta aceite com vídeo real. Captura AR, câmera externa e gizmos: pendentes |
| 3 Estilo AE | animadores de texto, keyframes e curvas, presets, materiais, sombras, motion blur, luz | PARCIAL (build-12): animadores, keyframes, curvas, presets, brilho, sombra projetada, desfoque, motion blur; falta luz e sombras 3D, mesclagem |
| 4 Assets | fontes, imagens, vídeos como planos, modelos 3D, shadow catcher | pendente |
| 5 Polimento | desempenho, bugs, templates, ponte AE | pendente |

## Fase 0 — checklist
- [x] Ler prompt e código atual
- [x] Criar vault
- [x] Diagnóstico dos 4 bugs da v1 (causa raiz provável)
- [x] Respostas do José (iPhone/LiDAR, espaço, vídeos exemplo)
- [x] Pesquisa §6.1 câmera 3D de vídeo existente
- [x] Pesquisa §6.2 oclusão
- [x] Pesquisa §6.3 malha de texto / triangulação
- [x] Pesquisa §6.4 renderer
- [x] Pesquisa §6.5 exportação
- [x] Pesquisa §6.6 projeto/sandbox/import
- [ ] Spike: confirmar Xcode/SDK do runner `macos-latest` e se compila para iOS 27
- [x] Fechar 02-ARQUITETURA e 03-DECISOES
- [x] Resumo de 1 página para o José

## Critérios de aceite das fases (do prompt)
- Fase 1: letras A B D O P Q R 8 @ & sem furo extra em 5 fontes; importa vídeo e exporta com texto, mesma resolução/fps, áudio preservado.
- Fase 2: vídeo de 10 s 1080p, nome na parede, pessoa passando: texto oculto pela pessoa em ≥90% dos quadros.
- Geral: exporta 4K sem fechar o app.
