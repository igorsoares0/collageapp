# Feature 2 — Vídeo, fase 1: vídeo dentro de um slot

Parte do [roadmap](roadmap.md). Escrita sobre o commit `c225b54` (2026-12-29,
remoção de fundo já entregue). Se o código citado aqui tiver mudado, confira
antes de seguir a spec ao pé da letra.

## Objetivo

O usuário põe um **vídeo** num slot de foto, corta o trecho que quer e decide
se o som original fica. No export, **cada slide que tem vídeo sai como MP4** e
os outros continuam saindo como PNG. O resultado é um carrossel misto que o
usuário posta no Instagram ou no TikTok.

Textos, stickers, molduras, formas e fundo continuam estáticos. Só o vídeo se
mexe.

## Escopo

**Entra:**

- Vídeo em `ImageLayer` (solta, com ou sem moldura), do template ou adicionada
  pelo usuário.
- Escolher vídeo pela ação **Photo/Video** da toolbar e pelo **Replace** da barra de
  contexto.
- Corte de início e fim (trim).
- Som original liga/desliga.
- Preview do vídeo no editor e na tela de export.
- Export: MP4 para slides com vídeo, PNG para o resto. Share e Save to Photos
  funcionando com os dois tipos.
- Persistência no projeto.
- Gate PRO (ver "Decisões").

**Não entra nesta versão:**

- Vídeo em célula de grid (mesmo motivo da remoção de fundo: célula não é
  selecionável sozinha).
- **Mais de um vídeo por slide.** Ver "Regras".
- Vídeo atravessando o corte entre slides (panorama com vídeo). É a fase 2.
- Música, trilha ou qualquer áudio que não seja o do próprio clipe.
- Velocidade, filtros, texto animado, transições.
- Remover fundo de vídeo.
- Export do carrossel inteiro como um vídeo só (fase 2).
- iOS.

## Regras

1. **No máximo um vídeo por slide.** Ao colocar um vídeo num slot de um slide
   que já tem outro, mostrar: "One video per slide for now." e não aplicar.
   O export confere de novo (o usuário pode ter arrastado um vídeo para outro
   slide).
2. **Vídeo não atravessa o corte entre slides.** Usar o `slide_aware.dart`
   (o mesmo que detecta um elemento cruzando a linha de corte). Se algum vídeo
   cruzar no momento do export: "A video can't cross between slides yet. Move
   it inside one slide." e não exportar. O editor continua permitindo arrastar;
   só o export bloqueia.
3. **Duração máxima de 60 s por clipe**, numa constante (`kMaxClipDuration`).
   Vídeo maior entra cortado nos primeiros 60 s, e o trim deixa escolher outro
   trecho. Antes de lançar, conferir o limite atual de vídeo por slide de
   carrossel no Instagram e no TikTok e ajustar a constante se for o caso.

## Modelo de dados

Vídeo é conteúdo do usuário: mora no `SlotContent`. **O editor web e o schema
do template não mudam.**

Novo arquivo `lib/src/model/video_clip.dart`:

```dart
class VideoClip {
  final String path;        // arquivo do vídeo (no projeto, ver Persistência)
  final int durationMs;     // duração total do arquivo
  final int width, height;  // já com a rotação do arquivo aplicada (em pé = em pé)
  final bool hasAudio;
  final int trimStartMs;
  final int trimEndMs;
  final bool muted;         // default: false

  int get clipMs => trimEndMs - trimStartMs;
  ...copyWith, toJson/fromJson (só o nome do arquivo no JSON, como images)
}
```

Em `SlotContent`:

- Novo mapa `final Map<String, VideoClip> videos;`, com a chave sendo o
  `slotId`.
- **`images[slotId]` passa a guardar o "poster"** do vídeo: o frame em
  `trimStartMs`, como JPEG. Com isso, tudo o que hoje pinta a foto de um slot
  (canvas, miniaturas da lista de projetos, folha de camadas, checagem de slot
  preenchido) continua funcionando sem mudança, mostrando o poster.
- `withVideo(slotId, clip, poster)`: grava o vídeo **e** o poster em `images`,
  e remove `cutouts[slotId]`.
- `withVideoTrim(slotId, start, end, poster)`: novo trim e novo poster.
- `withVideoMuted(slotId, bool)`.
- `withImage(...)` (pôr uma foto) passa a **remover** `videos[slotId]`.
- `videoFor(slotId)`, `hasVideo(slotId)`.
- Incluir `videos` em `_copy` e em `withoutPanelScopedOverrides`.
- Duplicar (`_duplicateSelected`): copiar o `VideoClip` junto com a imagem, como
  já é feito com o recorte.

