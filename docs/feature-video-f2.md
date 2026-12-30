# Feature 7 — Vídeo, fase 2: o carrossel como um vídeo que rola

Parte do [roadmap](roadmap.md). Só **collageapp**, escrita sobre o commit
`7ab7779` (2026-12-30). Depende da [fase 1](feature-video-f1.md): reaproveita
o `VideoProcessor.kt`, o fosco e o `exportSlide`. Se o código citado aqui tiver
mudado, confira antes de seguir a spec ao pé da letra.

## Objetivo

Além de exportar os slides separados (PNG e MP4, como hoje), o usuário pode
exportar o **carrossel inteiro como um único MP4** em que a "câmera" desliza de
um slide ao seguinte. É o efeito mais conhecido do SCRL e o formato que rende
em Reels e TikTok.

Dois estilos:

- **Swipe**: para em cada slide por um tempo e desliza com suavidade até o
  próximo, imitando alguém passando o carrossel com o dedo.
- **Smooth**: rola em velocidade constante do primeiro ao último slide.

Slides com vídeo (da fase 1) **tocam o próprio trecho** quando a câmera para
neles.

## Escopo

**Entra:**

- Os dois estilos, com três velocidades.
- Dois tamanhos de saída: o do slide (ex.: 1080 × 1350) e **9:16**
  (1080 × 1920), com faixas de cor em cima e embaixo quando o slide não é 9:16.
- Slides com vídeo no estilo Swipe, com o som do clipe quando ligado.
- Preview do resultado, Save to Photos, Share e o compartilhar direto da
  feature 6.

**Não entra:**

- **Vídeo atravessando o corte entre slides** (continua bloqueado, regra 2 da
  fase 1). É composição de verdade e fica para uma fase futura.
- Slides com vídeo no estilo **Smooth** (ver "Regras").
- Música de fundo, transições diferentes de deslizar (fade, zoom), texto
  animado.
- Direção vertical, ou de trás para frente.
- Fundo desfocado nas faixas do 9:16 (só cor sólida nesta versão).

## Regras

1. **Documento com vídeo → só Swipe.** No Smooth a câmera nunca para, então o
   vídeo não teria onde tocar. A opção Smooth aparece desabilitada com a dica
   "Smooth works with photos only.".
2. **Vídeo atravessando slides** bloqueia o export em vídeo único com a mesma
   mensagem da fase 1.
3. **Duração máxima do resultado:** 90 s (constante `kMaxScrollVideo`).
   Calcular antes de começar; se passar, mostrar "This video would be N s
   long. Try a faster speed or shorter clips." e não exportar. Conferir os
   limites atuais de Reels e TikTok e ajustar a constante.
4. Carrossel de **1 slide** não oferece esta opção.

## A ideia técnica

Nenhum frame é desenhado no Flutter quadro a quadro. O Flutter monta algumas
**imagens estáticas** e uma **linha do tempo**, e o Media3 faz o resto numa
`Composition` só:

- Cada trecho de movimento usa uma **imagem de par**: o slide `i`, o gutter e
  o slide `i+1`, lado a lado, já no tamanho final (com as faixas do 9:16, se for
  o caso). O Media3 recebe a imagem como item de imagem (com duração e frame
  rate) e uma `MatrixTransformation` que **varia com o tempo**
  (`getMatrix(presentationTimeUs)`) e só translada na horizontal.
- Por que pares e não a tira inteira: uma tira de 10 slides teria mais de
  10.000 px de largura, acima do tamanho máximo de textura de muitas GPUs
  (às vezes 4096). Um par cabe com folga. Mesmo assim, consulte
  `GL_MAX_TEXTURE_SIZE` no nativo e reduza a escala se um par passar.
- Nos limites entre trechos não há salto: o fim do par `i` mostra o slide
  `i+1` inteiro, que é exatamente o começo do par `i+1`.
- Paradas de slides **com vídeo** são um item de vídeo com os mesmos efeitos do
  `exportSlide` da fase 1 (cor, posicionamento, overlay do fosco), na mesma
  sequência.

### Linha do tempo (Dart, pura e testável)

Novo `lib/src/model/scroll_timeline.dart`, que recebe o documento, quais
slides têm vídeo, o estilo e a velocidade, e devolve uma lista de trechos:

