# 01-VISÃO

## Objetivo
Editor de vídeo para iPhone com camada 3D: importa um vídeo existente, resolve (ou importa) a câmera 3D, o usuário coloca textos, imagens e modelos 3D no ambiente, anima no estilo After Effects e exporta em alta qualidade com oclusão realista (texto atrás de pessoas).

## Usuário e uso real
- José: edita vídeos para redes sociais, usa After Effects no PC. Quer o mesmo fluxo no iPhone.
- Caso típico: nome/título 3D fixado numa parede de um vídeo já gravado, pessoa passa na frente e o texto fica atrás dela.
- Fala português, não é programador iOS: pedidos a ele sempre em passos numerados curtos.

## Princípios
1. Editor de vídeo existente, não gravador de tela.
2. Render offline determinístico: export = quadro a quadro, mesma resolução/fps do original.
3. Tudo no aparelho, sem servidor, sem telemetria.
4. Só Apple ID gratuito: nenhum entitlement pago.
5. Dependências só MIT/BSD/Apache/zlib.
6. Honestidade: separar "verificado" de "só escrito". Sem Mac: compila só no GitHub Actions.
7. Retrato primeiro, uso com uma mão, pt-BR.

## Fora do escopo (por enquanto)
- Tracking 3D perfeito de qualquer vídeo no aparelho (ver 06-PESQUISA quando pesquisado).
- Colaboração, nuvem, contas.