## Serviço nativo

Novo canal `studio.collage.collageapp/video`, no mesmo molde do
`BackgroundRemover.kt` (uma classe Kotlin, uma thread de trabalho, nunca lança
exceção para o Dart). Lado Dart: `lib/src/api/video_service.dart`, a única
costura com o canal, substituída por um fake nos testes.

Métodos:

| Método | Entrada | Saída |
|--------|---------|-------|
| `probe` | `path` | `durationMs`, `width`, `height` (já rotacionados), `hasAudio`. Falha → `unsupported`. |
| `poster` | `path`, `timeMs`, `maxWidth` | JPEG do frame naquele tempo, em pé. |
| `exportSlide` | ver "Export" | progresso em eventos e, no fim, o caminho do MP4 ou um erro. |
| `cancel` | id do job | — |

`probe` e `poster` usam `MediaMetadataRetriever` (sem dependência nova).
`exportSlide` usa **Media3 Transformer** (`androidx.media3:media3-transformer`,
`media3-effect`, `media3-common`, na versão estável atual). **Não usar
`ffmpeg_kit_flutter`**: foi descontinuado.

Progresso: Transformer expõe `getProgress`. Fazer polling no nativo (~4 vezes
por segundo) e mandar para o Dart por um `EventChannel`, ou responder por
polling a partir do Dart. O que for mais simples.

## Preview

Dependência nova: `video_player` (oficial).

- **No canvas do editor**, o slot com vídeo mostra o **poster** (já vem de
  graça, porque o poster está em `images`) com um selo pequeno de vídeo e a
  duração do trecho (ex.: "0:12") num canto. Por cima dele toca **um vídeo por
  vez**, em loop: o selecionado ou, sem seleção, o do slide no centro da tela.
  Vários players ao mesmo tempo num canvas com zoom pesariam demais.
- O selo é o **play/pause**. Pausar vale para todos os vídeos, até dar play de
  novo. O vídeo também espera enquanto algo é arrastado e fecha no export.
- **Quando o slot com vídeo está selecionado**, a miniatura da barra de contexto
  também é play/pause (as alças cobrem o selo), e o som toca se o usuário tocar
  no botão de som.
- **Na tela de trim**, um player maior.
- **Na tela de export**, os slides que viraram MP4 tocam em loop no lugar da
  imagem.

## UX no editor

**Escolher vídeo:**

- Ação **Photo/Video** da toolbar (era "Photo"; Igor, 2026-12-29): trocar `pickMultiImage` por `pickMultipleMedia`
  (mesmo `maxWidth`).
  - Um vídeo sozinho → elemento de vídeo, como hoje uma foto sozinha vira um
    elemento de imagem.
  - Vídeo junto com fotos → as fotos seguem o fluxo de grid de hoje e os
    vídeos são ignorados, com a mensagem: "Videos go in one at a time."
  - Mais de um vídeo → mesma mensagem, nada é inserido.
- **Replace photo** da barra de contexto vira **Replace**, com `pickMedia`
  (uma foto ou um vídeo).
- Os fluxos de preencher slots vazios em lote (o painel "Make it yours" e o
  "Add N photos") **continuam só com foto** nesta versão.

**Ao escolher um vídeo:**

1. Usuário free → paywall (ver "Decisões"), nada é inserido.
2. `probe`. Falhou → "This video can't be used."
3. Checar a regra de um vídeo por slide.
4. Copiar o arquivo para o projeto (ver "Persistência").
5. Trim inicial: `0` até `min(duração, kMaxClipDuration)`.
6. Gerar o poster e aplicar `withVideo(...)` num passo só de desfazer.

**Barra de contexto de um slot com vídeo** (o bloco do `imageLayer` em
`_buildBottomBar`, que hoje mostra Replace e Remove background):

- Título: "Video" (ou "Video · Slot N").
- Miniatura tocando o trecho em loop.
- **Replace**.
- **Trim**: abre a tela de trim.
- **Sound on / Sound off**: alterna `muted`. Não aparece se `hasAudio` for
  falso.
- **Remove background** some para slot com vídeo.
- A barra tem altura fixa. Se não couber, Trim e Sound viram dois botões
  menores lado a lado na mesma linha. Não aumentar a altura da barra.

