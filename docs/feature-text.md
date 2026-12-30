# Feature 4 — Texto completo

Parte do [roadmap](roadmap.md). **Mexe em dois repos:**

- **collageapp** (Flutter), commit `59b049e` (2026-12-30): renderização,
  edição pelo usuário e persistência.
- **collageweb** (Next.js + Konva), commit `e32b7cc` (2026-08-08): o designer
  define os novos campos no template.

O mesmo arquivo vai em `docs/` dos dois repos. Cada lado implementa a sua
seção e as seções comuns. Se o código citado aqui tiver mudado, confira antes
de seguir a spec ao pé da letra.

## Objetivo

Dar ao texto o que todo app de carrossel tem e este ainda não:

- **espaçamento entre letras**;
- **altura da linha** (entrelinha);
- **contorno** (outline);
- **sombra**;
- **fundo atrás do texto** (caixa colorida com cantos arredondados).

O designer define esses valores no template, no editor web. O usuário pode
mudar no app, por texto, como já muda fonte, cor, alinhamento e peso.

## Escopo

**Entra:** os cinco recursos acima, no app e no editor web, com o mesmo
resultado visual nos dois (dentro do que Konva e Flutter permitem, ver
"Paridade").

**Não entra nesta versão:**

- Fundo **por linha** (o estilo do texto do Instagram Stories, em que cada
  linha tem a sua faixa). Nesta versão o fundo é uma caixa única atrás do
  bloco.
- Gradiente no texto, texto curvo, texto vertical, itálico, sublinhado,
  maiúsculas automáticas.
- Vários estilos dentro do mesmo texto (uma palavra em negrito, por exemplo).
- Presets de estilo de texto ("estilos prontos").
- Animação de texto.

## Contrato do JSON (comum aos dois repos)

Todos os campos novos ficam **no `TextLayer`**, todos **opcionais**. Ausente
significa "como hoje", então templates antigos ficam idênticos.

**Unidades em "em"** (fração do `fontSize`), não em pixels. Assim, ao mudar o
tamanho ou a escala do texto, espaçamento, contorno, sombra e fundo crescem
junto.

```jsonc
{
  "type": "text",
  // ... campos atuais ...
  "letterSpacing": 0.05,          // em; default 0; faixa -0.1..0.5
  "lineHeight": 1.2,              // múltiplo do fontSize; ausente = métrica da fonte (como hoje); faixa 0.7..3
  "stroke": {                     // ausente = sem contorno
    "color": "#000000",
    "width": 0.06                 // em; espessura VISÍVEL do contorno, por fora da letra; faixa 0.01..0.3
  },
  "shadow": {                     // ausente = sem sombra
    "color": "#00000080",         // aceita alpha (#RRGGBBAA)
    "blur": 0.1,                  // em; 0 = sombra dura; faixa 0..1
    "dx": 0.04,                   // em; faixa -1..1
    "dy": 0.04
  },
  "background": {                 // ausente = sem fundo
    "color": "#FFFFFF",           // aceita alpha
    "paddingX": 0.3,              // em; faixa 0..2
    "paddingY": 0.15,
    "radius": 0.2                 // em; faixa 0..2 (limitado a metade do lado menor da caixa)
  }
}
```

Regras:

- Cores no mesmo formato hex que o resto do template. `#RRGGBBAA` passa a ser
  aceito nesses três objetos. Confira se o `parseHexColor` do app e o
  validador do web já aceitam 8 dígitos; se não, acrescente.
- Fora da faixa → o validador do web recusa. O app **clampa** sem quebrar.
- **Versão do schema:** proposta **não subir** (continua 3). Os campos são
  opcionais e o app ainda não foi lançado, então não existe app antigo no ar
  que fosse desenhar errado. **Ordem obrigatória:** o app com suporte sai
  antes de qualquer template publicado usando os campos novos. Ver
  "Decisões".

## collageapp (Flutter)

### Modelo

Em `lib/src/model/template.dart`:

- `TextLayer` ganha `letterSpacing`, `lineHeight`, `stroke`, `shadow` e
  `background`, todos opcionais, com classes pequenas e imutáveis para os três
  objetos (`TextStroke`, `TextShadowSpec`, `TextBackground`), cada uma com
  `fromJson`/`toJson`.
- `fromJson` lê e clampa. `toJson` só escreve o que estiver definido.
- `migrate_v4.dart` precisa **carregar os campos novos** ao migrar o
  template. Conferir e testar.

Novo `lib/src/model/text_look.dart`: um objeto `TextLook` que junta os cinco
(espaçamento, entrelinha, contorno, sombra, fundo), com `copyWith`,
`toJson`/`fromJson` e `TextLook.fromLayer(TextLayer)`.

Em `SlotContent`, no mesmo padrão de `colors`, `fonts` e `weights`:

- `final Map<String, TextLook> looks;`, chave `slotId`.
- `lookFor(slotId)` devolve o override do usuário, ou `null`.
- `withLook(slotId, TextLook)`.
- **Precedência:** se houver override, ele vale **inteiro** (não campo a
  campo); senão vale o do layer. Helper
  `TextLook effectiveLook(TextLayer layer, SlotContent content)`.
- Incluir em `_copy`, em `withoutPanelScopedOverrides`, na duplicação e na
  remoção do slot.
- Persistência em `project_store.dart`: `'looks': {...}`, como `fonts`.
  Sem subir versão do projeto.

### Renderização (`template_canvas.dart`)

Tudo passa por `_textSlotStyle` e `_TextSlot`, que hoje montam o `Text`.

- **Espaçamento e entrelinha** entram no `TextStyle` de `_textSlotStyle`:
  `letterSpacing: em × fontSize` e `height: lineHeight` (só quando definido;
  ausente continua `null`, como hoje). Como o `measureTextLayer` usa o mesmo
  `_textSlotStyle`, a caixa de seleção e as alças continuam batendo com o
  texto. Teste isso.
- **Contorno:** um `Stack` com dois `Text` idênticos em layout:
  1. embaixo, o mesmo texto com `foreground: Paint()..style = PaintingStyle.stroke
     ..strokeWidth = 2 × width × fontSize ..strokeJoin = StrokeJoin.round
     ..color = stroke.color`;
  2. em cima, o texto normal (preenchimento).
  O traço é centrado na borda da letra, e o preenchimento cobre a metade de
  dentro: por isso `2 ×`, para a espessura visível ser `width`.
- **Sombra:** `shadows: [Shadow(color, offset: (dx, dy) × fontSize,
  blurRadius: blur × fontSize)]` **só no `Text` de baixo** (o do contorno, se
  houver; senão o único). Senão a sombra sai duplicada.
- **Fundo:** um retângulo arredondado atrás do texto, maior que a caixa do
  texto pelo padding. **Não pode mudar o layout**: a caixa do slot (a que o
  `measureTextLayer` mede, a que a seleção, o snap e a checagem de corte entre
  slides usam) continua sendo só o texto. Desenhe o fundo como decoração que
  transborda (por exemplo, `CustomPaint` com `painter` atrás do texto
  desenhando o retângulo inflado, ou um `Stack` com `clipBehavior: Clip.none`
  e `Positioned` com valores negativos).
- **Durante a edição** (o `_InlineTextEditor` com `TextField`): espaçamento,
  entrelinha, sombra e fundo aparecem; o **contorno não aparece** enquanto o
  usuário digita (um `TextField` não desenha dois textos empilhados). Volta
  ao sair da edição. Garantir que as letras não pulem de lugar ao entrar e
  sair da edição, que é a regra que o comentário do `_InlineTextEditor` já
  protege.

### UX no app

No `TextStyleBar` (`lib/src/widgets/text_style_bar.dart`), um botão novo
**Style** abre um painel no mesmo formato do painel de Adjust dos filtros
(Cancel · "Text style" · Done, canvas visível em cima, um passo de desfazer no
Done, preview ao vivo sem passos de desfazer):

- **Spacing:** dois sliders, Letter (−10 a 50) e Line (70 a 300, com um estado
  "Auto" que volta ao `null`).
- **Outline:** liga/desliga, cor (o mesmo seletor de cor do app) e espessura.
- **Shadow:** liga/desliga, cor, desfoque, distância. Direção fixa em 45° para
  baixo e à direita nesta versão: a distância vira `dx = dy = d / √2`. O JSON
  guarda `dx`/`dy`, então dá para expor a direção depois sem mudar nada.
- **Background:** liga/desliga, cor (com opacidade), espaçamento interno e
  arredondamento.
- **Reset**: volta ao estilo do template (remove o override).

Ao ligar Outline, Shadow ou Background pela primeira vez, usar defaults que
fiquem bons de cara: contorno preto 0,06 em; sombra `#00000080`, desfoque
0,1, distância 0,06; fundo branco, padding 0,3 × 0,15, raio 0,2. Se a cor do
texto for clara, o contorno e o fundo começam escuros, e vice-versa.

### Testes (app)

- `TextLayer` e `TextLook`: ida e volta no JSON; campos ausentes; clamp de
  valores fora da faixa; cor com 8 dígitos.
- `migrate_v4` preserva os campos novos.
- `SlotContent`: override vale inteiro; Reset remove; duplicar copia; apagar
  remove; persistência ida e volta.
- `measureTextLayer` muda com espaçamento e entrelinha e **não** muda com
  contorno, sombra e fundo.
- Goldens: um texto com cada recurso e um com todos juntos.
- Painel: ao vivo sem desfazer; Done cria um passo; Cancel volta; Reset.
- Gate PRO (ver "Decisões").
- Template sem os campos novos renderiza idêntico ao de hoje (os goldens
  atuais passam sem mudança).

## collageweb (editor web)

### Tipos e validação

