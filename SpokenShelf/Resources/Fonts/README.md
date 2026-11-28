# Bundled fonts

Both families are licensed under the SIL Open Font License 1.1; the licence
texts are next to the fonts and are shown in Settings, About, Licences.
Neither declares a Reserved Font Name, so the subsets keep their names.

| Family | Version | Source |
| --- | --- | --- |
| JetBrains Mono | 2.304 | https://github.com/JetBrains/JetBrainsMono/releases/tag/v2.304 (`fonts/ttf`) |
| Iosevka Term | 34.9.2 | https://github.com/be5invis/Iosevka/releases/tag/v34.9.2 (`PkgTTF-Unhinted-IosevkaTerm`) |

Four weights of each (Regular, Medium, SemiBold, Bold) are subsetted with
fontTools to Latin, Latin Extended-A and B, Greek, Cyrillic, general
punctuation, currency signs and a few arrows, which takes the eight files
from about 35 MB to about 580 KB. Characters outside the subset fall back to
the system font. Ligature features are dropped: `->` in a title should stay
two characters.

To rebuild a file from its original:

```sh
python3 -m fontTools.subset Original.ttf --output-file=Subset.ttf \
  --unicodes="U+0020-007E,U+00A0-024F,U+0370-03FF,U+0400-04FF,U+2000-206F,U+20A0-20BF,U+2190-2193,U+2212,U+2022,U+2026,U+00D7" \
  --layout-features='kern,mark,mkmk,ccmp,locl,tnum,pnum,frac' \
  --name-IDs='*' --notdef-outline --no-hinting
```