**Tela de trim** (rota cheia, `lib/src/screens/trim_screen.dart`):

- Player no aspecto do vídeo, tocando o trecho selecionado em loop.
- Uma faixa com miniaturas do vídeo (posters a cada N segundos, pelo método
  `poster` com `maxWidth` pequeno) e duas alças de início e fim.
- Trecho mínimo de 1 s, máximo de `kMaxClipDuration`.
- Rótulo com o início, o fim e a duração do trecho.
- **Done** aplica `withVideoTrim` (com novo poster em `trimStartMs`) num passo
  de desfazer. **Cancel** descarta.

## Persistência

Em `project_store.dart`:

- O vídeo é **copiado** para a pasta do projeto, a mesma `images/` (assim a
  limpeza já existente cobre os vídeos), com nome único
  `vid_<millis>_<seq>.mp4` (manter a extensão original se não for mp4).
  **Copiar arquivo para arquivo** (`File.copy`). Não ler o vídeo inteiro para a
  memória: um vídeo pode ter centenas de MB.
- O poster é salvo como `poster_<millis>_<seq>.jpg`. Cada trim gera um poster
  novo com nome novo (mesmo motivo do `ImageCache` e do desfazer explicado no
  `_persistImage`).
- `_encodeContent` grava `'videos': {slotId: {...VideoClip.toJson()}}`, com só
  o nome do arquivo no lugar do caminho.
- `_decodeContent` lê `videos`. Se o arquivo de vídeo sumiu, a entrada é
  ignorada e o slot fica com o poster como foto comum.
- No `dispose()` do editor, o conjunto `keep` de `cleanupImages` inclui os
  arquivos de `_content.videos`.
- **Não subir a versão do schema do projeto.** Um app antigo mostra o poster
  como foto, o que é uma degradação aceitável.
- Cópia de projeto, se existir, precisa levar os vídeos.

## Export

Esta é a parte difícil. A ideia: o Flutter continua desenhando **tudo** o que é
estático, o nativo só encaixa o vídeo por baixo. Assim o vídeo nunca diverge do
que o usuário vê no editor, com rotação, moldura, cantos arredondados e
opacidade incluídos.

### O que o Flutter entrega por slide com vídeo

1. **Overlay**: um PNG do slide inteiro com tudo o que é estático. No lugar
   onde o vídeo aparece ele é transparente, na medida exata em que o vídeo
   aparece (borda antisserrilhada, opacidade, partes cobertas por texto ou
   moldura).
2. **Placement**: uma matriz afim (3×3) que leva a caixa da foto do slot (o
   retângulo onde o `Image` com `BoxFit.cover` é desenhado) para os pixels do
   slide. Inclui posição, escala, stretch e rotação.
3. Os dados do `VideoClip`: caminho, trim e `muted`.

### Como gerar o overlay: duas capturas em "fosco"

Não tente abrir o buraco com `BlendMode.dstOut` ou `BlendMode.clear` dentro do
slot. O `_ImageSlot` fica dentro de `Opacity`, de clips e de camadas de
composição, e o buraco não atravessaria essas camadas até as camadas de baixo.

Em vez disso, capture o documento **duas vezes** com o slot de vídeo pintado de
uma cor sólida no lugar do poster:

- **Captura W**: slot de vídeo pintado de **branco** opaco.
- **Captura B**: slot de vídeo pintado de **preto** opaco.

Todo o resto é idêntico nas duas. Então, pixel a pixel e por canal (valores de
0 a 1):

```
c       = W - B                      // quanto o vídeo aparece neste pixel (0..1)
alpha   = 1 - c                      // alpha do overlay
rgb     = B / (1 - c)                // cor do overlay (des-premultiplicada)
          (se 1 - c ≈ 0 → pixel totalmente transparente)
```

Isso funciona porque o slot pintado de preto contribui com zero e o de branco
com `c`. Fica exato com qualquer opacidade, rotação, clip, moldura por cima ou
antisserrilhado, e não depende de como os widgets estão compostos. Use a média
dos três canais para `c`, ou o canal verde, e clampe em `[0, 1]`.

Como encaixar no código atual:

- `CanvasView` e `PanelCanvas` ganham um parâmetro tipo
  `videoMatte: VideoMatte?` (`white`, `black` ou nulo). Nulo é o comportamento
  normal. Com `white`/`black`, o `_photo` de um slot que tem vídeo pinta um
  `ColoredBox` daquela cor no lugar do `Image`, mantendo `ClipRRect`,
  `Opacity` e a moldura exatamente como estão.