```dart
sealed class ScrollSegment { Duration get duration; }

/// A câmera parada no slide [slide]. Sem vídeo: imagem fixa. Com vídeo: o
/// trecho do clipe, com duração = clipMs.
class Hold extends ScrollSegment { final int slide; ... }

/// A câmera indo do slide [from] para [from] + 1.
class Move extends ScrollSegment {
  final int from;
  final Curve curve;        // easeInOutCubic no Swipe, linear no Smooth
  ...
}
```

Velocidades (ajustar a olho no aparelho):

| Velocidade | Swipe: parada | Swipe: deslize | Smooth: por slide |
|------------|---------------|----------------|-------------------|
| Slow | 2,5 s | 0,8 s | 3,0 s |
| Normal | 1,8 s | 0,6 s | 2,2 s |
| Fast | 1,2 s | 0,45 s | 1,5 s |

Montagem:

- **Swipe:** `Hold(0)`, `Move(0)`, `Hold(1)`, ..., `Hold(n-1)`. Um `Hold` num
  slide com vídeo dura o trecho do clipe, não a parada da tabela.
- **Smooth:** uma parada curta no começo e no fim (0,4 s) e um `Move` linear
  entre cada par.

### Imagens que o Flutter prepara

A partir do `DocumentRaster` que o export já captura:

- **Par `i`** (para cada `Move`): uma imagem de largura
  `2 × slideW + gutter` e altura do slide, recortada do raster
  (`document.slideRect(i).left` até `document.slideRect(i+1).right`), e
  colocada numa tela do tamanho final com as faixas (ver "9:16").
  - **Se o slide `i` ou `i+1` tiver vídeo:** no lugar do vídeo, a imagem do
    par usa o **último frame do trecho** para o slide de onde a câmera sai e o
    **poster** (primeiro frame) para o slide para onde ela vai. Assim não há
    salto entre o vídeo parado e a imagem em movimento. O último frame vem do
    método `poster` da fase 1 com `timeMs = trimEndMs - 1 frame`. Para montar
    essas versões, pinte o frame no lugar do vídeo usando a mesma placement e
    o overlay do fosco que a fase 1 já calcula (frame por baixo, overlay por
    cima), em vez de rasterizar o canvas de novo.
- **Parada de slide sem vídeo:** usa o par do slide (ou o par anterior, para o
  último) com a matriz fixa no deslocamento certo. Não precisa de imagem nova.
- **Parada de slide com vídeo:** o overlay e a placement da fase 1, com o
  overlay estendido para o tamanho final (faixas opacas) e a placement
  deslocada pela faixa de cima.

Gravar as imagens como PNG no cache, com nomes únicos, e apagar ao sair da
tela de export, como os MP4.

### 9:16

- Com saída 9:16 e slide de outro aspecto: o slide ocupa a largura toda e fica
  centralizado na vertical. Em cima e embaixo, faixas da **cor de faixa**
  (default: a cor de fundo do primeiro slide; se for gradiente, a primeira cor
  dele).
- Com slide já 9:16, ou saída "Slide size", não há faixa.
- As faixas são parte das imagens e do overlay, então o nativo nunca precisa
  saber delas, exceto pelo tamanho de saída.

### Nativo

Novo método no canal de vídeo: **`exportScroll`**.

Entrada:

- `width`, `height` da saída;
- a lista de trechos, cada um com:
  - `kind`: `image` ou `video`;
  - `durationMs`;
  - para `image`: `png` (caminho), `fromX` e `toX` em pixels da imagem (o
    deslocamento horizontal no começo e no fim), `curve` (`linear` ou
    `easeInOutCubic`);
  - para `video`: os mesmos campos do `SlideExportJob` da fase 1 (clipe,
    overlay, caixa, matriz, matriz de cor, `muted`).

Com Media3:

1. Um `EditedMediaItem` por trecho.
   - `image`: `MediaItem` da imagem, com duração e `setFrameRate(30)`.
     Efeitos: uma `MatrixTransformation` que, para o tempo `t`, translada a
     imagem de `fromX` a `toX` pela curva, e um `Presentation` para recortar no
     tamanho de saída. A conversão de pixels para coordenadas normalizadas é a
     mesma armadilha da fase 1; reaproveite o helper do `SlotPlacement`.
   - `video`: exatamente a montagem do `exportSlide` (sem export próprio).