- `lib/template/types.ts`: `TextLayer` ganha os cinco campos opcionais, com
  interfaces `TextStroke`, `TextShadow`, `TextBackground`.
- `lib/template/validate.ts`: no `case "text"`, validar tipos e faixas de
  cada campo presente; cores com 6 ou 8 dígitos.
- `lib/template/factory.ts`: texto novo continua **sem** os campos novos.
- `CURRENT_SCHEMA_VERSION` continua 3 (ver "Decisões").

### Renderização no canvas (`components/editor/canvas/LayerNode.tsx`, `TextNode`)

Converter "em" para pixels com o `fontSize` do layer:

- `letterSpacing={em × fontSize}`.
- `lineHeight={layer.lineHeight ?? 1}`. **Cuidado:** hoje o Konva já usa 1
  por padrão e o Flutter usa a métrica da fonte quando não há `lineHeight`.
  Essa diferença já existe e não é desta feature. Não mude o comportamento
  sem o campo.
- Contorno: `stroke`, `strokeWidth={2 × width × fontSize}`,
  `fillAfterStrokeEnabled`, `lineJoin="round"`. É o mesmo truque do Flutter
  (traço por baixo do preenchimento).
- Sombra: `shadowColor`, `shadowOffsetX/Y={dx/dy × fontSize}`,
  `shadowBlur`, `shadowOpacity` vindo do alpha da cor.
  O desfoque do Konva (canvas `shadowBlur`) e o do Flutter (`blurRadius`) não
  são a mesma medida. Use `shadowBlur = 2 × (0.57735 × blurPx + 0.5)`, que é a
  conversão do raio do Flutter em sigma vezes 2. Confira a olho comparando com
  o app.
- Fundo: um `Group` com um `Rect` arredondado atrás do `Text`, com tamanho
  vindo da caixa medida do texto (`getClientRect` ou largura/altura do nó)
  inflada pelo padding. Atualizar quando o texto mudar. O `Rect` não deve
  capturar eventos (`listening={false}`), para arrastar e transformar
  continuarem agindo no texto.

### Painel de propriedades (`components/editor/PropertiesPanel.tsx`)

No `case "text"`, abaixo de Alignment, uma seção "Effects":

- Letter spacing e Line height (`NumberField`, com Line height aceitando
  vazio = auto).
- Outline: checkbox, `ColorField`, `NumberField` de espessura.
- Shadow: checkbox, cor, blur, dx, dy.
- Background: checkbox, cor, padding X, padding Y, radius.
- Desligar uma checkbox **remove** o objeto do JSON (não grava zeros).
- Mostrar os valores em "em" com 2 casas, com um texto de ajuda curto:
  "Relative to font size".
- Usar `beginHistory()` como os controles existentes, para o desfazer do
  editor funcionar.

### Testes (web)

O repo não tem suíte de testes hoje. No mínimo:

- `npm run lint` e `npm run build` limpos.
- Validar à mão no editor: criar um texto com os cinco recursos, salvar,
  recarregar e conferir o JSON salvo.

## Paridade web × app

O app é a referência (é o que o usuário final vê). O editor web precisa ficar
**parecido o bastante para o designer confiar**, não idêntico pixel a pixel:
Konva e Flutter fazem layout de texto de jeitos diferentes, e isso já é
verdade hoje.

Aceite de paridade: um template de teste com cinco textos (um por recurso),
aberto no editor web e no app, lado a lado. Posição e tamanho do contorno,
direção e tamanho da sombra e caixa do fundo devem bater a olho.

## Decisões

- **Versão do schema.** Proposta: **não subir**, porque o app ainda não foi
  lançado. Se o app já estiver em produção quando isto for publicado, aí
  sobe para 4, e o app precisa aceitar a 4. **Igor confirma.**
- **Grátis ou PRO.** Proposta: **espaçamento e entrelinha grátis**;
  **contorno, sombra e fundo PRO** no app (marca PRO nos interruptores, toque
  de usuário free abre o paywall). Templates que já vêm com esses efeitos
  aparecem para todo mundo, como as fontes PRO: só **ligar** um efeito novo é
  bloqueado. **Igor confirma.**
- **Override inteiro, não campo a campo.** Decidido, para manter simples.

## Critérios de aceite

1. Um template antigo (sem campos novos) aparece igual a hoje no app e no
   web.
2. Espaçamento e entrelinha mudam o texto e a caixa de seleção acompanha.
3. Contorno de espessura 0,06 em aparece por fora da letra, sem "comer" o
   preenchimento.
4. Sombra aparece uma vez só, também com contorno ligado.
5. O fundo envolve o texto com o padding certo e não muda a posição do texto
   nem a caixa de seleção.
6. Escalar o texto (pinça) mantém as proporções de todos os efeitos.
7. Entrar e sair da edição não faz as letras pularem.
8. O PNG exportado e o MP4 de um slide com vídeo mostram os efeitos.
9. Paridade web × app aceita a olho no template de teste.
10. Fechar e reabrir o projeto mantém os overrides do usuário.
