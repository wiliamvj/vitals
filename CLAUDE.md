# Vitals

Monitor de CPU, RAM e disco na barra de menus do macOS, com janela de limpeza de disco. SwiftUI, Swift Package, macOS 26+, Apple Silicon, sem App Sandbox. Converse em português.

## Build e entrega

- `make app` monta `.build/app/Vitals.app`. `make dmg` gera `dist/Vitals-<versão>.dmg`.
- **Mantenha só o `.dmg` da versão atual.** Ao entregar uma versão, copie o novo para `~/Documents/` e apague de lá o anterior. Em `dist/`, o `scripts/build.sh` já apaga os antigos depois que o novo é gerado.
- A cada entrega, aumente `CFBundleShortVersionString` e `CFBundleVersion` em `Resources/Info.plist`.
- Não deixe `Vitals.app` em `dist/` nem em outra pasta visível: ele aparece em dobro no Spotlight. Apague também os apps de teste.
- Quem instala em `/Applications` é o usuário.
- **Depois de subir a versão para o GitHub** (commit, tag e release com o `.dmg`), apague as builds com `make clean` (`.build/` e `dist/`). O `.dmg` da versão atual fica só em `~/Documents/`.

## Regras do código

- **Assinatura:** sem conta Apple, a assinatura muda a cada build. Não use `SMAppService.mainApp` para abrir no login (o macOS recusa a versão atualizada); use o LaunchAgent de `LoginItem.swift`. As permissões de disco também podem ter de ser dadas de novo após atualizar.
- **CPU:** não anime valores que mudam a cada leitura (já custou 10% de um núcleo). Com o popover fechado, atualize só o ícone. A casca é AppKit (`StatusItem`, `CleanupWindow`) e o SwiftUI só existe com uma janela aberta; não volte para `MenuBarExtra`, que gastava 4 vezes mais CPU parado. Trocar a imagem do ícone é a parte cara: só redesenhe quando a mudança for visível. `ps` só para processos de outros usuários, no máximo a cada 15 s. Nenhuma varredura de pastas roda sem o usuário pedir.
- **Troca de aba:** as três abas têm a mesma altura (`contentHeight` em `PopoverView`); mudar o tamanho da janela na troca faz o conteúdo pular. A gota e o anel são animados por Core Animation (`Motion.swift`); com `withAnimation`, cada troca custava dez vezes mais CPU.
- **Cores:** vermelho é só alerta (a partir de `Monitor.alertPercent`, 90% por padrão), risco ou exclusão; nunca a cor de um recurso. A animação de alerta fica só na barrinha do ícone (não no anel da janela), é opcional, curta e só na entrada.
- **Textos:** a chave é o texto em português. Todo texto novo entra em `Resources/pt-BR.lproj` e `Resources/en.lproj`.
- **Comandos externos:** use `Shell`. Ele fixa números em C e texto em UTF-8; sem isso, `ps` muda a vírgula e `du`/`lsof` corrompem acentos.
- **Comentários:** só para regra de negócio ou motivo não óbvio.

## Limpeza: apaga arquivos de verdade

- Nunca apague o que o git não ignora, o que está em uso ou o que fica fora da home. `CleanupRunner` confere tudo de novo na hora de apagar; mantenha isso.
- A única exceção à home são os apps sem uso: o `.app` direto em `/Applications` ou `~/Applications` vai sempre para a Lixeira (com a senha de administrador, se for do sistema), nunca é apagado. Apps da Apple e apps abertos ficam de fora.
- Os snapshots do Time Machine pedem senha de administrador e por isso ficam fora de "Recomendado" e "Tudo" (`CleanupItem.inPresets`).
- "Mover para a Lixeira" vem desmarcado. Marcado, uma falha ao mover nunca vira exclusão definitiva.
- O que pode ter dados do usuário é `.review` e não entra em "Recomendado" nem em "Tudo".
- Teste exclusões só numa home falsa (`CleanupScanner(home:)` e `CleanupRunner(home:)`). Na home real, apenas análise.

## Preferências do usuário

- Mostre um mockup antes de criar telas novas.
- Commits e PRs sem Co-Authored-By e sem menção ao Claude.
