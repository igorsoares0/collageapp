# Feature 3 — Filtros e ajustes de foto (e de vídeo)

Parte do [roadmap](roadmap.md). Escrita sobre o commit `7d3cf23` (2026-12-29,
remoção de fundo e vídeo fase 1 já entregues). Se o código citado aqui tiver
mudado, confira antes de seguir a spec ao pé da letra.

## Objetivo

O usuário seleciona uma foto ou um vídeo no editor, toca em **Adjust** e:

- escolhe um **filtro** pronto (preset) numa faixa de miniaturas, com uma
  intensidade de 0 a 100%;
- e/ou mexe em **ajustes**: brilho, contraste, saturação, temperatura e
  "fade".

Vê o resultado ao vivo no canvas, confirma ou cancela, e pode desfazer. O que
aparece no editor é exatamente o que sai no PNG e no MP4.

## Escopo

**Entra:**

- `ImageLayer` com foto, com recorte (fundo removido) ou com vídeo.
- 12 presets e 5 ajustes.
- Preview ao vivo no canvas, na miniatura da barra de contexto, na tela de trim
  e na tela de export.
- Persistência no projeto.
- Export: PNG (de graça, pelo canvas) e MP4 (no nativo, com a mesma matriz).

**Não entra nesta versão:**

- Células de grid (mesmo motivo de antes: célula não é selecionável sozinha).
- Ajustes que não são matriz de cor: nitidez, desfoque, vinheta, granulação,
  realces e sombras separados, curvas, HSL por cor.
- Filtro aplicado ao slide inteiro ou a stickers e texto.
- Filtro definido pelo designer no template (o editor web não muda).
- Copiar e colar ajustes entre fotos.

## A ideia central: uma matriz de cor só

Tudo vira **uma matriz 4×5** no formato do `ColorFilter.matrix` do Flutter
(20 números: 4 linhas de R, G, B, A; a quinta coluna é o deslocamento, **em
unidades de 0 a 255**).

- **No Flutter**, a foto do slot é pintada dentro de um
  `ColorFiltered(colorFilter: ColorFilter.matrix(m))`. O PNG exportado já sai
  certo, porque o export rasteriza o canvas.
- **No vídeo**, a mesma matriz vai para o `exportSlide`, e o nativo aplica num
  shader antes do posicionamento.

Isso garante que preview e export usem a mesma conta.

Novo arquivo `lib/src/model/color_adjust.dart`:

```dart
class ColorAdjust {
  final String? preset;     // id do preset, ou null
  final double intensity;   // 0..1, só vale com preset; default 1
  final double brightness;  // -1..1, default 0
  final double contrast;    // -1..1, default 0
  final double saturation;  // -1..1, default 0 (−1 = preto e branco)
  final double warmth;      // -1..1, default 0 (− frio/azul, + quente/âmbar)
  final double fade;        // 0..1, default 0 (levanta os pretos)

  bool get isIdentity;      // tudo no default (ou preset com intensidade 0)
  List<double> toMatrix();  // a 4×5 final
  ...copyWith, toJson/fromJson (omite campos no default)
}
```

Composição (`toMatrix`), nesta ordem: **preset** (misturado com a identidade
pela intensidade) → **brilho** → **contraste** → **saturação** → **temperatura**
→ **fade**. Compor matrizes 4×5 é multiplicar as 5×5 correspondentes (com a
linha `0 0 0 0 1` implícita). Escreva o helper de composição e teste.

Fórmulas sugeridas (ajustar a mão no aparelho até parecer bom, e só então
congelar nos testes):

- **Brilho** `b`: deslocamento `+b × 64` em R, G e B.
- **Contraste** `c`: fator `k = 1 + c` (com `c` negativo até 0,5 no mínimo);
  diagonal `k` e deslocamento `128 × (1 − k)`.
- **Saturação** `s`: matriz de saturação clássica com pesos de luminância
  (0,2126; 0,7152; 0,0722), fator `1 + s`.
- **Temperatura** `w`: R × `(1 + 0,1w)`, B × `(1 − 0,1w)`, com deslocamento
  pequeno opcional.
- **Fade** `f`: `rgb' = rgb × (1 − 0,25f) + 0,25f × 255 × 0,5` (aproxima um
  levantamento de pretos).

