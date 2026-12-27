# Pedro Tripper 🏍️

Aplicativo iOS pessoal do Pedro para mostrar navegação no visor **Tripper Pod**
da Royal Enfield Shotgun 650, sem assinatura. Feito para uso próprio.

> ⚠️ **Segurança:** nunca mexa no celular pilotando. Configure o destino e a
> conexão com a moto parada. Este é um projeto independente, sem afiliação
> com a Royal Enfield.

## O que o app faz

- **Conexão BLE** com o Pod (anuncia como `RE_DISP`): busca, conexão, PIN de
  6 dígitos no primeiro pareamento, reconexão automática e volta ao relógio
  nativo do Pod.
- **Navegação própria** com MapKit (Apple Maps): busca de destino, rota de
  carro/moto, instrução atual, distância até a manobra, próxima manobra e
  linha inferior configurável (distância total, hora de chegada ou tempo
  restante) — tudo espelhado no visor da moto.
- **Tela "só a linha da rota"** no celular: fundo escuro, apenas a linha do
  caminho a seguir (sem ruas nem mapa inteiro), rumo sempre para cima,
  próxima manobra, velocidade e distância restante. O Pod original não
  desenha linhas livres, então essa vista vive no celular; o Pod segue
  mostrando seta e distância em paralelo.
- **Bússola** no Pod quando não há rota (rumo do GPS, setores de 45°).
- **Modo noturno** automático (18h–6h) ou manual.
- Funciona com a tela bloqueada (background modes de Bluetooth e localização).

## Como funciona por dentro

O Tripper Pod não entende mapas: ele só desenha setas e números pré-definidos
que o celular envia por Bluetooth LE em pacotes de 20 bytes com CRC-16.
O app fala esse protocolo diretamente:

- Papel **central**: conecta no Pod e escreve os pacotes
  (serviço `01FF0100-…`, característica `01FF0101-…`, write without response).
- Papel **peripheral**: hospeda o mesmo serviço para receber as respostas
  que o Pod escreve de volta.
- Keepalive a cada ~2 s e reenvio da tela a cada ~2 s, porque o firmware do
  Pod encerra o link após ~5 s sem pacotes.

### Créditos

