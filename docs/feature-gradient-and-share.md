# Features 5 e 6 — Fundo em gradiente e compartilhar direto

Parte do [roadmap](roadmap.md). Duas features pequenas na mesma spec, mas
**implementadas separadamente**, uma de cada vez, cada uma no seu commit:

- **Parte A — Fundo em gradiente**: collageapp **e** collageweb. O mesmo
  arquivo vai no `docs/` dos dois repos.
- **Parte B — Compartilhar direto no Instagram e no TikTok**: só collageapp.

Escrita sobre collageapp `8741791` e collageweb `e692828` (2026-12-30). Se o
código citado aqui tiver mudado, confira antes de seguir a spec ao pé da
letra.

---

# Parte A — Fundo em gradiente

## Objetivo

O fundo de um slide pode ser uma cor sólida (como hoje) **ou um gradiente
linear**. No app, o usuário também pode estender um gradiente **por todos os
slides**, contínuo, para ele fluir no carrossel quando a pessoa desliza. É o
efeito que combina com o modo panorama.

## Escopo

**Entra:**

- Gradiente linear com 2 ou 3 cores e um ângulo.
- Por slide, no app e no editor web.
- **Contínuo por todos os slides, só no app** (escolha do usuário).
- 12 gradientes prontos no app, mais o personalizado.
- PNG e MP4 exportam com o gradiente.

**Não entra:**

- Gradiente radial, cônico ou em malha.
- Transparência nas cores do gradiente (todas opacas; ver "Fosco do vídeo").
- Imagem de fundo, Giphy, textura, ruído.
- Gradiente contínuo definido pelo designer no editor web.
- Gradiente em formas, texto ou molduras.

## A conta (comum aos dois repos)

Para o app e o web desenharem igual, os dois calculam os **pontos inicial e
final em pixels** do mesmo jeito, e passam isso à API de gradiente linear
(`ui.Gradient.linear` no Flutter; `fillLinearGradientStartPoint`/`EndPoint`
no Konva).

Convenção do ângulo: **a mesma do CSS** `linear-gradient`. `0°` vai de baixo
para cima, `90°` da esquerda para a direita, sentido horário. Para um
retângulo `w × h` com centro `(cx, cy)` e ângulo `θ`:

```
dx  = sin(θ)
dy  = -cos(θ)
len = |w · sin(θ)| + |h · cos(θ)|          // comprimento da linha, como no CSS
start = (cx - dx · len/2, cy - dy · len/2)
end   = (cx + dx · len/2, cy + dy · len/2)
```

Com isso, as cores dos extremos tocam exatamente os cantos do retângulo em
qualquer ângulo, como no CSS.

**Teste de paridade:** escreva um conjunto pequeno de casos (retângulo,
ângulo → start/end esperados), por exemplo `gradient-parity.json`, e use o
**mesmo arquivo** nos testes do app e num script do web, no espírito do
`continuous-parity.json` que já existe.

## Contrato do JSON (comum aos dois repos)

Campo novo **opcional** ao lado do `backgroundColor` atual. O
`backgroundColor` **continua obrigatório** e é a reserva: quem não entende
gradiente desenha a cor sólida.

```jsonc
{
  "backgroundColor": "#F2C6B4",   // continua; com gradiente, = a 1ª cor do gradiente
  "backgroundGradient": {          // ausente = fundo sólido
    "angle": 135,                  // graus, 0..360
    "stops": [                     // 2 ou 3, cores opacas #RRGGBB
      { "color": "#F2C6B4", "at": 0 },
      { "color": "#9DB4F0", "at": 1 }
    ]
  }
}
```

- `at` de 0 a 1, em ordem crescente; o primeiro é 0 e o último é 1.
- Onde mora:
  - **Templates v1–v3 (o que o web salva):** no `Panel`, ao lado de
    `backgroundColor`. Template de um painel só (v1) fica em
    `canvas.backgroundGradient`, espelhando onde fica o `backgroundColor`.
  - **Documento v4 do app (projetos):** lista paralela
    `slideGradients: [null | {...}, ...]`, ao lado de `slideBackgrounds`, mais
    `spanGradient: {...} | null` no documento para o gradiente contínuo.
- **Versão do schema:** não sobe. O campo é opcional e a reserva sólida
  continua lá.