**Presets** (`lib/src/model/color_presets.dart`): 12 entradas
`{id, label, matrix}`, com cada `matrix` sendo uma 4×5 fixa, criada combinando
os ajustes acima com valores escolhidos a dedo. Sugestão de nomes curtos, no
tom do app: *Clean, Warm, Golden, Film, Fade, Mono, Noir, Cool, Coast,
Bloom, Matte, Vivid*. A intensidade mistura linearmente a matriz do preset com
a identidade.

## Modelo de dados

Em `SlotContent`:

- Novo mapa `final Map<String, ColorAdjust> adjusts;`, chave `slotId`.
- `adjustFor(slotId)` devolve o ajuste ou `null`.
- `withAdjust(slotId, ColorAdjust)`: se `isIdentity`, **remove** a entrada em
  vez de gravar.
- O ajuste pertence ao **slot**, não à foto:
  - `withImage` (trocar a foto) e `withVideo` (trocar por um vídeo)
    **mantêm** o ajuste.
  - `withCutout`/`withoutCutout` mantêm o ajuste.
  - Apagar o slot remove o ajuste.
- Incluir `adjusts` em `_copy` e em `withoutPanelScopedOverrides`.
- Duplicar (`_duplicateSelected`) copia o ajuste, como já copia recorte e
  vídeo.

## Renderização

Em `template_canvas.dart`, dentro de `_ImageSlot._photo`:

- Embrulhar **só o `Image`** da foto do usuário (o que já usa
  `displayImageFor`) em `ColorFiltered`, quando houver ajuste.
- **Não** aplicar ao placeholder de slot vazio nem à foto de exemplo do
  designer (`showTemplatePhotos`).

**Armadilha do fosco do vídeo.** No modo `videoMatte`, o slot de vídeo pinta um
`ColoredBox` branco ou preto (ver `video_export.dart`). **O filtro nunca pode
envolver esse `ColoredBox`.** Se envolver, o branco deixa de ser branco e a
conta do overlay calcula errado quanto o vídeo aparece. No modo fosco, o
ajuste do slot de vídeo é ignorado no Flutter, porque quem aplica é o nativo.
Teste obrigatório (ver "Testes").

Outros lugares que mostram a foto ou o vídeo do slot e precisam do mesmo
`ColorFiltered`:

- a miniatura da barra de contexto (foto e vídeo, incluindo o `ClipPlayer`);
- a tela de trim (`trim_screen.dart`);
- a miniatura da folha de camadas (`layers_sheet.dart`).

A tela de export já mostra o resultado final (PNG ou MP4), então não precisa.

## Vídeo no export

- `SlideExportJob` ganha `final Float64List? colorMatrix;` (20 números, ou nulo
  sem ajuste). O `_captureVideoSlides` preenche a partir de
  `_content.adjustFor(slotId)`.
- `VideoProcessor.kt`: se vier matriz, acrescentar **antes** do
  `SlotPlacement` um efeito de cor próprio, um `GlEffect` com um shader
  simples:

  ```glsl
  // c = cor do pixel do vídeo, 0..1, já em SDR (depois do tone mapping)
  vec3 rgb = vec3(
    dot(m0.rgb, c.rgb) + m0.a * c.a + o.r,
    ... (as 4 linhas da matriz)
  );
  // o = deslocamentos da 5ª coluna / 255
  ```

- **Aplicar no mesmo espaço de cor que o Flutter usa**: valores sRGB
  codificados (não lineares), sem pré-multiplicação (o vídeo é opaco). Os
  efeitos prontos do Media3 (`RgbMatrix`, `Brightness`, `Contrast`,
  `HslAdjustment`) podem operar em espaço linear ou com fórmulas diferentes, e
  o MP4 ficaria com cor diferente da do preview. Por isso o shader próprio.
  Confirme no aparelho qual é o espaço das cores que chegam ao `GlEffect` na
  versão do Media3 em uso (`1.9.2`) e converta se for preciso.
- Ordem: tone mapping de HDR (já existe) → cor → posicionamento → overlay.

## UX

**Barra de contexto da foto e do vídeo.** A altura continua fixa. Nova
distribuição:

- Linha 1: **Replace** e **Adjust**, lado a lado (meia largura cada).
- Linha 2, foto: **Remove background** ou **Restore original**, como hoje.
- Linha 2, vídeo: **Trim** e **Sound**, como hoje.
- A dica "Drag to move · pinch to resize · twist to rotate" sai da barra da
  foto se não couber.
- Quando o slot tem ajuste, o botão Adjust mostra um ponto ou marca discreta
  indicando que há ajuste ativo.

