# Third-party material in the FliPhoto website

Everything the site needs is served from this directory. At runtime the pages make no requests to
any other host: no CDN, no web fonts, no analytics, no cookies. The only outbound URLs are ordinary
links the visitor can choose to click (GitHub, the font and sound sources below).

## Font

| File | Source | License |
| --- | --- | --- |
| `assets/fonts/fliphoto-numerals-black.woff2` | Playfair Display by Claus Eggers Sørensen, <https://github.com/clauseggers/Playfair-Display> (the copy bundled with the app at `app/src/main/res/font/playfair_display.ttf`) | SIL Open Font License 1.1, full text in `assets/fonts/OFL.txt` |

This is a Modified Version under the OFL: the variable font was instanced at weight 900, subset to
Basic Latin plus `·–—‘’“”…×`, and converted to WOFF2. Because "Playfair Display" is a Reserved Font
Name, the modified font is renamed **FliPhoto Numerals** (family name inside the file and in
`site.css`). It is used only for numerals, years and month names on the book and in the mock
screens. All other text uses the visitor's system fonts.

## Sounds

| File | Source | License |
| --- | --- | --- |
| `assets/sfx/fliphoto-page-lift-1.wav`, `fliphoto-page-lift-2.wav`, `fliphoto-page-land-1.wav`, `fliphoto-page-land-2.wav` | Cut from "RPG Audio" by Kenney, <https://kenney.nl/assets/rpg-audio>, using the app's `scripts/dev/make_real_sfx.py`; copied unchanged from `app/src/main/res/raw/` | CC0 1.0 (public domain dedication) |
| `assets/sfx/fliphoto-trash.wav` | Synthesised by the app's own `scripts/dev/synth_sfx.py` (`sfx_trash_whoosh`) | Part of FliPhoto |

Sounds are off by default and are only fetched (from this site) after the visitor turns on the
page-turn sound.

## Images

| File | Source |
| --- | --- |
| `assets/img/fliphoto-icon-*.png`, `fliphoto-icon-256.webp`, `fliphoto-apple-touch-icon.png` | FliPhoto's own app icon (Amber Gold), resized |
| `assets/img/fliphoto-og-zh.jpg`, `fliphoto-og-en.jpg` | Rendered from the site's own hero (CSS, app icon and the demo photos below) |
| `assets/img/fliphoto-paper-grain.webp` | Generated noise texture |

### Demo photos