- No `_openExport`, depois do raster normal de hoje, se o documento tiver
  vídeo: trocar o modo para `white`, esperar `endOfFrame`, rasterizar; trocar
  para `black`, esperar, rasterizar; voltar para nulo. Isso acontece por baixo
  da transição para a tela de export, então o piscar deve ficar escondido. Se
  aparecer, cubra o canvas com um véu durante as capturas.
- **Memória:** cada raster é o documento inteiro (o comentário de
  `capturePngSlices` estima ~83 MB para dez slides). Para não segurar três ao
  mesmo tempo, recorte imediatamente só os slides com vídeo de cada captura de
  fosco e descarte o raster antes da próxima.
- O cálculo do overlay roda fora da UI (`Isolate.run` com os bytes RGBA do
  recorte do slide).
- **Fundo transparente:** se o fundo do slide tiver alpha menor que 1, o vídeo
  apareceria em volta do slot. No modo fosco, pinte o fundo do documento opaco
  (por cima de preto), ou, se for mais simples, trate isso no próprio cálculo.

### Como obter o placement

No modo fosco, dê uma `GlobalKey` ao `ColoredBox` do slot de vídeo e, na hora
da captura, pegue `renderBox.getTransformTo(boundaryRenderObject)` em relação ao
`RepaintBoundary` do export. Multiplique pelo `ratio` do raster e desloque pela
origem do slide (`document.slideRect(i)`). Isso dá a matriz exata, inclusive
com rotações aninhadas, sem duplicar a matemática do layout.

Junto com a matriz, mande o tamanho da caixa (`w × h`, em unidades do
template). O nativo faz o `cover` do vídeo dentro dessa caixa (centralizado,
mesma regra do `BoxFit.cover`) e aplica a matriz.

Teste de unidade obrigatório para a parte em Dart: um slot conhecido (posição,
escala, rotação) gera a matriz esperada.

### O que o nativo faz (`exportSlide`)

Entrada: caminho do vídeo, `trimStartMs`, `trimEndMs`, `muted`, PNG do overlay,
tamanho de saída (`slideWidth × slideHeight` em pixels), tamanho da caixa e a
matriz.

Com Media3 Transformer:

1. `MediaItem` com `ClippingConfiguration` do trim.
2. `EditedMediaItem` com `setRemoveAudio(muted || !hasAudio)`.
3. Efeitos de vídeo, nesta ordem lógica:
   1. Levar o frame para o tamanho de saída do slide.
   2. Posicionar o vídeo: `cover` dentro da caixa, depois a matriz. Fora da
      caixa pode ficar qualquer coisa (preto), porque o overlay cobre.
   3. `OverlayEffect` com um `BitmapOverlay` estático do PNG do overlay,
      ocupando o frame inteiro.
4. Saída: H.264 (`video/avc`), AAC quando houver som, 30 fps, no tamanho exato
   do slide, bitrate em torno de 10 Mbps. Arquivo no cache do app.
5. **HDR:** vídeos de celulares recentes costumam ser HDR. Configure o
   Transformer para converter HDR em SDR (tone mapping), senão as cores saem
   lavadas.

A conversão da matriz em pixels para o espaço que o Media3 usa (coordenadas
normalizadas, eixo Y invertido) é onde mora o risco de bug. Por isso o teste de
aceite 4 compara o primeiro frame do MP4 com o PNG que o app geraria com o
poster.

**Saída de emergência:** se compor posicionamento e overlay com os efeitos
prontos do Media3 ficar complicado demais, escreva um `GlEffect` próprio (um
shader que, para cada pixel de saída, amostra o vídeo pela matriz inversa, com
`cover` e preto fora da caixa) e use o `OverlayEffect` depois dele. Pergunte
antes de mudar de abordagem.

### Tela de export

`ExportScreen` hoje recebe um `DocumentRaster` e produz uma lista de PNG.
Passa a produzir uma lista de **itens**, cada um PNG ou MP4, na ordem do
carrossel:

- Slides sem vídeo: PNG, como hoje.
- Slides com vídeo: chamam `exportSlide` um de cada vez, com progresso próprio
  (o "developing" atual já mostra slide a slide; o slide de vídeo mostra a
  porcentagem).
- Rótulo do topo: hoje "1080 × 1350 · PNG". Com vídeo: "1080 × 1350 · PNG +
  MP4".