## collageapp

### Modelo

- `lib/src/model/fill.dart`: `class BackgroundGradient { angle, stops }`, com
  `fromJson`/`toJson`, validação/clamp (cores opacas, 2–3 stops, `at`
  ordenado) e `Offset start(Rect)`/`Offset end(Rect)` com a conta acima.
- `Panel` (v1–v3) lê `backgroundGradient`.
- `Document` (v4) ganha `slideGradients` (mesmo tamanho de
  `slideBackgrounds`, `null` = sólido) e `spanGradient`, com
  `gradientFor(int i)`.
- **Precedência:** `spanGradient` definido → ele pinta o documento inteiro e
  os fundos por slide ficam escondidos (mas guardados: desligar o contínuo
  devolve os fundos de cada slide).
- Todo lugar que edita `slideBackgrounds` precisa manter `slideGradients`
  alinhado: `slide_ops.dart` (adicionar, duplicar, apagar, mover slide e
  `setBackground`) e o `migrate_v4.dart` (que leva o gradiente do painel para
  `slideGradients`). Escolher uma cor sólida num slide limpa o gradiente dele.
- Persistência: entra no JSON do documento; sem subir versão do projeto.

### Renderização (`template_canvas.dart`)

- Onde hoje cada slide pinta `ColoredBox(key: 'slide-background-$i', ...)`:
  com gradiente, pintar um `CustomPaint` com `ui.Gradient.linear` usando os
  pontos da conta acima no retângulo do slide. Manter a `key`.
- Com `spanGradient`: **um só** retângulo do tamanho do documento inteiro
  (de `slideRect(0).left` a `slideRect(last).right`, incluindo os gutters), com
  a conta feita nesse retângulo, atrás de tudo. Os fundos por slide não são
  pintados.
- `PanelCanvas` (o caminho v1–v3, se ainda pinta fundos) recebe o mesmo
  tratamento.
- Miniaturas (lista de projetos, faixa de slides, folha de camadas) usam o
  mesmo widget, então aparecem certas sem trabalho extra. Conferir a
  `slide_strip.dart`, que pinta a cor do slide.

### Fosco do vídeo

O `_backdrop(color, matte)` existe porque o fundo nas capturas branca e preta
precisa ser **opaco**. Como os gradientes só aceitam cores opacas, o
gradiente pode ser pintado igual nas duas capturas, e a conta do overlay
continua certa. Testar: um slide com vídeo e fundo em gradiente gera o
overlay certo.

### UX no app

O `BackgroundColorBar` (em `text_style_bar.dart`, aberto pelo modo de fundo)
ganha duas abas:

- **Solid**: como hoje.
- **Gradient**:
  - Uma faixa com os **12 gradientes prontos** (miniaturas). Sugestão de nomes:
    Peach, Dusk, Sea, Mint, Lilac, Sand, Sunset, Ocean, Berry, Fog, Citrus,
    Night.
  - **Custom**: 2 ou 3 bolinhas de cor (tocar abre o seletor de cor que o app
    já tem, só com cores opacas), um "+" para a 3ª cor e um slider de
    **ângulo** (0–360°, com toques rápidos em 0°, 45°, 90°, 135°).
  - Um interruptor **"Across all slides"**: liga o gradiente contínuo
    (`spanGradient`) com o gradiente atual. Com ele ligado, mexer no
    gradiente mexe no contínuo. Desligar volta aos fundos de cada slide.
- Mudanças de cor e ângulo ao vivo usam `coalesce` no `_edit`, como o seletor
  de cor sólida já faz, para não criar um passo de desfazer por movimento.

### Testes (app)

- `BackgroundGradient`: JSON ida e volta; clamp e validação; os casos do
  `gradient-parity.json`.
- `Document`: `slideGradients` alinhado depois de adicionar, duplicar, apagar
  e mover slides; cor sólida limpa o gradiente; `spanGradient` liga e desliga
  preservando os fundos por slide.
- `migrate_v4` leva o gradiente do painel.
- Goldens: slide com gradiente de 2 cores a 135°; com 3 cores a 90°; um
  carrossel de 3 slides com `spanGradient` (a cor segue sem emenda de um
  slide para o outro).
