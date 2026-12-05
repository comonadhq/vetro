# Vetro mark

The mark is two flat panes that lean into a V. It is drawn on a 512 grid. One path, nonzero fill, no transform.

## Master

[docs/assets/vetro-mark.svg](assets/vetro-mark.svg) is the master. The glyph is white on a transparent background. Use it at 32 px and above.

[docs/assets/vetro-mark-ink.svg](assets/vetro-mark-ink.svg) is the same drawing in `#171717`, for light backgrounds. [docs/assets/vetro-mark-current.svg](assets/vetro-mark-current.svg) uses `currentColor`. [docs/assets/vetro-mark.png](assets/vetro-mark.png) is a 1024 px render of the white master.

## 16 px master

[docs/assets/vetro-mark-16.svg](assets/vetro-mark-16.svg) is a taller, steeper drawing with a wider seam. [docs/assets/vetro-mark-16-ink.svg](assets/vetro-mark-16-ink.svg) is the same drawing in `#171717`.

Use this drawing only at 16 px and 32 px. The website favicon and the 16 px and 32 px macOS icons use it. Above 32 px, the Host icon uses the large drawing on the macOS tile.

## Glass hero

[docs/assets/vetro-mark-glass-hero.svg](assets/vetro-mark-glass-hero.svg) is the master with the right pane at 55% white. Use it only on a solid dark field, above about 128 px. It is not the master, the favicon, or an app icon. On a flat colour, drop the 55% and use the master: the seam keeps the two panes apart.

## Colour

White `#fff` on dark. Ink `#171717` on light. The iOS icon and the macOS tile use `#0a0a0a`. The favicon tile is `#000`.

## Minimum size

16 px, and only with the 16 px master. Do not draw the large master at 32 px or below.
