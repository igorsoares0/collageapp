# Feature 1 — Remover fundo da foto

Parte do [roadmap](roadmap.md). Escrita sobre o commit `b0d6057` (2026-11-25).
Se o código citado aqui tiver mudado, confira antes de seguir a spec ao pé da
letra.

**Status (2026-12-29):** concluída. Suíte verde e validada por Igor no aparelho.

## Objetivo

O usuário seleciona uma foto no editor, toca em **Remove background** e a foto
vira um recorte do assunto (pessoa, objeto, pet) com fundo transparente. O que
estiver atrás do slot (cor do slide, outras camadas) passa a aparecer. Ele pode
voltar à foto original a qualquer momento, e o desfazer funciona como em
qualquer outra edição.

Tudo roda no aparelho, sem servidor e sem custo por uso.

## Escopo

**Entra:**

- `ImageLayer` (foto solta, com ou sem moldura), do template ou adicionada pelo
  usuário.
- Botão na barra de contexto da foto: **Remove background** / **Restore
  original**.
- Persistência do recorte no projeto e restauração da original.
- Gate PRO: só PRO remove; restaurar é livre (ver "Decisões").

**Não entra nesta versão:**

- Células de grid (`GridCell`). Hoje uma célula não pode ser selecionada
  sozinha (só o grid inteiro, ver `_selectedGridLayer`), então não há onde pôr o
  botão. Entra quando a seleção de célula existir.
- Borracha e pincel para corrigir o recorte à mão.
- Escolher um assunto entre vários. O recorte usa o foreground inteiro.
- Transformar o recorte em sticker solto ou em camada nova.
- Contorno ou sombra no recorte.
- iOS.

## Tecnologia

ML Kit Subject Segmentation, chamado por um **platform channel Kotlin próprio**
(`android/app/src/main/kotlin/studio/collage/collageapp/BackgroundRemover.kt`),
com a dependência
`com.google.android.gms:play-services-mlkit-subject-segmentation:16.0.0-beta1`.

Por que não o plugin `google_mlkit_subject_segmentation` (avaliado na 0.3.2):

- Não consulta nem dispara o download do modelo, e devolve o mesmo código para
  qualquer erro. A doc do Google diz que chamadas feitas antes do download "produce
  no results", o que viraria um falso "sem assunto".
- Gera o PNG na thread principal do Android.
- Foi feito para o Android Gradle Plugin 9.1; o projeto usa o 8.11.1.

O que importa saber:

- A API ainda está em **beta** e é só Android. Tudo bem para este app.
- O modelo **não vem no APK** (que cresce uns 200 KB): quem baixa é o Google Play
  services. O manifest pede o download já na instalação
  (`com.google.mlkit.vision.DEPENDENCIES` = `subject_segment`). Antes de cada
  recorte o canal confere com o `ModuleInstallClient` se o modelo está lá; se não
  estiver, pede o download e devolve `modelUnavailable`.
- O segmentador devolve só o **foreground bitmap** (assunto já recortado, fundo
  transparente). Sem máscaras por assunto, porque não usamos.

O recorte precisa ter o mesmo tamanho da entrada: assim ele entra no slot com
exatamente o mesmo enquadramento da original, e offsets, escalas, stretch e
rotação continuam valendo sem nenhuma conversão. A doc do Google não garante
isso, então o canal confere e devolve `failed` se vier diferente.

## Modelo de dados

O recorte é conteúdo do usuário, então mora no `SlotContent`, nunca no template.
**O editor web não muda.**

Em `lib/src/model/slot_content.dart`:

- Novo mapa `final Map<String, ImageProvider> cutouts;` (default `const {}`),
  com a chave sendo o `slotId`.
- `images[slotId]` continua sendo sempre a **foto original**. O recorte é uma
  camada de dados a mais, não um substituto.
- Acessor `ImageProvider? displayImageFor(String slotId) => cutouts[slotId] ?? images[slotId];`.
- `withCutout(String slotId, ImageProvider value)`.
- `withoutCutout(String slotId)`.
- `withImage(...)` passa a **remover** `cutouts[slotId]`. Trocar a foto descarta
  o recorte da foto antiga.