- Fosco do vídeo com fundo em gradiente.
- Gate PRO (ver "Decisões").
- Templates sem `backgroundGradient` renderizam idênticos (goldens atuais
  passam).

## collageweb

- `lib/template/types.ts`: `BackgroundGradient` e `backgroundGradient?` em
  `Panel` (e no `canvas` do v1).
- `lib/template/validate.ts`: tipos, 2–3 stops, cores `#RRGGBB` opacas, `at`
  de 0 a 1 em ordem, ângulo numérico.
- Serialização (`serializeTemplate` em `lib/template/factory.ts`, incluindo
  o caminho v1 de um painel só, que grava `canvas.backgroundColor`):
  com gradiente, gravar `backgroundColor` = a cor do primeiro stop.
- Canvas (`CanvasStage.tsx`, onde o fundo do painel é desenhado): com
  gradiente, o `Rect` de fundo usa `fillLinearGradientStartPoint`,
  `fillLinearGradientEndPoint` e `fillLinearGradientColorStops`, com os pontos
  da conta em coordenadas do retângulo.
- `PropertiesPanel.tsx`, seção do painel (onde está o `backgroundColor`
  hoje): seletor **Solid / Gradient**; com Gradient, 2 ou 3 `ColorField`, o
  `at` do stop do meio, e um `NumberField` de ângulo. Usar `beginHistory()`.
- `PanelStrip.tsx`: a miniatura do painel mostra o gradiente (um
  `linear-gradient` em CSS com o mesmo ângulo resolve, porque a convenção é a
  do CSS).
- Script `npm run gradient-parity` (como o `parity` que existe) conferindo a
  conta contra o `gradient-parity.json`.
- No mínimo, `npm run lint`, `npm run build` e o script de paridade limpos.

## Decisões (Parte A)

- **Grátis ou PRO.** Proposta: **gradientes são PRO** no app (marca PRO na aba
  Gradient; free tocando cai no paywall). Template que já vem com gradiente
  aparece para todo mundo, como as fontes PRO. No SCRL, gradiente também é
  Premium. **Igor confirma.**
- **Só cores opacas.** Decidido, por causa do fosco do vídeo.

## Critérios de aceite (Parte A)

1. Um gradiente a 135° num slide 4:5 sai igual no editor web e no app.
2. O contínuo por 3 slides não tem emenda visível no carrossel postado.
3. PNG e MP4 mostram o gradiente sem faixas fortes (banding). Se o MP4 ficar
   com faixas visíveis, anote: dá para resolver depois com um ruído leve.
4. Templates e projetos antigos continuam iguais.
5. Adicionar, duplicar, apagar e mover slides mantém cada fundo no slide
   certo.

---

# Parte B — Compartilhar direto no Instagram e no TikTok

## Objetivo

Na tela de export, além de **Share** (folha do sistema) e **Save to Photos**,
dois botões levam o carrossel **direto** para o Instagram ou o TikTok, já na
ordem certa, sem a pessoa ter que achar o app na folha de compartilhamento.

## Escopo

**Entra:** botões **Instagram** e **TikTok** na tela de export, cada um só
quando o app está instalado, mandando todos os itens (PNG e MP4) na ordem do
carrossel.

**Não entra:**

- SDKs oficiais (Meta Sharing to Stories, TikTok Share Kit). Ficam como plano
  B se as intents não servirem (ver "Riscos").
- Escolher Feed, Stories ou Reels pelo app. O próprio Instagram pergunta.
- Legenda e hashtags pré-preenchidas.
- Postar sem abrir o outro app.

## Como funciona

Um canal nativo pequeno, `studio.collage.collageapp/share`, em Kotlin:

| Método | Entrada | Saída |
|--------|---------|-------|
| `installed` | — | `{instagram: bool, tiktok: bool}` |
| `shareTo` | `target` (`instagram`/`tiktok`), lista de `{path, mime}` | `ok`, `notInstalled` ou `failed` |

`shareTo`:

1. Converte cada arquivo num `content://` com um **`FileProvider` próprio do
   app** (declarar no manifest, com um `file_paths.xml` apontando para a
   pasta de cache onde os arquivos do export ficam). Não reaproveitar o
   provider interno do `share_plus`.