- Erro num slide de vídeo: a tela mostra o estado de falha que já existe, com a
  mensagem "Couldn't make the video for slide N.".
- Sair da tela no meio cancela o job nativo (`cancel`) e apaga os MP4
  parciais.

**Share:** `XFile` com `mimeType: 'video/mp4'` e nome `.mp4` para os itens de
vídeo. Manter os `fileNameOverrides` (o comentário em `_share` explica por quê).

**Save to Photos:** o `GallerySaver` ganha `saveVideo(path, name, dateTaken)`.
No `MainActivity.kt`, gravar em `MediaStore.Video` com o mesmo truque de
`DATE_TAKEN` e de ordem reversa que já existe para as fotos, para o carrossel
aparecer na ordem certa na galeria. Fotos e vídeos misturados precisam manter
a ordem entre si.

Os MP4 temporários do cache são apagados quando a tela de export fecha
(depois do share, já que o share pode ler o arquivo).

## Decisões

- **Grátis ou PRO.** Decidido (Igor, 2026-12-29): **vídeo só para PRO**, no
  mesmo fluxo da remoção de fundo (marca PRO e paywall).
- **Limite de 60 s.** Conferido em 2026-12-29, em guias de terceiros (não achei
  página oficial): o Instagram aceita até 60 s por vídeo de carrossel. **O
  carrossel do TikTok é só de fotos**: não aceita misturar vídeo.
- **Media3 1.9.2**, e não a estável mais nova: o `video_player` traz essa versão
  e o Media3 exige todos os módulos na mesma. Atualizar os dois juntos.
- **Um vídeo por slide e sem atravessar slides.** Decidido para esta fase.

## Testes

Seguir o estilo da suíte atual. `VideoService` é fake nos testes (sem canal,
sem arquivo de vídeo real: o fake devolve `probe` e posters prontos).

- `slot_content`: `withVideo`, `withVideoTrim`, `withVideoMuted`, `withImage`
  removendo o vídeo, `withVideo` removendo o recorte.
- Persistência: salvar e carregar com vídeo; arquivo de vídeo sumido cai no
  poster; limpeza ao fechar o editor mantém vídeo e poster atuais.
- Duplicar um slot com vídeo duplica o vídeo.
- Desfazer e refazer de pôr vídeo, trim e som.
- Inserção pela toolbar: um vídeo; vídeo com fotos; dois vídeos; segundo vídeo
  no mesmo slide.
- Barra de contexto de vídeo: Trim e Sound aparecem; Sound some sem áudio;
  Remove background some; free vê PRO e cai no paywall.
- Tela de trim: limites de 1 s e `kMaxClipDuration`; Done aplica com novo
  poster; Cancel não muda nada.
- **Fosco:** um golden ou checagem de pixel de um documento com slot de vídeo
  com opacidade 0,5, cantos arredondados e um texto por cima: o overlay
  calculado tem alpha 0 no meio do slot, 0,5 onde a opacidade age, 1 sobre o
  texto e fora do slot.
- **Placement:** matriz esperada para um slot com posição, escala e rotação
  conhecidas.
- Export: documento sem vídeo continua igual ao de hoje (todos os testes de
  export atuais passam sem mudança); documento com vídeo produz PNG e MP4 na
  ordem certa (com o fake); vídeo atravessando slides bloqueia com a mensagem.

Ao final, `flutter analyze` limpo e `flutter test` todo verde.

## Critérios de aceite (no aparelho)

1. Um vídeo de 20 s da câmera, gravado em pé, entra num slot em pé, com o
   mesmo enquadramento do poster.
2. Trim de 5 s a 12 s gera um MP4 de 7 s com aquele trecho.
3. Sound off gera um MP4 sem faixa de áudio; Sound on mantém o som original.
4. **O primeiro frame do MP4 bate com o PNG que o app geraria com o poster**:
   textos, molduras, cantos e rotação no mesmo lugar, sem deslocamento visível.
5. Um vídeo HDR (de um celular recente) sai com cores normais.
6. Um carrossel de 3 slides com o vídeo no slide 2 salva na galeria como foto,
   vídeo, foto, nessa ordem, e posta assim no Instagram.
7. Fechar e reabrir o projeto mantém vídeo, trim e som.
8. Sair da tela de export no meio não deixa arquivo parcial nem trava o app.
9. Exportar um projeto sem vídeo continua exatamente como antes.
10. Nenhuma alteração no editor web nem no schema do template.