**Painel Adjust** (no lugar da barra de contexto, como os outros painéis de
edição do app, para o canvas continuar visível em cima):

- Topo: **Cancel** · "Adjust" · **Done**.
- Duas abas: **Filters** e **Adjust**.
- **Filters**: faixa horizontal com "None" e os 12 presets. Cada item é uma
  miniatura da **própria foto do slot** (o poster, para vídeo) com o preset
  aplicado, e o nome embaixo. As miniaturas usam `ResizeImage` (algo como
  160 px) para não decodificar a foto em tamanho cheio 13 vezes. Com um preset
  escolhido, aparece um slider de **intensidade** (0–100%, default 100%).
  Tocar de novo no preset selecionado também abre o slider.
- **Adjust**: cinco sliders (Brightness, Contrast, Saturation, Warmth, Fade),
  centrados em 0 (Fade começa em 0 à esquerda). Duplo toque num slider volta
  ao default. Mostrar o valor como inteiro de −100 a 100 (0 a 100 no Fade).
- **Reset** (texto pequeno no painel): volta tudo ao default.
- Arrastar slider atualiza o canvas ao vivo **sem** criar passos de desfazer.
  **Done** grava um passo só com `_edit(withAdjust(...))`. **Cancel** volta ao
  estado de quando o painel abriu.
- Ao vivo: guardar o ajuste em edição num estado local do editor (não no
  `_content`) e o canvas desenha usando ele para aquele slot. Não salvar o
  projeto a cada movimento do slider.

## Persistência

- `_encodeContent` grava `'adjusts': {slotId: ColorAdjust.toJson()}`.
- `_decodeContent` lê `adjusts`. Preset desconhecido (removido numa versão
  futura) cai em `preset: null`, mantendo os outros ajustes.
- **Não subir a versão do schema do projeto.** Um app antigo mostra a foto sem
  filtro.

## Decisões

- **Grátis ou PRO.** **Os 5 ajustes são grátis**, e dos 12 presets,
  **4 grátis** (Clean, Warm, Mono, Vivid) e **8 PRO** com a marca PRO na
  miniatura. Tocar num preset PRO sendo free abre o paywall. Isso dá um motivo
  visual para assinar sem tirar o básico. Confirmado por Igor em 2026-12-29.
- **Ajuste pertence ao slot** e sobrevive à troca de foto. Decidido.

## Testes

- `color_adjust`: tudo no default dá a identidade; intensidade 0 dá a
  identidade; intensidade 1 dá a matriz do preset; composição tem a ordem
  certa (um teste com dois ajustes cuja ordem importa); `toJson`/`fromJson`
  ida e volta, omitindo defaults.
- `slot_content`: `withAdjust` com identidade remove a entrada; trocar foto,
  trocar por vídeo e remover fundo mantêm o ajuste; apagar o slot remove.
- Persistência: salvar e carregar com ajuste; preset desconhecido.
- Duplicar copia o ajuste.
- Painel: sliders mexem ao vivo sem passo de desfazer; Done cria um passo;
  Cancel volta ao original; Reset; duplo toque volta o slider ao default.
- Gate: free tocando num preset PRO cai no paywall; ajustes funcionam para
  free; PRO usa tudo.
- **Golden**: uma foto com um preset e com um ajuste de saturação −1
  (preto e branco).
- **Fosco com ajuste**: um slot de vídeo com ajuste forte gera exatamente o
  mesmo overlay que sem ajuste.
- Export de vídeo: o `SlideExportJob` leva a matriz quando há ajuste e nulo
  quando não há.

Ao final, `flutter analyze` limpo e `flutter test` todo verde.

## Critérios de aceite (no aparelho)

1. Cada preset muda a foto de forma visivelmente diferente e agradável. Ajuste
   os números até ficar bom; os testes congelam depois.
2. O PNG exportado tem exatamente a cor que aparece no editor.
3. **Um vídeo com o preset Mono sai em preto e branco, e com Warm sai com a
   mesma cor do poster no editor** (comparar o primeiro frame do MP4 com o
   PNG que o app geraria com o poster). Esse é o teste do espaço de cor.
4. Um vídeo HDR com ajuste sai com cor normal.
5. Foto com fundo removido e com filtro: o filtro age só no recorte; o fundo
   do slide continua com a cor original.
6. Arrastar os sliders numa foto grande continua fluido.
7. Trocar a foto mantém o filtro.
8. Fechar e reabrir o projeto mantém tudo.
9. Nenhuma alteração no editor web nem no schema do template.
