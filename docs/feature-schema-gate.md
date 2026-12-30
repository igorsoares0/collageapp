# Portão de versão para templates com efeitos de texto

Mexe nos **dois repos** (collageapp `ce4cffd` e collageweb `f6aef93`). O mesmo
arquivo vai no `docs/` dos dois. Faça **primeiro o app**, porque o portão
precisa estar na próxima atualização publicada.

## Problema

O app **já está publicado**, então existem versões antigas instaladas que
baixam os templates da API.

Uma versão antiga ignora os campos que não conhece. Com três campos da
[feature 4](feature-text.md) isso é perigoso:

- `stroke` (contorno),
- `shadow` (sombra),
- `background` (caixa atrás do texto).

Um texto branco que só aparece por causa do contorno ou da caixa de fundo fica
ilegível ou some na versão antiga. A falha é silenciosa: o template só aparece
errado para parte dos usuários.

Não precisam de portão:

- `letterSpacing` e `lineHeight`: na versão antiga o texto fica um pouco mais
  apertado ou solto, mas legível.
- `backgroundGradient`: a versão antiga desenha o `backgroundColor`, que
  continua no JSON como reserva.

A spec da feature 4 dizia para não subir a versão porque o app ainda não
tinha sido lançado. **Isso estava errado** e esta spec corrige.

## Como o portão funciona hoje

- O web grava `schemaVersion` como um **portão de capacidade**: um template com
  grid força a 3 (`serializeTemplate` em `lib/template/factory.ts`).
- O app esconde da galeria todo template com `schemaVersion` acima de
  `kSupportedSchemaVersion` (hoje 3), em `TemplateApi.parseIndex`
  (`lib/src/api/template_api.dart`).
- **O número 4 está reservado** para o formato contínuo (`ContinuousTemplate`
  no web, `Document` no app), que o app ainda não lê da API. Não usar.

## A solução

Duas peças:

1. **`schemaVersion: 5`** para templates que usam algum recurso novo. As
   versões antigas veem 5, maior que 3, e **escondem** o template. É o
   comportamento que queremos.
2. **`requires: string[]`**, a lista dos recursos que o template usa. O app
   novo aceita a 5 se conhecer **todos** os itens da lista. Assim, os próximos
   recursos entram só como mais um item, sem gastar outro número.

Significado da 5: o **mesmo formato** do v1/v2 (layers clássicas ou array de
`panels`), com tudo o que a 3 tem (grid incluído), **mais** os recursos de
`requires`.

Recursos conhecidos agora:

| id | Quando entra |
|----|--------------|
| `textEffects` | algum `TextLayer` tem `stroke`, `shadow` ou `background` |

```jsonc
{
  "schemaVersion": 5,
  "requires": ["textEffects"],
  // ... o resto como hoje (v1 classic ou v2 panels)
}
```

Sem recurso novo, nada muda: 1, 2 ou 3 como hoje, e sem `requires`.

## collageapp

- `lib/src/model/template.dart`: junto de `kSupportedSchemaVersion` (que
  **continua 3**), criar:

  ```dart
  /// Templates whose `requires` lists only these may use schemaVersion 5.
  const Set<String> kSupportedFeatures = {'textEffects'};

  bool isTemplateSupported(int schemaVersion, List<String> requires) =>
      schemaVersion <= kSupportedSchemaVersion ||
      (schemaVersion == 5 && requires.every(kSupportedFeatures.contains));
  ```

- `TemplateSummary` (`template_api.dart`) lê `requires` (ausente = lista
  vazia; ignorar itens que não sejam string).
- `parseIndex` troca a condição atual por `isTemplateSupported(...)`.
- `Template.fromJson` aceita a 5 normalmente (o formato é o mesmo) e guarda
  `requires` se for útil. Conferir que nada no parse depende de
  `schemaVersion <= 3`.
- **Não** mexer na 4 nem no `Document`.

Testes:

