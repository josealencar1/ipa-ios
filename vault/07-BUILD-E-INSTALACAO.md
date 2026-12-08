# 07-BUILD-E-INSTALAÇÃO

## Build (sem Mac)
- Push na `main` → workflow `.github/workflows/build.yml` ("Gerar IPA") no `macos-latest`.
- Passos: `brew install xcodegen` → `xcodegen generate` (lê `project.yml`) → `xcodebuild ... CODE_SIGNING_ALLOWED=NO` → zip `Payload/ARTexto3D.app` → `.ipa` → artifact + Release `build-N`.
- Ler resultado sem pedir ao José: `gh run list --limit 5` e `gh run view <id> --log-failed` (gh logado na conta do repo na máquina Windows do José).
- Repositório: github.com/josealencar1/ipa-ios (público). Clone local: `...\GitHub\3d EDITOR IOS\ipa-ios`.

## Instalação
- SideStore / iloader com Apple ID gratuito. Assinatura expira em 7 dias; máximo 3 apps.
- iPhone com iOS 27.
- O README da v1 ainda descreve Sideloadly: atualizar quando a v2 sair.

## Armadilhas
- Ambiguidade de nomes entre SwiftUI e RealityKit (`Material`). Qualificar sempre.
- Não dá para compilar localmente (Windows): revisar duas vezes antes do push.
- Sem entitlements pagos (iCloud, App Groups, Push, Associated Domains).
- Bundle id atual: `com.jose.artexto3d` (mudar para o v2 pode exigir reinstalar; decidir).
