<p align="center">
  <img src="docs/hero.png" alt="Vitals: monitor de CPU, RAM e disco na barra de menus do macOS" width="100%">
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-26%2B-0b0d17?logo=apple&logoColor=white" alt="macOS 26 ou mais novo">
  <img src="https://img.shields.io/badge/Apple%20Silicon-arm64-3b82f6" alt="Apple Silicon">
  <img src="https://img.shields.io/badge/SwiftUI-Liquid%20Glass-a855f7?logo=swift&logoColor=white" alt="SwiftUI com Liquid Glass">
  <img src="https://img.shields.io/badge/depend%C3%AAncias-0-22c55e" alt="Zero dependências">
</p>

<p align="center">
  <b>Três barrinhas mostram como está o seu Mac. Um clique mostra quem está pesando.<br>
  Outro libera espaço, sem apagar o que está versionado no git.</b>
</p>

<p align="center">
  <a href="https://github.com/wiliamvj/vitals/releases/latest"><img src="https://img.shields.io/badge/Baixar-.dmg-3b82f6?style=for-the-badge&logo=apple&logoColor=white" alt="Baixar o Vitals"></a>
</p>

<p align="center">
  <a href="#o-que-ele-mostra">O que ele mostra</a> ·
  <a href="#alertas">Alertas</a> ·
  <a href="#limpeza">Limpeza</a> ·
  <a href="#instalação">Instalação</a> ·
  <a href="#desenvolvimento">Desenvolvimento</a>
</p>

---

## O que ele mostra

<img src="docs/abas.png" alt="As abas CPU, RAM e Disco" width="100%">

| | |
|---|---|
| 🔵 **CPU** | Uso total, carga média e os 5 apps que mais consomem. |
| 🟢 **RAM** | A mesma conta do Monitor de Atividade, com swap e os 5 maiores apps. |
| 🟣 **Disco** | Usado, livre, leitura e escrita em tempo real e as suas 3 maiores pastas. |

- **Encerre um app travado dali mesmo.** O Vitals pede para o app fechar. Se ele não sair em 5 segundos, aparece **Forçar encerramento**. Processos do sistema ficam com cadeado.
- **Processos agrupados por app.** As dezenas de processos de um navegador viram uma linha só.
- **Leve.** Parado na barra de menus, atualizando a cada 5 segundos, usa cerca de 0,3% de um núcleo e 15 MB de memória ao abrir (uns 45 MB depois de usar as janelas, sem crescer com o uso), nas medições. Com a tela apagada, ele pausa.
- **Você escolhe o ritmo:** a cada 2, 5, 10, 30 ou 60 segundos.
- **Em português e inglês**, conforme o idioma do Mac.

## Alertas

<p align="center">
  <img src="docs/alerta.gif" alt="A barra do disco pisca e fica vermelha ao passar de 90%" width="520">
</p>

Ao bater o limite, a barrinha do recurso pisca e fica vermelha até o valor cair. O limite vai de 50% a 95% (padrão: 90%), e dá para desligar a animação.

## Limpeza

<p align="center">
  <img src="docs/limpeza.png" alt="Janela de limpeza com itens agrupados e o espaço que cada um libera" width="720">
</p>

O botão **Analisar**, na aba Disco, procura na sua pasta pessoal o que dá para liberar. A análise só lê, e nada é apagado antes de você confirmar.

| Grupo | O que entra |
|---|---|
| **Apps** | Caches de apps fechados, Lixeira, VM do Claude Desktop |
| **Apps sem uso** | Apps que você não abre há 30, 60 ou 90 dias (você escolhe), junto com os dados deles |
| **Restos de apps removidos** | Preferências, caches e dados de apps que já não estão instalados |
| **iCloud** | A cópia local que o macOS deixa ao desligar o iCloud Drive |
| **Sistema** | Snapshots locais do Time Machine, que guardam o que você apagou por até 24 h |
| **Desenvolvimento** | Xcode, simuladores, Android, Gradle, Go, npm, pnpm, bun, Flutter, Homebrew, `~/.cache` |
| **Docker** | Imagens, cache de build, containers parados e volumes sem uso |
| **Projetos** | `node_modules`, `.next`, `dist`, `build`, `target`, `Pods`, `.venv` e outros |

