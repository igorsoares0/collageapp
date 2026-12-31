# Home por categorias

Só **collageapp**, escrita sobre o commit `99245ad` (2026-12-30). Se o código
citado aqui tiver mudado, confira antes de seguir a spec ao pé da letra.

Protótipo aprovado:
<https://claude.ai/artifact/N9fg3APH94tXLr4Gpw6TEE> (telas "Discover" e "See
all"). As cores das capas e os nomes dos templates do protótipo são
inventados; vale o layout.

## Problema

A home atual (`lib/src/screens/gallery_screen.dart`, aba Discover) é uma
lista **vertical** editorial: um destaque e depois linhas num ritmo fixo de 5
tipos (larga com legenda à esquerda, par escalonado, sequência, larga com
legenda à direita, centralizada), num grid de 6 colunas. Dois problemas:

1. **Não escala.** Cada template ocupa de 300 a 450 pt de altura, então cabem
   1,5 a 2 templates por tela. O catálogo vai passar de **50 templates**: mais
   de 25 telas de rolagem.
2. **Capas pequenas.** A largura da capa é fixa pela coluna e a altura sai do
   formato. Num celular de 390 pt:
   - 16:9 fica com 220 × 124 (linha larga) ou 160 × 90 (par);
   - 4:5 e 1:1 no par ficam com 160 × 200 e 160 × 160;
   - 9:16 na sequência fica com 93 pt de largura por slide.

## Objetivo

- **Home:** o destaque, como hoje, e embaixo **um bloco por categoria** com
  **2 templates** lado a lado e um link **"See all →"**. Os blocos **não rolam
  para o lado**.
- **"See all":** uma tela com **grade de 2 colunas, estilo Pinterest**
  (masonry), com as categorias no topo para filtrar.
- **Os slides de cada template continuam deslizando** dentro da capa, em todas
  as capas (destaque, blocos da home e grade), como as capas paginadas de hoje.
- Nenhuma capa pequena demais, em nenhum formato.

O visual editorial do redesign "Folio"
(`docs/design_handoff_collage_studio_layer`) continua: tipografia, cores,
réguas, eyebrows, marca PRO, animação de entrada e de toque, `PageEdges`.
Muda a organização. Este documento **substitui** a regra do handoff de
alternar o ritmo de linhas (4+2, 3+3, full-bleed, 2+4) na Discover.

## Escopo

**Entra:**

- Home: masthead, destaque, blocos por categoria, nota final.
- Tela nova "See all" (`lib/src/screens/catalog_screen.dart`).
- Skeleton de carregamento dos blocos e da grade.
- Puxar para atualizar, estado offline e estado de erro, como hoje.

**Não entra:**

- Rolagem lateral de templates (de um template para o próximo). Ver
  "Decisões".
- Busca (fica para quando o catálogo passar de 60 templates).
- Ordenação escolhida pelo usuário, favoritos, "usados recentemente".
- Qualquer mudança na tela de preview, no editor, na aba Projects, na barra de
  baixo e na API.
- Mudar a ordem dos templates vinda da API.

## Home

De cima para baixo:

1. **Masthead**, como hoje (com o aviso offline e as configurações), mais um
   link discreto **"Browse all"** ao lado das configurações, que abre a tela
   "See all" sem filtro.
2. **Headline**, como hoje.
3. **Destaque**, exatamente como hoje (`_Featured`): o primeiro template da
   lista, com os slides deslizando para o lado.
4. **Um bloco por categoria** (ver abaixo).
5. **Nota final**, como hoje.

A **barra de categorias fixa no topo** (`_CategoryIndexDelegate`) **sai da
home**: os blocos já são as categorias. Ela passa a morar na tela "See all".

### Ordem dos blocos

- Um bloco por categoria, com os templates daquela categoria **na ordem da
  API** (que já vem com o mais novo primeiro). O template do destaque **não**
  aparece de novo no bloco dele.
- Ordem dos blocos: a categoria com **mais templates** primeiro; empate em
  ordem alfabética. Ver "Decisões".
- Templates sem categoria vão para um último bloco chamado **"More"**.
- Categoria que ficou vazia depois de tirar o destaque não vira bloco.

### O bloco

- Cabeçalho, com uma régua de 1 px (`rule`) em cima: o nome da categoria em
  Newsreader 24, a contagem ao lado em caption ("12 templates") e, à
  direita, **"See all →"**, que abre a tela "See all" já filtrada naquela
  categoria. O link tem área de toque de pelo menos 44 pt de altura.
