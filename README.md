# Texto 3D AR (iPhone)

App nativo (ARKit + RealityKit) pra colocar textos 3D em paredes e no chão, editar e gravar vídeo.

## Como instalar (tudo grátis, só com PC Windows)

### 1. Compilar na nuvem (GitHub)
1. Entre em github.com e crie um repositório **público** novo (ex.: `texto3d`).
2. Clique em **uploading an existing file**.
3. Arraste TODO o conteúdo desta pasta (inclusive a pasta `.github`, `Sources`, `project.yml`).
4. Clique em **Commit changes**.
5. Vá na aba **Actions**. O "Gerar IPA" roda sozinho (uns 5 a 10 min). Se não rodar, clique em *Gerar IPA* > *Run workflow*.
6. Quando ficar verde, abra a execução e baixe o artefato **ARTexto3D-ipa** (vem num .zip; extraia pra pegar o `ARTexto3D.ipa`).

Se o build falhar (vermelho), abra o log, copie a mensagem de erro e me mande.

### 2. Instalar no iPhone pelo PC
1. Instale o **iTunes** e o **iCloud** baixando do site da Apple (não da Microsoft Store).
2. Instale o **Sideloadly** (sideloadly.io).
3. No iPhone: Ajustes > Privacidade e Segurança > **Modo Desenvolvedor** (ligar e reiniciar).
4. Ligue o iPhone no PC por cabo e toque em "Confiar".
5. No Sideloadly: arraste o `.ipa`, digite seu Apple ID e clique em **Start**.
6. No iPhone: Ajustes > Geral > VPN e Gerenciamento de Dispositivo > confie no seu Apple ID.

Com Apple ID grátis o app expira em **7 dias**: é só repetir o passo 2 (os textos não ficam salvos, mas o app volta igual).

## Como usar
- **+ Texto**: coloca um texto 3D no centro da tela, na parede ou chão que você estiver apontando.
- **Tocar no texto**: seleciona e abre o editor (texto, fonte, cor, material, animação, tamanho, profundidade, giro).
- **Arrastar**: move o texto pela parede. **Pinça**: tamanho. **Girar com 2 dedos**: gira o texto.
- **Gravar**: esconde os botões e grava a tela. Pra parar: **toque 2x com 2 dedos**. Depois salve na galeria.
- Em iPhones com LiDAR (Pro), o texto some atrás de objetos (oclusão) e a fixação é mais precisa.