A implementação foi escrita a partir da documentação pública de
interoperabilidade `docs/PROTOCOL.md` do projeto
[WazeTripper](https://github.com/jnsdias/wazetripper) (licença Apache-2.0),
que descreve o protocolo BLE do Tripper Pod observado em hardware real.
Nenhum código-fonte de terceiros foi copiado; os ícones de manobra e o
formato dos pacotes seguem aquela documentação.

## Estrutura

```
PedroTripper/
├── .github/workflows/
│   └── build-unsigned-ipa.yml   # compila na nuvem (sem Mac) e gera o .ipa
├── project.yml                  # projeto para XcodeGen
├── tools/
│   └── verify_protocol.py       # testes do protocolo (CRC e pacotes)
└── PedroTripper/
    ├── PedroTripperApp.swift
    ├── Info.plist               # permissões (pt-BR) e background modes
    ├── Models/
    │   ├── TripperProtocol.swift    # pacotes, CRC, ícones, bússola
    │   └── ManeuverMapper.swift     # instrução do MapKit → ícone do Pod
    ├── Bluetooth/
    │   └── TripperBluetoothManager.swift  # central + peripheral, handshake
    ├── Navigation/
    │   ├── LocationManager.swift    # GPS e rumo
    │   └── RouteManager.swift       # busca, rota e passos (MapKit)
    └── Views/
        └── ContentView.swift        # abas Conexão e Navegação, tela do PIN
```

## Verificação do protocolo (sem Xcode)

```bash
python3 tools/verify_protocol.py
```

Confere o CRC e os pacotes fixos documentados
(`HANDSHAKE_SHOW_PIN` termina em `50 A7`, `HANDSHAKE_RESUME` em `40 45`,
`PING_FW` em `45 D9`), a codificação de distância, um pacote de navegação
de exemplo e os setores da bússola. **Isso valida a lógica do protocolo,
mas não substitui compilar no Xcode nem testar na moto.**

## Como compilar e instalar no iPhone

Há dois caminhos: **com um Mac** (esta seção) ou **sem Mac**, compilando na
nuvem e instalando com SideStore (seção
[“Sem Mac: compilar na nuvem e instalar com SideStore”](#sem-mac-compilar-na-nuvem-e-instalar-com-sidestore)
logo abaixo). Compilar localmente exige **um Mac com Xcode** (grátis na App
Store do Mac); não há como compilar app iOS no Windows/Linux nem direto no
iPhone.

### Opção A — com XcodeGen (recomendada)

```bash
brew install xcodegen
cd PedroTripper
xcodegen generate
open PedroTripper.xcodeproj
```

### Opção B — manual, sem XcodeGen

1. No Xcode: **File → New → Project → iOS → App**, nome `PedroTripper`,
   interface SwiftUI, linguagem Swift.
2. Apague os arquivos de exemplo gerados e arraste para dentro do projeto
   as pastas `Models`, `Bluetooth`, `Navigation`, `Views` e os arquivos
   `PedroTripperApp.swift` e `Info.plist` desta pasta.
3. Em **Signing & Capabilities**, escolha seu time (Apple ID) e um
   *Bundle Identifier* único, ex.: `br.pedro.PedroTripper`.
4. Em **Info**, aponte o *Info.plist File* para o `Info.plist` incluído
   (ele já traz as permissões de Bluetooth/localização e os background
   modes `bluetooth-central`, `bluetooth-peripheral` e `location`).

### Instalação no aparelho

1. Conecte o iPhone no Mac por cabo, selecione o aparelho no topo do Xcode
   e aperte **▶ Run**.
2. Na primeira vez, o iPhone pede para confiar no desenvolvedor:
   **Ajustes → Geral → VPN e Gerenciamento de Dispositivo → seu Apple ID →
   Confiar**.

### Conta gratuita x conta de desenvolvedor

| | Apple ID gratuito | Apple Developer Program (US$ 99/ano) |
|---|---|---|
| Instalar no seu iPhone | ✅ | ✅ |
| Validade do app instalado | **7 dias** (depois precisa reinstalar pelo Xcode) | **1 ano** |
| TestFlight | ❌ | ✅ |
| Publicar na App Store | ❌ | ✅ |

Para uso pessoal, a conta gratuita funciona — só exige plugar no Mac e
rodar de novo uma vez por semana. Se cansar disso, a conta paga resolve.

## Sem Mac: compilar na nuvem e instalar com SideStore

Sem Mac, o caminho é: o **GitHub Actions** compila o app em um Mac da nuvem
e gera um arquivo `.ipa` sem assinatura; depois o **SideStore** assina esse
`.ipa` com a sua conta Apple gratuita e instala no seu iPhone.

> 🔐 **Segurança primeiro:** nunca digite a senha da sua conta Apple em
> sites de terceiros, páginas que prometem “instalar sem computador” ou
> links recebidos por mensagem. Use só ferramentas oficiais ou conhecidas
> (GitHub, SideStore/AltStore nos sites oficiais) e, quando uma ferramenta
> pedir sua conta Apple, prefira usar uma **senha específica de app**
> (gerada em appleid.apple.com) em vez da senha principal. Nenhum passo
> deste guia pede para você enviar código, senha ou o `.ipa` para
> desconhecidos.

### Passo 1 — Subir o código para o GitHub

1. Crie uma conta gratuita em [github.com](https://github.com), se ainda
   não tiver.
2. Crie um repositório novo (ex.: `PedroTripper`) e envie **todo o conteúdo
   desta pasta**, incluindo a pasta oculta `.github` — é ela que contém a
   receita de compilação
   (`.github/workflows/build-unsigned-ipa.yml`). Pelo site do GitHub dá
   para arrastar os arquivos em **Add file → Upload files**; se a pasta
   `.github` não subir pelo arrastar-e-soltar, crie o arquivo manualmente
   em **Add file → Create new file**, nomeando-o
   `.github/workflows/build-unsigned-ipa.yml` e colando o conteúdo.
3. **Público ou privado?** Em repositório **público**, os minutos de
   compilação em Mac no GitHub Actions são **gratuitos**. Em repositório
   **privado**, eles consomem a cota mensal gratuita da sua conta (e os
   minutos de Mac contam multiplicados), podendo acabar rápido. Este
   código não contém senhas nem dados pessoais, então público é o caminho
   mais simples — mas a escolha é sua.

### Passo 2 — Compilar e baixar o `.ipa`

1. No repositório, abra a aba **Actions**. Se o GitHub pedir para habilitar
   os workflows, confirme.
2. Escolha **“Build PedroTripper (IPA sem assinatura)”** e clique em
   **Run workflow** (ele também roda sozinho a cada push).
3. Espere a execução terminar com o ✅ verde, abra a execução e baixe o
   artifact **`PedroTripper-unsigned-ipa`** — dentro dele está o arquivo
   `PedroTripper-unsigned.ipa`. Salve-o no iPhone (Arquivos/iCloud Drive)
   ou em um computador para transferir depois.
4. Se a compilação falhar, abra o passo com ❌ e leia o erro: como o código
   nunca foi compilado em um Xcode de verdade, podem aparecer ajustes
   pequenos a fazer — o log mostra exatamente onde.

### Passo 3 — Instalar com SideStore (conta Apple gratuita)

O [SideStore](https://sidestore.io) é uma ferramenta conhecida que assina
apps com a sua conta Apple gratuita, do mesmo jeito que o Xcode faria.

1. **Configuração inicial (uma única vez):** instalar o SideStore no
   iPhone exige, na primeira vez, um **computador Windows ou Linux**
   (não precisa ser Mac) rodando a ferramenta oficial de instalação dele,
   com o iPhone conectado por cabo. Siga o guia oficial em
   [docs.sidestore.io](https://docs.sidestore.io). Sem nenhum computador,
   essa etapa inicial não tem como ser feita com segurança — desconfie de
   qualquer site que prometa o contrário.
2. Com o SideStore instalado, entre nele com a sua conta Apple
   (de preferência com senha específica de app) e instale o arquivo
   `PedroTripper-unsigned.ipa` baixado no Passo 2.
3. **Renovação semanal:** com conta gratuita, o app vale por **7 dias**.
   A boa notícia: o SideStore **renova no próprio iPhone**, sem
   computador, desde que esteja na mesma rede Wi-Fi configurada na
   instalação (ele usa uma VPN local só para isso). É só abrir o SideStore
   e tocar em renovar antes de vencer — ou deixar a renovação automática
   ligada. Se vencer, o app só para de abrir até renovar; seus dados não
   somem.
4. **Limite de 3 apps:** conta gratuita permite no máximo **3 apps**
   instalados desse jeito ao mesmo tempo (o próprio SideStore conta como
   um). Para este projeto, sobra espaço.

### Alternativa paga: Apple Developer + TestFlight

Se a renovação semanal cansar, a alternativa oficial é o **Apple
Developer Program (US$ 99/ano)**. Com ele, o app pode ser distribuído pelo
**TestFlight** (o app de testes oficial da Apple) e fica válido por até
**90 dias** por versão, sem renovação semanal e sem limite de 3 apps —
e ainda abre a porta para publicar na App Store um dia. A compilação
continua podendo ser feita na nuvem pelo GitHub Actions; muda só a forma
de assinar e entregar o app.

## Como testar com a moto (parada!)

1. Ligue a ignição. O Pod anuncia por pouco tempo (~30 s); se demorar,
   desligue e ligue de novo.
2. No app, aba **Conexão → Procurar Tripper Pod** e toque no `RE_DISP`.
3. Na primeira vez, o visor mostra um **PIN de 6 dígitos**: digite no app.
4. Conectado, o relógio do Pod deve acertar a hora sozinho.
5. Sem rota e com a bússola ligada, ande alguns metros com a moto desligada
   (empurrando) ou gire a moto para ver a seta mudar de direção.
6. Aba **Navegação**: busque um destino perto, inicie a rota e confira se o
   visor mostra a seta, a distância e a linha inferior.
7. Teste **Voltar ao relógio do Pod** e a reconexão automática desligando e
   ligando a ignição.
8. Só depois de tudo funcionar parado, faça um trajeto curto e conhecido,
   sem tocar no celular em movimento.

## Limitações conhecidas

- **Nunca foi testado em hardware real** — foi escrito a partir da
  documentação do protocolo. Ícones de manobra e o handshake seguem valores
  marcados como confirmados/prováveis na documentação, mas a Shotgun 650 do
  Pedro é o primeiro teste de verdade.
- A navegação usa o **Apple Maps (MapKit)**: no iPhone não dá para ler as
  notificações do Waze/Google Maps como os apps de Android fazem.
- O tipo de manobra é inferido do texto da instrução (o MapKit não expõe o
  tipo); instruções incomuns podem cair no ícone "siga reto".
- Sem radar, sem mapas offline e sem recálculo automático de rota (se sair
  do caminho, encerre e inicie a rota de novo — com a moto parada).
- Se o Pod não aparecer na busca, quase sempre é o anúncio de ~30 s que
  expirou: desligue e ligue a ignição e busque de novo.