Cada item diz o que acontece depois:

- 🟢 **Recria sozinho:** é o que o botão **Recomendado** seleciona.
- 🟠 **Baixa de novo:** entra no botão **Tudo**.
- 🔴 **Confira antes:** pode ter dados seus, como volumes do Docker. Só entra se você marcar.

### O que ele protege

- **Seu código:** pastas de projeto versionadas no git ficam bloqueadas. Nomes genéricos, como `dist` e `build`, só são liberados quando o git os ignora; fora de um repositório, viram **Confira antes**.
- **O que está em uso:** arquivos abertos e caches de apps abertos ficam de fora.
- **O que está fora da sua pasta pessoal:** pastas alcançadas por links simbólicos não são apagadas. Um app sem uso, que fica em Aplicativos, sempre vai para a Lixeira; apps da Apple e apps abertos ficam bloqueados.
- **Seus arquivos:** apps sem uso, restos de apps e cópias do iCloud são **Confira antes**. As cópias do iCloud têm o botão **Mostrar**, para conferir no Finder.
- **Mudanças de última hora:** essas condições são conferidas de novo na hora de apagar.

Quer poder voltar atrás? Marque **Mover para a Lixeira em vez de apagar**. Docker, Homebrew, pnpm e simuladores são limpos por comandos próprios e, com a própria Lixeira, continuam sendo apagados direto. A confirmação avisa quais são.

## Instalação

Precisa de um Mac com Apple Silicon e macOS 26 ou mais novo.

1. Baixe o `.dmg` da [versão mais recente](https://github.com/wiliamvj/vitals/releases/latest).
2. Arraste o **Vitals** para **Aplicativos** e abra. Ele aparece na barra de menus, não no Dock.

> [!NOTE]
> O app não é notarizado pela Apple. Se o macOS bloquear a abertura, vá em **Ajustes > Privacidade e Segurança** e clique em **Abrir Mesmo Assim**.

Para compilar você mesmo, com as ferramentas da Apple e Swift 6.2 ou mais novo (`xcode-select --install`):

```bash
git clone https://github.com/wiliamvj/vitals.git
cd vitals
make dmg
open dist/Vitals-*.dmg
```

**Acesso Total ao Disco** é opcional. Sem ele, Documentos, Downloads, Filmes e dados de outros apps ficam fora do cálculo das maiores pastas, e a Lixeira não pode ser esvaziada pelo Vitals.

## Privacidade

O Vitals não tem código de rede, conta nem telemetria. As medições ficam no seu Mac.

## Desenvolvimento

```bash
make app     # .build/app/Vitals.app
make dmg     # dist/Vitals-<versão>.dmg
make clean   # apaga .build e dist
```

É um Swift Package sem dependências externas:

| Arquivo | Papel |
|---|---|
| `VitalsApp.swift`, `StatusItem.swift`, `CleanupWindow.swift` | Início do app, ícone da barra de menus e janelas |
| `Monitor.swift` | Ciclo de leitura, alertas e encerramento de apps |
| `SystemMetrics.swift`, `ProcessSampler.swift` | Métricas do sistema e uso por app |
| `CleanupScanner.swift` | O que pode ser limpo e as regras do git |
| `CleanupRunner.swift` | Exclusão, com todas as conferências de segurança |
| `PopoverView.swift`, `CleanupView.swift`, `Components.swift` | Interface |
| `Motion.swift` | Animação da gota de vidro e do anel |

**Traduções:** os textos ficam em `Resources/<idioma>.lproj`, e a chave é o texto em português.

**Assinar e notarizar**, com uma conta Apple Developer:

```bash
xcrun notarytool store-credentials vitals   # só na primeira vez
SIGN_ID="Developer ID Application: Nome (TEAMID)" NOTARY_PROFILE=vitals make dmg
```

---

<p align="center"><sub>As imagens usam as telas reais do app com dados de demonstração.</sub></p>