- `isTemplateSupported`: 1, 2 e 3 aceitos; 4 recusado; 5 com
  `['textEffects']` aceito; 5 com `['textEffects', 'algoNovo']` recusado; 5
  sem `requires` aceito; 6 recusado.
- `parseIndex` filtra conforme a tabela acima.
- Um template 5 com efeitos de texto abre e renderiza (pode reaproveitar um
  JSON dos testes de `text_look`).

## collageweb

- `lib/template/types.ts`: o `Template` (formato de painéis) ganha
  `requires?: string[]`, e uma constante:

  ```ts
  export const FEATURE_SCHEMA_VERSION = 5;
  export const KNOWN_FEATURES = ["textEffects"] as const;
  ```

- `serializeTemplate` (`lib/template/factory.ts`): calcular os recursos
  usados.

  ```ts
  const requires = [
    ...(panels.some((p) => p.layers.some(
      (l) => l.type === "text" && (l.stroke || l.shadow || l.background)))
      ? ["textEffects"] : []),
  ];
  ```

  Se `requires` não estiver vazio: `schemaVersion: 5` e `requires` no JSON,
  nos dois formatos (1 painel e vários). Se estiver vazio: exatamente como
  hoje (1/2/3), **sem** o campo `requires`. Atualizar o comentário que hoje diz
  que efeitos de texto não sobem a versão (em `types.ts`).

- `lib/template/validate.ts`:
  - aceitar `schemaVersion` 5 no formato de painéis, além de 1–3 (hoje recusa
    tudo acima de `CURRENT_SCHEMA_VERSION`);
  - continuar recusando 4 nesse formato;
  - `requires`, se existir, é lista de strings conhecidas;
  - como a regra que já existe para grid: texto com `stroke`, `shadow` ou
    `background` **exige** `schemaVersion` 5 com `textEffects` em `requires`.
    Assim, nenhum template com efeitos sai sem portão, nem por importação de
    arquivo.

- `normalizeTemplate` e `file-io.ts`: abrir um arquivo 5 para editar
  funciona. Ao salvar, `serializeTemplate` recalcula versão e `requires`
  (tirar os efeitos volta o template para 1/2/3).

- `app/api/templates/route.ts` (o índice que o app baixa): incluir
  `template_json->'requires' AS "requires"` no `SELECT`, para o app filtrar
  sem baixar o template inteiro.

- O editor **não precisa** tratar 5 como "mais nova que o suportado" em nenhum
  aviso.

Testes no web (não há suíte; no mínimo):

- `npm run lint` e `npm run build` limpos.
- No editor: um template sem efeitos salva como antes; ligar um contorno e
  salvar grava `schemaVersion: 5` e `requires: ["textEffects"]`; desligar e
  salvar volta para a versão anterior sem `requires`.
- `GET /api/templates` devolve `requires` nos templates 5.

## Templates já publicados

Se algum template com efeitos de texto já foi publicado antes do portão, ele
está sendo servido como 1/2/3 e as versões antigas o desenham errado. Conferir
no banco:

```sql
SELECT id, name, template_json->>'schemaVersion' AS v
FROM templates
WHERE published
  AND template_json::text ~ '"(stroke|shadow|background)"\s*:\s*\{';
```

Para cada um: abrir no editor e salvar de novo, para o `serializeTemplate`
gravar a 5. **Atenção:** enquanto o app novo não estiver instalado na maioria
dos aparelhos, quem não atualizou deixa de ver esse template. É o
comportamento certo, mas vale saber.

## Ordem de publicação

1. App com o portão, junto da atualização das 6 features.
2. Web com o portão (deploy).
3. Só então publicar templates com efeitos de texto.

## Critérios de aceite

1. Um app **antigo** (a versão publicada hoje) não mostra um template com
   contorno, sombra ou fundo de texto. Os outros templates continuam
   aparecendo.
2. O app novo mostra e renderiza esse template.
3. Templates sem efeitos continuam com a mesma versão e aparecem nos dois
   apps.
4. O validador do web recusa um template com efeitos e `schemaVersion` 3.