- Abaixo, **uma linha** de templates, sem rolagem lateral, com a margem da
  tela (`AppSpace.margin`) dos dois lados.
- Espaço entre blocos: 44 pt.

### Quais templates entram na linha

Constante `kHomeBlockItems = 2`. A linha é montada assim, na ordem da
categoria:

1. Pegue o primeiro template.
2. **Se for horizontal** (proporção acima de 1,2; hoje, o 16:9): ele ocupa a
   linha **sozinho**, com a largura toda.
3. **Se não for**, ele forma um par com o **próximo template não horizontal**
   da categoria. Os horizontais pulados não aparecem no bloco (estão no "See
   all").
4. Se não houver par (a categoria tem só um template não horizontal), ele
   aparece sozinho, **centralizado**, com 250 pt de largura.

Essa regra é uma função pura (por exemplo `homeBlockRow(templates)` em
`lib/src/model/home_blocks.dart`), para testar sem widgets.

### Tamanho das capas na linha

Num celular de 390 pt (conteúdo de 350 pt):

| Caso | Largura | Altura |
|------|---------|--------|
| Par | `(conteúdo − gutter) / 2` = 170 | `170 / aspect` |
| Horizontal sozinho | conteúdo = 350 | `350 / aspect` |
| Não horizontal sozinho | 250 | `250 / aspect` |

Resultado, comparado com o pior caso de hoje:

| Formato | No par | Antes |
|---------|--------|-------|
| 9:16 | 170 × 302 | 93 de largura (sequência) |
| 4:5 | 170 × 213 | 160 × 200 |
| 1:1 | 170 × 170 | 160 × 160 |
| 16:9 | 350 × 197 (sozinho) | 160 × 90 |

- No par, as duas capas ficam **alinhadas embaixo** (a mais baixa desce), para
  as legendas ficarem na mesma linha.
- Arredondar as larguras para pixels inteiros do aparelho, como o `_Featured`
  já faz.
- A largura do par sai da largura real da tela, então em telas maiores as
  capas crescem.

### A capa

Reaproveitar `_FolioShell` e `_Cover`: carregamento do template pelo
`TemplateStore`, `Hero` para a transição até o preview, escurecimento no
toque, régua que se desenha no toque, `PageEdges`.

- **Os slides deslizam dentro da capa** (`pageable: true`), com os tracinhos
  de página embaixo (`_ticksFor`), que acompanham o slide atual. A home rola
  na vertical, então o arrasto lateral fica livre para a capa, como já
  acontece hoje nas capas paginadas.
- Legenda embaixo, da largura da capa: régua de 1 px; uma linha com o formato e
  a contagem ("4:5 · 5 SLIDES") e a marca PRO à direita; o nome do template em
  Newsreader 17 (até 2 linhas, com reticências).
- Sem o número "N° 07": com blocos, a numeração global perde o sentido. O
  destaque mantém o "N° 01 — Featured".
- Toque abre o preview, como hoje (`_openTemplate`).

### Desempenho

- O `CustomScrollView` da home usa `SliverList.builder` para os blocos, para
  uma home com 10 categorias não construir tudo de uma vez.
- Manter o `RepaintBoundary` das capas, como no código atual.
- Conferir com o Flutter DevTools num celular intermediário: rolar a home com
  10 blocos sem perder quadros.

## Tela "See all" (`catalog_screen.dart`)

- Topo: voltar (área de toque de 44 pt), o título em Newsreader 42 (a
  categoria filtrada, ou "Templates" sem filtro) e a contagem à direita.
- Logo abaixo, **fixa no topo ao rolar**: a barra de categorias que hoje está
  na home (`_CategoryIndexDelegate`, movida para um arquivo próprio em
  `lib/src/widgets/` para as duas telas usarem). "All" e as categorias com
  contagem. Vindo de um bloco, a categoria daquele bloco já aparece
  selecionada. Trocar a categoria troca o título.
- **Grade masonry de 2 colunas**:
  - Largura de coluna = `(larguraDaTela − 2 × margem − gutter) / 2` (~170 pt
    num celular de 390).
  - Altura de cada capa = largura / aspect.
  - Distribuição: cada template vai para a **coluna mais baixa** no momento
    (ordem aproximada da API, sem buracos), contando a capa e a legenda.
    Fazer isso com uma grade lazy: `MasonryGridView`/`SliverMasonryGrid` do
    pacote
    [`flutter_staggered_grid_view`](https://pub.dev/packages/flutter_staggered_grid_view),
    ou uma implementação própria se preferir não adicionar dependência.
    **Pergunte antes de adicionar o pacote.**
  - Espaço vertical entre itens: 26 pt.
  - Inclui o template do destaque (aqui é a lista completa).
- Capa: a mesma da home, com os slides deslizando e os tracinhos.
- Puxar para atualizar, estado offline e de erro: reaproveitar os da home.
- Estado vazio ("No templates in this category yet.") se o filtro não tiver
  nada.

## Skeleton

- Home: o destaque fantasma de hoje e, abaixo, **dois blocos fantasmas**, cada
  um com o cabeçalho e um par de blocos de 170 de largura (alturas 213 e 302),
  com a respiração de cor que o `_SkeletonFolios` já usa e parados com
  movimento reduzido.
- "See all": uma grade fantasma de 2 colunas com 6 blocos de alturas
  variadas.

## O que sai

Do `gallery_screen.dart`, deixam de ser usados e saem: `_RowKind`, `_rhythm`,
`_span`, `_RhythmRow`, `_WideFolio`, `_StackedFolio`, `_SequenceFolio`,
`_DocumentStrip` (se ninguém mais usar) e o `_SkeletonFolios` antigo (trocado
pelo novo). `_Featured`, `_FeaturedPages`, `_FolioShell`, `_Cover`, `_Masthead`,
`_Headline`, `_EndNote`, `_OutOfReach`, `_AppearFromBelow` e a barra de baixo
ficam.

Se o arquivo continuar grande, separe o bloco em
`lib/src/widgets/category_block.dart` e a capa com legenda em
`lib/src/widgets/template_folio.dart`.

## Decisões

- **Sem rolagem lateral de templates.** Decidido no protótipo: na home, os
  outros templates de uma categoria ficam no "See all". Assim o arrasto lateral
  fica sempre para os slides do template.
- **2 templates por bloco** (`kHomeBlockItems`). Decidido no protótipo; se
  ficar pouco, sobe para 4 (duas linhas), com a mesma regra repetida.
- **Ordem dos blocos.** Proposta: categoria com **mais templates primeiro**.
  Alternativas: ordem alfabética (como a barra de categorias hoje), ou uma
  ordem fixa definida pelo Igor no editor web (exigiria um campo novo na API,
  fora do escopo). **Igor confirma.**
- **Pacote de masonry.** Perguntar antes de adicionar.

## Testes

- `homeBlockRow`: dois não horizontais viram par; horizontal primeiro fica
  sozinho; horizontal no meio é pulado e o par usa o próximo não horizontal;
  categoria com um só não horizontal fica sozinho; categoria só com
  horizontais mostra o primeiro sozinho.
- Agrupamento: templates por categoria na ordem da API; o destaque fora do
  bloco dele; sem categoria vai para "More"; categoria vazia some; ordem dos
  blocos pela contagem com desempate alfabético.
- Tamanhos: par 170 de largura com alturas pelo formato; horizontal sozinho
  350; não horizontal sozinho 250 e centralizado; par alinhado embaixo;
  pixels inteiros.
- A capa do bloco pagina (arrastar para o lado troca o slide e os tracinhos
  acompanham) e a home continua rolando na vertical.
- Toque na capa abre o preview; "See all" abre a tela filtrada na categoria
  certa; "Browse all" abre sem filtro.
- "See all": filtro pela barra de categorias troca a grade e o título; grade
  de 2 colunas com cada item na coluna mais baixa; capa da grade pagina; estado
  vazio.
- Marca PRO some para quem é PRO, nos blocos e na grade.
- Skeletons, puxar para atualizar, offline e erro nas duas telas.
- Os testes atuais `gallery_card_carousel_test.dart` e
  `gallery_card_layout_test.dart` testam o ritmo antigo: **reescrever** para o
  layout novo, não apagar sem substituir.

Ao final, `flutter analyze` limpo e `flutter test` todo verde.

## Critérios de aceite (no aparelho)

1. A home fica como o protótipo: destaque, blocos com 2 templates (ou 1
   horizontal) e "See all →" em cada um.
2. Nenhuma capa da home fica com menos de 170 pt de largura, e nenhuma
   horizontal com menos de 350.
3. Em qualquer capa (destaque, bloco ou grade), arrastar para o lado passa os
   slides do template, sem travar a rolagem vertical.
4. A transição da capa para o preview (o `Hero`) continua funcionando a partir
   dos blocos e da grade.
5. Com 50+ templates (pode simular duplicando o índice num build de teste), a
   home tem uma altura que não cresce com o catálogo (só com o número de
   categorias), e o "See all" rola sem perder quadros num celular
   intermediário.