- Incluir `cutouts` em `_copy` e em `withoutPanelScopedOverrides` (é escopo de
  slot, então vai junto).

Renderização: todo lugar que pinta a foto de um slot passa a usar
`displayImageFor` em vez de `imageFor`. Pelo menos `_ImageSlot` em
`lib/src/rendering/template_canvas.dart`, a miniatura da barra de contexto em
`template_screen.dart` e a do painel de camadas em
`lib/src/widgets/layers_sheet.dart`. Procure todos os usos de `imageFor` e decida um por um:
quem **pinta** usa `displayImageFor`; quem só quer saber se o slot tem foto
(fluxos de preencher slots vazios, como `_content.imageFor(slot.slotId) == null`)
continua com `imageFor`.

O export (`lib/src/rendering/export.dart`) já gera PNG a partir do canvas, então
a transparência vem de graça. Confira com um teste.

## Persistência

Em `lib/src/api/project_store.dart`:

- O recorte é salvo como **PNG** (precisa de alpha), pelo mesmo `saveImage`,
  com nome único por operação, por exemplo
  `cut_<millis>_<seq>.png`. O mesmo motivo do comentário de `_persistImage`
  vale aqui: o `ImageCache` usa o caminho como chave e o histórico de desfazer
  ainda aponta para os arquivos antigos.
- `_encodeContent` grava `'cutouts': {slotId: fileName}`, como já faz com
  `images`.
- `_decodeContent` lê `cutouts`. Se o arquivo sumiu, a entrada é ignorada e o
  slot cai na original (não pode quebrar o canvas).
- **Não precisa subir a versão do schema do projeto.** Um app antigo que abra o
  projeto ignora a chave e mostra a original, o que é uma degradação aceitável.

Em `template_screen.dart`, `dispose()`: o conjunto `keep` passado para
`cleanupImages` precisa incluir os arquivos de `_content.cutouts`. Sem isso, o
recorte é apagado do disco ao fechar o editor.

Duplicar (`_duplicateSelected`): onde hoje o código copia
`imageFor(l.slotId)` para o slot novo, copiar também o `cutouts[l.slotId]`.

## Serviço

Novo arquivo `lib/src/api/background_remover.dart`, no mesmo padrão de
`EntitlementsService`: uma classe que é a única costura com o SDK, para os
testes substituírem por um fake sem platform channel.

```dart
enum CutoutOutcome { ok, noSubject, modelUnavailable, failed }

class CutoutResult {
  final CutoutOutcome outcome;
  final Uint8List? png; // só quando outcome == ok
  const CutoutResult(this.outcome, [this.png]);
}

class BackgroundRemover {
  /// Recebe os bytes da foto original (JPEG/PNG) e devolve o assunto recortado
  /// como PNG do mesmo tamanho, com fundo transparente.
  Future<CutoutResult> removeBackground(Uint8List imageBytes);
  void dispose();
}
```

Detalhes:

- Os bytes vão direto pelo canal, sem arquivo temporário. O lado nativo decodifica
  aplicando a rotação EXIF, porque o PNG devolvido não carrega EXIF.
- Decodificação, recorte e PNG rodam numa única thread de trabalho, fora da UI. Os
  pedidos entram em fila, para não segurar vários bitmaps grandes ao mesmo tempo.
- Bitmap vazio, ou sem nenhum pixel com alpha acima de um limiar baixo →
  `noSubject`.
- Modelo ainda não baixado → `modelUnavailable`.
- Qualquer outro erro, ou tempo esgotado → `failed`. Nunca deixar estourar para a
  UI.
- Injetar o serviço no `TemplateScreen` como já é feito com as entitlements,
  com um default real em produção.

## UX

Na barra de contexto da foto (bloco do `imageLayer` dentro de `_buildBottomBar` em
`template_screen.dart`), abaixo de **Replace photo**:

- Sem recorte: botão **Remove background** (ícone
  `Symbols.background_replace`). Para usuário free,
  com a marca PRO que o app já usa nos assets pagos (a "rouge PRO mark" de
  `insert_sheets.dart`).
- Com recorte: o mesmo lugar vira **Restore original**.
- Slot sem foto: botão não aparece.
- Processando: o botão mostra um indicador de progresso e fica desabilitado. O
  resto do editor continua usável. Se o usuário trocar a seleção ou fechar o
  editor antes do fim, o resultado é descartado sem aplicar (conferir `mounted`
  e se o slot ainda tem a mesma foto original de quando começou).
- Sucesso: aplica com `_edit(_content.withCutout(...))`, que já gera um passo de
  desfazer. Restore aplica `withoutCutout`, também com desfazer.

Mensagens (SnackBar, no tom curto que o app já usa):

| Resultado | Mensagem |
|-----------|----------|
| `noSubject` | "Couldn't find a subject in this photo." |
| `modelUnavailable` | "Getting background removal ready. Try again in a moment." |
| `failed` | "Couldn't remove the background. Try again." |

Em `modelUnavailable`, o canal nativo já dispara o download do módulo nessa hora
para a próxima tentativa funcionar.

A faixa da barra tem altura fixa (224). Para os dois botões caberem numa tela de
360 dp, eles têm 44 de altura (eram 48) e a dica de gestos fica em no máximo duas
linhas.

## Decisões

- **Só PRO.** Decidido por Igor em 2026-12-29. Mesmo fluxo dos assets e fontes
  pagas: o usuário free vê o botão com a marca PRO e o toque abre o
  `PaywallScreen`. **Restore original** não tem gate: quem perder o PRO ainda
  consegue voltar à foto.
- **Canal Kotlin próprio em vez do plugin.** Decidido por Igor em 2026-12-29. Os
  motivos estão em "Tecnologia".
- **Original preservada.** Decidido: `images` nunca é sobrescrito pelo recorte.
  Restaurar não pode depender de desfazer.

## Testes

Seguir o estilo da suíte atual. O `BackgroundRemover` entra como fake.

- `slot_content`: `withCutout`, `withoutCutout`, `displayImageFor`, e
  `withImage` limpando o recorte.
- `project_persistence`: salvar e carregar um projeto com recorte; arquivo do
  recorte sumido cai na original sem erro.
- Limpeza ao fechar o editor mantém os arquivos dos recortes.
- Duplicar uma foto com recorte duplica o recorte.
- Desfazer e refazer de remover e de restaurar.
- `paywall_gate_test`: usuário free toca no botão e cai no paywall; usuário PRO
  não.
- Barra de contexto: botão some sem foto; alterna entre os dois rótulos;
  indicador durante o processamento; cada resultado de erro mostra sua mensagem
  e não altera o conteúdo.
- Export de um slide com recorte: os pixels fora do assunto mostram o fundo do
  slide (pode ser um golden novo, ou uma checagem de pixel).

Ao final, `flutter analyze` limpo e `flutter test` todo verde.

## Critérios de aceite

1. No aparelho, com uma foto de pessoa e uma de objeto, o recorte aparece no
   slot com o mesmo enquadramento, e o fundo do slide aparece atrás.
2. Restore original volta exatamente à foto anterior.
3. Fechar e reabrir o projeto mantém o recorte.
4. O PNG exportado tem o recorte, sem halo branco ou preto em volta.
5. Usuário free é levado ao paywall.
6. Sem conexão no primeiro uso, a mensagem de "getting ready" aparece e nada
   quebra.
7. Nenhuma alteração no editor web nem no schema do template.

## Antes de publicar

O ML Kit coleta dados de diagnóstico (modelo do aparelho, identificador de
instalação, desempenho); ver a
[página de disclosure](https://developers.google.com/ml-kit/android-data-disclosure),
que não cita esta API especificamente. Revisar o formulário de Data safety e a
política de privacidade.
