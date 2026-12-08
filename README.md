# Editor 3D (iPhone)

Editor de vídeos com textos 3D no ambiente (estilo After Effects). Em construção: veja `vault/04-ROADMAP.md`.

## Instalar
1. Baixe o `Editor3D.ipa` do Release mais recente (aba Releases deste repositório).
2. Instale pelo SideStore / iloader com seu Apple ID (renove a cada 7 dias).

## Usar (Fase 1)
- **Novo projeto**: Galeria ou Arquivos. O vídeo é copiado para dentro do app.
- **Camadas**: + Texto, duplicar, apagar, mostrar/ocultar.
- **Texto**: conteúdo (várias linhas), fonte, alinhamento, tamanho, profundidade, espaçamento.
- **Posição**: X, Y, distância, giro nos 3 eixos, escala, tempo de entrada/saída. No vídeo: 1 dedo move, pinça escala, 2 dedos giram.
- **Aparência**: material (fosco, brilho, metal, neon), cor, opacidade.
- **Exportar**: mesma resolução e fps do original, áudio preservado. Salva na Galeria ou compartilha.

Código próprio de malha de texto (CoreText + libtess2), sem furos nas letras. Renderer Metal.
Licenças de terceiros: `ThirdParty/libtess2/LICENSE.txt`.