2. Todos numa **única** `EditedMediaItemSequence`, numa `Composition`, com o
   mesmo modo de HDR da fase 1.
3. **Áudio:** itens de imagem não têm som. Para o MP4 ter uma faixa de áudio
   contínua quando algum vídeo tem som, configure a sequência para gerar
   silêncio nos itens sem áudio (no Media3 1.9.2 é uma opção da sequência, do
   tipo "force audio track"; confirme o nome). Se nenhum vídeo tiver som, MP4
   sem faixa de áudio.
4. Saída: H.264, 30 fps, no tamanho pedido, com o mesmo bitrate da fase 1.
5. Progresso e cancelamento como no `exportSlide`.

## UX

Na tela de export, no topo, um seletor:

- **Slides** (como hoje: um PNG ou MP4 por slide);
- **Scroll video** (novo).

Em **Scroll video**:

- Opções numa faixa compacta, acima do preview:
  - Estilo: **Swipe** · **Smooth**;
  - Velocidade: **Slow** · **Normal** · **Fast**;
  - Tamanho: **Slide** · **9:16**;
  - com 9:16 e slide de outro aspecto: a bolinha da cor da faixa (seletor de
    cor do app, só opacas).
- A duração calculada aparece ao lado ("0:14").
- Botão **Make video**. Mudar uma opção depois de gerado mostra o botão de
  novo; não regerar sozinho a cada toque.
- Gerando: barra de progresso, com cancelar.
- Pronto: o MP4 toca em loop no lugar do preview, e os botões de Instagram,
  TikTok, Share e Save to Photos valem para esse arquivo único.
- Usuário free: a opção **Scroll video** tem a marca PRO e o toque abre o
  paywall (ver "Decisões").

O que o usuário escolheu (estilo, velocidade, tamanho, cor) fica salvo **no
projeto**, para a próxima exportação começar igual.

## Decisões

- **Grátis ou PRO.** Proposta: **Scroll video é PRO**. É o recurso que mais
  vende o SCRL. **Igor confirma.**
- **Limite de 90 s.** Conferir os limites de Reels e TikTok.
- **Vídeo atravessando slides e vídeo no Smooth ficam de fora.** Decidido para
  esta fase.

## Testes

- `scroll_timeline`: Swipe e Smooth para 1, 2 e 5 slides; um `Hold` de slide
  com vídeo dura o trecho do clipe; durações totais batem com a tabela;
  Smooth recusado com vídeo; limite de 90 s.
- Montagem das imagens: largura e altura do par com e sem gutter; faixas do
  9:16 do tamanho certo e na cor certa; o par de slides com vídeo usa último
  frame na saída e poster na entrada (com o `VideoService` fake).
- Os `fromX`/`toX` de cada trecho: começo do par `i` = slide `i` inteiro no
  quadro, fim = slide `i+1` inteiro.
- Tela de export: alternar Slides/Scroll video; opções; Smooth desabilitado
  com vídeo; duração mostrada; Make video chama o canal com os trechos certos
  (fake); cancelar; gate PRO; opções salvas no projeto.
- Arquivos temporários apagados ao sair.

Ao final, `flutter analyze` limpo e `flutter test` todo verde.

## Critérios de aceite (no aparelho)

1. Carrossel de 5 fotos, Swipe Normal: em cada parada, o slide aparece
   **inteiro e alinhado**, sem pedaço do vizinho.
2. Smooth: rola sem tranco nem salto nas passagens entre pares.
3. Com gutter: o gutter aparece durante o deslize.
4. Um slide com vídeo toca o trecho com o som (se ligado), sem salto ao entrar
   e ao sair da parada.
5. 9:16 com slides 4:5: faixas da cor escolhida, slide centralizado.
6. A duração do MP4 bate com a mostrada na tela.
7. Um carrossel de 10 slides exporta sem erro em um celular intermediário
   (o par nunca passa do tamanho máximo de textura).
8. O MP4 posta como Reel no Instagram e como vídeo no TikTok pelo
   compartilhar direto.
9. O export por slides continua exatamente como antes.
