# Roadmap — paridade com o SCRL

Estado em **2026-12-29**, sobre o commit `c225b54`.

Este arquivo dá o contexto e a ordem das próximas features. **Não é a spec de
nenhuma delas.** Cada feature ganha a sua spec em `docs/feature-*.md` só quando
for implementada, para que nenhuma spec envelheça sobre um código que já mudou.

Regra para quem implementa: siga a spec da feature em andamento. Se algo não
estiver nela, pergunte; não puxe escopo de outras linhas deste roadmap.

## Por quê

O app é uma alternativa ao SCRL para Android. Os canais de distribuição são
Instagram, TikTok e Pinterest. A versão grátis não tem marca d'água, porque os
concorrentes do nicho também não têm.

## Ordem

| # | Feature | Spec | Status |
|---|---------|------|--------|
| 1 | Remover fundo da foto | [`feature-remove-bg.md`](feature-remove-bg.md) | concluída |
| 2 | Vídeo, fase 1: vídeo dentro de um slot, export MP4 por slide | [`feature-video-f1.md`](feature-video-f1.md) | concluída |
| 3 | Filtros e ajustes de foto e vídeo (presets, brilho, contraste, saturação, temperatura, fade) | [`feature-filters.md`](feature-filters.md) | concluída |
| 4 | Texto completo (espaçamento, entrelinha, contorno, sombra, fundo do texto) — app **e** editor web | [`feature-text.md`](feature-text.md) | concluída |
| 5 | Fundo de slide em gradiente (por slide e contínuo) — app **e** editor web | [`feature-gradient-and-share.md`](feature-gradient-and-share.md), Parte A | concluída |
| 6 | Compartilhar direto no Instagram e no TikTok | [`feature-gradient-and-share.md`](feature-gradient-and-share.md), Parte B | concluída |
| 7 | Vídeo, fase 2: export do carrossel como vídeo panorâmico rolando | [`feature-video-f2.md`](feature-video-f2.md) | concluída |

Duas melhorias pequenas podem entrar entre quaisquer itens:

- Exportar só os slides escolhidos: concluída.
- Busca no seletor de stickers e molduras.

### Notas por item

- **1 · Remover fundo.** ML Kit Subject Segmentation no aparelho, por um platform
  channel Kotlin próprio. Só PRO. O recorte aparece no lugar da foto no slot, e a
  foto original fica guardada para restaurar.
- **2 · Vídeo fase 1.** Vídeo num slot de imagem, com corte de início e fim e
  áudio original liga/desliga. As camadas estáticas são renderizadas como um
  overlay PNG transparente e compostas sobre o vídeo no código nativo, com o
  Media3 Transformer via platform channel. Não usar `ffmpeg_kit_flutter`
  (descontinuado). O preview usa `video_player` no slot.
- **3 · Filtros.** Se der, via `ColorFilter.matrix` no slot, igual no preview e
  no export. Deve funcionar sobre o vídeo do item 2.
- **4 e 5.** Mudam o schema do template, então o editor web
  (`collageweb`) precisa entender os campos novos.
- **7 · Vídeo fase 2.** Panorama estático rolando é barato. Panorama com vídeo
  dentro é composição de verdade.

## Fora do roadmap (por enquanto)

- **Música e trilha sonora.** O Instagram e o TikTok já oferecem bibliotecas
  licenciadas na hora de postar, e distribuir música no app traz problema de
  licença. No vídeo, só o áudio original do clipe.
- Desenho, Giphy, imagens de banco, travar camada, grid de feed (imagem
  dividida em vários posts) e formas além do retângulo.
- iOS. Ver [`play-launch-checklist.md`](play-launch-checklist.md).