The photos in the demo book, the shelf covers, the photo wheel and the phone sketches are stock
photos from [Unsplash](https://unsplash.com), published under the
[Unsplash License](https://unsplash.com/license): free to use, including commercially, with no
permission or attribution required. They may not be sold without significant modification or used
to build a competing photo service. We credit the photographers anyway.

They were fetched through Lorem Picsum (https://picsum.photos), which serves a fixed set of
Unsplash photos, then resized and re-encoded to WebP with all metadata removed. Files are in
`assets/photos/` (`-s` is 320 px on the long edge, `-m` is 1000 px), and `assets/css/photos.css`
maps each one to a CSS class. None of them shows a recognisable person, and none is a FliPhoto
user's photo or a screenshot.

| File | Photographer | Original |
| --- | --- | --- |
| `sunset-0-s.webp`, `-m.webp` | Leah Tardivel | https://unsplash.com/photos/v8-AqxWvb6A |
| `sunset-1-s.webp`, `-m.webp` | Jenna Beekhuis | https://unsplash.com/photos/Bm0Ja6LZWl4 |
| `mountains-0-s.webp` | Christian Joudrey | https://unsplash.com/photos/mWRR1xj95hg |
| `mountains-1-s.webp`, `-m.webp` | Sven Scheuermeier | https://unsplash.com/photos/VNseEaTt9w4 |
| `mountains-2-s.webp` | Samuel Zeller | https://unsplash.com/photos/YN_JWPDYVoM |
| `forest-0-s.webp`, `-m.webp` | Jon Ottosson | https://unsplash.com/photos/JU2MgHOHDsw |
| `forest-1-s.webp` | Sam Wheeler | https://unsplash.com/photos/WePxTF-kKks |
| `snow-0-s.webp`, `-m.webp` | Ali Inay | https://unsplash.com/photos/yNaGxHqjOuw |
| `snow-1-s.webp` | Sylwia Bartyzel | https://unsplash.com/photos/OdAqbedkfiA |
| `citynight-0-s.webp`, `-m.webp` | Dmitry Sytnik | https://unsplash.com/photos/bW2vHKCxbx4 |
| `citynight-1-s.webp` | Anders Jildén | https://unsplash.com/photos/nrLtvA05jk8 |
| `blossom-0-s.webp`, `-m.webp` | Rula Sibai | https://unsplash.com/photos/-vq7mi4oF0s |
| `blossom-1-s.webp` | Arvee Marie | https://unsplash.com/photos/YnfGtpt2gf4 |
| `beach-0-s.webp`, `-m.webp` | Sarah Bürvenich | https://unsplash.com/photos/vigsqYux_-8 |
| `beach-1-s.webp` | Paula Borowska | https://unsplash.com/photos/04paG2PxKGs |
| `field-0-s.webp`, `-m.webp` | Jared Erondu | https://unsplash.com/photos/LoMs1_wq3tU |
| `field-1-s.webp` | Zugr | https://unsplash.com/photos/kmF_Aq8gkp0 |
| `autumn-0-s.webp`, `-m.webp` | Rula Sibai | https://unsplash.com/photos/nIkuMWT4Imc |
| `autumn-1-s.webp` | Sebastian Unrau | https://unsplash.com/photos/CoD2Q92UaEg |
| `food-0-s.webp` | Monstruo Estudio | https://unsplash.com/photos/lQy6mHZ7fYk |
| `food-1-s.webp`, `-m.webp` | Webvilla | https://unsplash.com/photos/hv1MrBzGGNY |
| `cake-0-s.webp` | Jeffrey Deng | https://unsplash.com/photos/h6t2dbYgDuc |
| `cake-1-s.webp` | Olenka Kotyk | https://unsplash.com/photos/eqsEZNCm4-c |
| `window-0-s.webp` | Martin Wessely | https://unsplash.com/photos/NYxxuBSQzp4 |
| `window-1-s.webp` | David Mao | https://unsplash.com/photos/m0l5J8Lqnzo |
| `cat-0-s.webp` | Matthew Wiebe | https://unsplash.com/photos/2Ts5HnA67k8 |
| `cat-1-s.webp`, `-m.webp` | Matthew Wiebe | https://unsplash.com/photos/U5rMrSI7Pn4 |
| `nightsky-0-s.webp` | Nelly Volkovich | https://unsplash.com/photos/ZSMgNjYrHRM |
| `lake-0-s.webp`, `-m.webp` | Ales Krivec | https://unsplash.com/photos/DgtRKZOOE0w |
| `lake-1-s.webp` | Alberto Restifo | https://unsplash.com/photos/Ni4NgA64TFQ |
| `flower-0-s.webp` | Leigh Kendell | https://unsplash.com/photos/-So60UAgCtU |
| `flower-1-s.webp` | Steven Spassov | https://unsplash.com/photos/tVIqMgGlAG0 |
| `coffee-0-s.webp` | Padurariu Alexandru | https://unsplash.com/photos/k0SwnevO_wk |
| `coffee-1-s.webp` | Carli Jean | https://unsplash.com/photos/UWRqlJcDCXA |
| `fireworks-0-s.webp` | kazuend | https://unsplash.com/photos/tsMVvBbpyGM |
| `rain-0-s.webp` | Riley Briggs | https://unsplash.com/photos/cSe3oKQ03OQ |
| `dunes-0-s.webp` | Dyaa Eldin Moustafa | https://unsplash.com/photos/mR_HR8NZwg8 |
| `sea-0-s.webp`, `-m.webp` | Raining Huang | https://unsplash.com/photos/CUwuO2mxTds |
| `balloon-0-s.webp`, `-m.webp` | Austin Ban | https://unsplash.com/photos/0fjGQmYCRW8 |

## Code

`assets/css/site.css`, `assets/css/photos.css` and `assets/js/site.js` are written for this site and use no libraries or
frameworks.