2. Monta um `Intent.ACTION_SEND_MULTIPLE` (ou `ACTION_SEND` se for um item
   só) com:
   - `setPackage(...)` do app alvo;
   - `EXTRA_STREAM` com a lista de URIs **na ordem do carrossel**;
   - `ClipData` com as mesmas URIs e `FLAG_GRANT_READ_URI_PERMISSION`, senão
     o outro app não consegue ler os arquivos;
   - MIME: `image/*` se forem só imagens, `video/*` se forem só vídeos, e
     `*/*` se misturar.
3. `startActivity`. Se lançar `ActivityNotFoundException`, devolve
   `notInstalled`.

Pacotes:

- Instagram: `com.instagram.android`.
- TikTok: `com.zhiliaoapp.musically` e, como alternativa, `com.ss.android.ugc.trill`
  (versão de alguns países). Usar o primeiro instalado.

No `AndroidManifest.xml`, dentro do `<queries>` que já existe, declarar os três
pacotes (`<package android:name="..."/>`). Sem isso, no Android 11+ o app não
consegue ver se estão instalados.

No Dart, `lib/src/api/direct_share.dart`, a única costura com o canal (fake
nos testes), como os outros serviços.

**Arquivos:** os PNG hoje são compartilhados a partir da memória
(`XFile.fromData`). Para o `shareTo`, gravar os PNG no cache (mesma pasta dos
MP4, com os mesmos nomes que o `_share` gera em `fileNameOverrides`) e apagar
junto com os MP4 quando a tela de export fecha. O cuidado que o comentário do
`_share` descreve (nomes iguais se sobrescrevendo) vale aqui também: um nome
diferente por item.

## UX

Na tela de export, acima de Share e Save to Photos:

- Uma linha com **Instagram** e **TikTok**, cada um só se instalado. Se
  nenhum estiver instalado, a linha não aparece.
- Ícone genérico com o nome escrito, não os logotipos, a menos que se siga o
  guia de marca de cada empresa. Mais seguro para a loja.
- Ficam desabilitados enquanto o export ainda está "developing", como o
  Share.
- Se o carrossel tiver mais itens do que o app de destino aceita, mostrar
  antes: "Instagram takes up to N slides." e não abrir. Conferir os limites
  atuais (Instagram e TikTok) e guardar em constantes.
- `failed` → "Couldn't open Instagram. Try Share instead." (e o mesmo para o
  TikTok).

## Riscos

- **Ordem dos itens** e **carrossel misto de foto e vídeo** dependem de como
  cada app trata a intent. O Instagram costuma montar um carrossel com
  `ACTION_SEND_MULTIPLE`. O TikTok pode tratar várias imagens como "photo
  mode" e pode não aceitar foto e vídeo juntos. **Testar no aparelho** antes
  de dar como pronto.
- Se o TikTok não aceitar algum caso (por exemplo, misto), o botão do TikTok
  mostra "TikTok can't take photos and videos together. Try Share instead."
  para esse caso, em vez de mandar algo errado. O plano B é o TikTok Share Kit,
  que exige registrar o app na TikTok for Developers. Não fazer isso agora.

## Testes (Parte B)

- MIME correto para só imagens, só vídeos e misto (lógica em Dart, testável).
- Botões aparecem conforme `installed` (fake) e somem se nenhum.
- Botões desabilitados durante o export.
- Ordem: a lista mandada ao `shareTo` segue a ordem dos slides.
- Limite de itens mostra a mensagem e não chama o canal.
- `failed` e `notInstalled` mostram as mensagens.
- Arquivos temporários são apagados ao fechar a tela.

## Critérios de aceite (Parte B, no aparelho)

1. Carrossel de 5 fotos → Instagram abre com as 5 na ordem certa, pronto para
   o feed.
2. Carrossel foto, vídeo, foto → Instagram com os 3 na ordem.
3. Carrossel de fotos → TikTok abre com as fotos; um vídeo sozinho → TikTok
   abre com o vídeo.
4. Caso misto no TikTok: funciona ou mostra a mensagem, nunca manda errado.
5. Sem os apps instalados, os botões não aparecem.

## Decisões (Parte B)

- **Grátis.** Proposta: compartilhar direto é **grátis**, porque é o caminho
  pelo qual o app se espalha. **Igor confirma.**
