# Screenshot library sources

The App Store screenshots are taken with the app signed in to a local
Audiobookshelf server that holds this library: 35 books whose texts are in
the public domain, each with public-domain or CC0 cover artwork and a few
minutes of a public-domain recording. `build_library.py` makes it from
`catalog.json`, under `.screenshot-library/`, which is not committed. None
of it is in the app: the demo library that ships is separate, and its
sources are in `SpokenShelf/Demo/SOURCES.md`.

## Rules

- Every book was first published before 1931 by an author who died before
  1956, so each is in the public domain in the United States and wherever
  copyright lasts for the author's life plus 70 years.
- Every piece of artwork meets the same two tests (published before 1931;
  artist died before 1956, or unknown and published more than 120 years
  ago), or its holder released it under CC0. Nothing under CC BY, CC BY-SA
  or any NC or ND licence is used: those need a credit, and a screenshot
  has nowhere to put one.
- No modern edition's cover, no publisher's or retailer's mark, no film or
  television still.

## Cover artwork

Every image is from Wikimedia Commons. The "source page" is the file's page
there, which carries the licence statement quoted in the table; the exact
file fetched (Commons' own 1280 or 960 pixel rendition, as it asks scripts
to use) and its SHA-256 are in `catalog.json`, and the build refuses a file
that does not match.

What was done to each: `make_covers.swift` crops it to 1200 x 816 around
the point recorded in `catalog.json`, never stretching it, and sets it over
a coloured panel with the series, title and author in Literata and Manrope
(below). Paintings and colour plates keep their colours ("in colour").
Line drawings, engravings and wash drawings are reduced to grey, their
tones stretched, and printed in a dark ink and a pale paper colour chosen
for the series ("in two colours"). Books of one series share a panel
colour.

| Book | Artwork | Source page | Licence as the source gives it | Printed |
| --- | --- | --- | --- | --- |
| *Pride and Prejudice* | Marie Denise Villers (1774-1821), attributed. Marie Joséphine Charlotte du Val d'Ognes, oil painting, The Metropolitan Museum of Art, 1801 | <https://commons.wikimedia.org/wiki/File:Marie_Jos%C3%A9phine_Charlotte_du_Val_d%27Ognes_(died_1868)_MET_DP-416-001.jpg> | CC0 1.0 Universal Public Domain Dedication (Commons tags: CC-Zero) | In colour |
| *Emma* | Rose Adélaïde Ducreux (1761-1802). Self-Portrait with a Harp, oil painting, The Metropolitan Museum of Art, 1791 | <https://commons.wikimedia.org/wiki/File:Self-Portrait_with_a_Harp_MET_DP164843.jpg> | CC0 1.0 Universal Public Domain Dedication (Commons tags: CC-Zero) | In colour |
| *Sense and Sensibility* | Thomas Gainsborough (1727-1788). Elizabeth and Mary Linley (the Linley Sisters), oil painting, Dulwich Picture Gallery, about 1772 | <https://commons.wikimedia.org/wiki/File:Gainsborough,_Thomas_-_Elizabeth_and_Mary_Linley_-_Google_Art_Project.jpg> | Public domain (Commons tags: CC-PD-Mark; PD-Art (PD-old-100-expired); PD-old-100-expired) | In colour |
| *Persuasion* | Caspar David Friedrich (1774-1840). Mondaufgang am Meer (Moonrise over the Sea), oil painting, Alte Nationalgalerie, Berlin, 1822 | <https://commons.wikimedia.org/wiki/File:Mondaufgang_am_Meer_(C_D_Friedrich).jpg> | Public domain (Commons tags: CC-PD-Mark; PD-Art (PD-old-auto-expired); PD-old-100-expired) | In colour |
| *A Study in Scarlet* | George Hutchinson (1852-1942). Plate from A Study in Scarlet, second edition, Ward, Lock & Bowden, London, 1891 | <https://commons.wikimedia.org/wiki/File:A_study_in_scarlet,_Plate_1.png> | Public domain (Commons tags: PD US expired) | In two colours |
| *The Sign of the Four* | Unknown artist. Front cover of The Sign of Four, George Newnes edition, London, 1892 | <https://commons.wikimedia.org/wiki/File:The_Sign_of_Four_cover_1892.jpg> | Public domain (Commons tags: PD-UK; PD US expired) | In two colours |
| *The Adventures of Sherlock Holmes* | Sidney Paget (1860-1908). Illustration to The Man with the Twisted Lip, The Strand Magazine, 1891 | <https://commons.wikimedia.org/wiki/File:Sherlock_Holmes_-_The_Man_with_the_Twisted_Lip.jpg> | Public domain (Commons tags: CC-PD-Mark; PD-old-100-expired) | In two colours |
| *The Memoirs of Sherlock Holmes* | Sidney Paget (1860-1908). The Death of Sherlock Holmes, illustration to The Final Problem, The Strand Magazine, 1893 | <https://commons.wikimedia.org/wiki/File:Sherlock_Holmes_and_Professor_Moriarty_at_the_Reichenbach_Falls_-_Sidney_Paget.jpg> | Public domain (Commons tags: CC-PD-Mark; PD-old-100-expired) | In two colours |
| *The Hound of the Baskervilles* | Sidney Paget (1860-1908). The hound and Sir Hugo, illustration to The Hound of the Baskervilles, The Strand Magazine, 1901 | <https://commons.wikimedia.org/wiki/File:Houn-05_-_Hound_of_Baskervilles,_page_24.jpg> | Public domain (Commons tags: CC-PD-Mark; PD-old-70-expired) | In two colours |
| *The Return of Sherlock Holmes* | Sidney Paget (1860-1908). Illustration to The Adventure of the Empty House, The Strand Magazine, 1903 | <https://commons.wikimedia.org/wiki/File:The_Adventure_of_the_Empty_House_-_The_Arrest_of_Colonel_Moran.jpg> | Public domain (Commons tags: CC-PD-Mark; PD-Art (PD-old-100-expired); PD-old-100-expired) | In two colours |
| *Journey to the Center of the Earth* | Édouard Riou (1833-1900). Illustration to Voyage au centre de la Terre, Hetzel, Paris, 1867 | <https://commons.wikimedia.org/wiki/File:Journey_to_the_Center_of_the_Earth_by_Edouard_Riou_(151477037).jpg> | Public domain (Commons tags: CC-PD-Mark; PD-Art (PD-old-auto-expired); PD-old-100-expired) | In two colours |
| *From the Earth to the Moon* | Henri de Montaut (1825-1890), engraved by François Pannemaker. Illustration to De la Terre à la Lune, Hetzel, Paris, 1868 | <https://commons.wikimedia.org/wiki/File:Arrivee_Projectile_DTAL.jpg> | Public domain (Commons tags: CC-PD-Mark; PD-Art (PD-old-auto-expired); PD-old-100-expired) | In two colours |
| *Twenty Thousand Leagues Under the Sea* | Alphonse de Neuville (1835-1885) and Édouard Riou (1833-1900). Illustration to Vingt mille lieues sous les mers, Hetzel, Paris, 1870 | <https://commons.wikimedia.org/wiki/File:20000_squid_Nautilus_viewbay.jpg> | Public domain (Commons tags: CC-PD-Mark; PD-Art (PD-old-auto-expired); PD-old-100-expired) | In two colours |
| *Around the World in Eighty Days* | Alphonse de Neuville (1835-1885) and Léon Benett (1839-1916). Illustration to Le Tour du monde en quatre-vingts jours, Hetzel, Paris, 1873 | <https://commons.wikimedia.org/wiki/File:Around_the_World_in_Eighty_Days_(1873)_20.png> | Public domain (Commons tags: PD US expired) | In two colours |
| *The Time Machine* | Unknown artist. The sphinx stamped on the cover of The Time Machine, William Heinemann, London, 1895 | <https://commons.wikimedia.org/wiki/File:White_Sphinx.png> | Public domain (Commons tags: CC-PD-Mark; PD-old-70-expired) | In two colours |
| *The War of the Worlds* | Henrique Alvim Corrêa (1876-1910). Illustration to La Guerre des mondes, L. Vandamme, Brussels, 1906 | <https://commons.wikimedia.org/wiki/File:H_G_Wells_La_guerre_des_mondes_1906_(page_75_crop).jpg> | Public domain (Commons tags: CC-PD-Mark; PD-old-100-expired) | In two colours |
| *The Invisible Man* | Unknown artist. Front cover of The Invisible Man, C. Arthur Pearson, London, 1897 | <https://commons.wikimedia.org/wiki/File:TheInvisibleManonbookcover.jpg> | Public domain (Commons tags: CC-PD-Mark; PD Old (assumed)) | In colour |
| *The Adventures of Tom Sawyer* | True Williams (1839-1897). Frontispiece to The Adventures of Tom Sawyer, American Publishing Company, 1876 | <https://commons.wikimedia.org/wiki/File:Tom_Sawyer_1876_frontispiece_(cropped).jpg> | Public domain (Commons tags: CC-PD-Mark; PD-Art (PD-old-100-expired); PD-old-100-expired) | In two colours |
| *Adventures of Huckleberry Finn* | E. W. Kemble (1861-1933). Frontispiece to Adventures of Huckleberry Finn, Charles L. Webster, New York, 1885 | <https://commons.wikimedia.org/wiki/File:Adventures_of_Huckleberry_Finn_1885-Frontispiece_01.png> | Public domain (Commons tags: PD US) | In two colours |
| *A Connecticut Yankee in King Arthur's Court* | Daniel Carter Beard (1850-1941). Frontispiece to A Connecticut Yankee in King Arthur's Court, Charles L. Webster, New York, 1889 | <https://commons.wikimedia.org/wiki/File:Connecticut_Yankee_frontispiece_by_Beard.jpg> | Public domain (Commons tags: CC-PD-Mark; PD-old-80-expired) | In two colours |
| *Little Women* | May Alcott (1840-1879). Frontispiece to Little Women, Roberts Brothers, Boston, 1868 | <https://commons.wikimedia.org/wiki/File:Little_Women_-_frontispiece.png> | Public domain (Commons tags: CC-PD-Mark; PD-old-100-expired) | In two colours |
| *Little Men* | Unknown artist. Frontispiece to Little Men, Roberts Brothers, Boston, 1871 | <https://commons.wikimedia.org/wiki/File:Little_Men,_by_Louisa_May_Alcott_(1871)_-_frontispiece.jpg> | Public domain (Commons tags: CC-PD-Mark; PD-old-70-expired) | In two colours |
| *Jo's Boys* | Unknown artist. Illustration to Little Men (Nat with his violin), Roberts Brothers, Boston, 1871 | <https://commons.wikimedia.org/wiki/File:Little_Men,_by_Louisa_May_Alcott_(1871)_-_Nat.jpg> | Public domain (Commons tags: CC-PD-Mark; PD-old-70-expired) | In two colours |
| *The Wonderful Wizard of Oz* | W. W. Denslow (1856-1915). Front cover of The Wonderful Wizard of Oz, George M. Hill, Chicago, 1900 | <https://commons.wikimedia.org/wiki/File:The_Wonderful_Wizard_of_Oz_Book_Cover.jpg> | Public domain (Commons tags: PD US expired) | In colour |
| *The Marvelous Land of Oz* | John R. Neill (1877-1943). Front cover of The Marvelous Land of Oz, Reilly & Britton, Chicago, 1904 | <https://commons.wikimedia.org/wiki/File:Marvelous_land_of_oz.jpg> | Public domain (Commons tags: PD US) | In colour |
| *Ozma of Oz* | John R. Neill (1877-1943). "Dorothy related to them her own adventures", colour plate in Ozma of Oz, Reilly & Britton, Chicago, 1907 | <https://commons.wikimedia.org/wiki/File:Ozma_of_Oz_(1907)_p136.jpg> | Public domain (Commons tags: CC-PD-Mark; PD-old-70-expired) | In colour |
| *Alice's Adventures in Wonderland* | John Tenniel (1820-1914). A Mad Tea-Party, coloured illustration to Alice's Adventures in Wonderland, 1865, coloured about 1890 | <https://commons.wikimedia.org/wiki/File:Alice_with_Mad_Hatter_,_March_Hare_and_Dormouse_(Illustration_by_John_Tenniel).png> | Public domain (Commons tags: Author died more than 70 years ago public domain images; CC-PD-Mark; PD US expired) | In two colours |
| *Through the Looking-Glass* | John Tenniel (1820-1914). The Jabberwock, illustration to Through the Looking-Glass, Macmillan, London, 1871 | <https://commons.wikimedia.org/wiki/File:Jabberwocky.jpg> | Public domain (Commons tags: CC-PD-Mark; PD-old-100-expired) | In two colours |
| *A Christmas Carol* | John Leech (1817-1864). Scrooge's Third Visitor, hand-coloured etching in A Christmas Carol, Chapman & Hall, London, 1843 | <https://commons.wikimedia.org/wiki/File:Scrooges_third_visitor-John_Leech,1843.jpg> | Public domain (Commons tags: CC-PD-Mark; PD-Art (PD-old-auto-expired); PD-old-100-expired) | In colour |
| *Great Expectations* | John McLenan (1827-1865). "You young dog," said the man, illustration to Great Expectations in Harper's Weekly, 1860 | <https://commons.wikimedia.org/wiki/File:You-Young-Dog-Said-The-Man_Harpers-Weekly_1860.jpg> | Public domain (Commons tags: PD US expired) | In two colours |
| *A Tale of Two Cities* | Hablot Knight Browne, "Phiz" (1815-1882). The Wine-Shop, etching for A Tale of Two Cities, as reprinted in The Writings of Charles Dickens, Houghton Mifflin, 1859, reprinted 1894 | <https://commons.wikimedia.org/wiki/File:The_Writings_of_Charles_Dickens_v20_p162_(engraving).jpg> | Public domain (Commons tags: CC-PD-Mark; PD-Art (PD-old-auto-expired); PD-old-100-expired) | In two colours |
| *Les Misérables* | Émile Bayard (1837-1891). Cosette, illustration to Les Misérables, 1862, as printed 1886 | <https://commons.wikimedia.org/wiki/File:Emile_Bayard_-_Cosette.jpg> | Public domain (Commons tags: CC-PD-Mark; PD-old-100-expired) | In two colours |
| *Frankenstein* | Theodor von Holst (1810-1844). Frontispiece to Frankenstein, Colburn and Bentley, London, 1831 | <https://commons.wikimedia.org/wiki/File:Frontispiece_to_Frankenstein_1831.jpg> | Public domain (Commons tags: CC-PD-Mark; PD-Art (PD-old-100-expired); PD-old-100-expired) | In two colours |
| *Dracula* | Philip Burne-Jones (1861-1926). The Vampire, painting exhibited in London in the year Dracula was published, 1897 | <https://commons.wikimedia.org/wiki/File:Burne-Jones-le-Vampire.jpg> | Public domain (Commons tags: CC-PD-Mark; PD-Art (PD-old-auto-expired); PD-old-95-expired) | In two colours |
| *Treasure Island* | N. C. Wyeth (1882-1945). Jim Hawkins, Long John Silver and his parrot, illustration to Treasure Island, Charles Scribner's Sons, 1911 | <https://commons.wikimedia.org/wiki/File:NC_Wyeth_-_Jim_Hawkins,_Long_John_Silver_and_his_Parrot.jpg> | Public domain (Commons tags: CC-PD-Mark; PD-Art (PD-old-auto); PD-old-80) | In colour |

Where the picture is not an illustration of the book itself:

- *Pride and Prejudice*, *Emma*, *Sense and Sensibility* and *Persuasion*
  use paintings of their period (1772 to 1822), not illustrations of the
  novels. The illustrated editions on Commons at a usable size are line
  drawings for one of the four only, and the four are meant to look like a
  set.
- *Dracula* uses Philip Burne-Jones's painting The Vampire, shown in London
  in 1897, the year the novel came out. The first edition's cover is
  lettering only.
- *Jo's Boys* uses an illustration from *Little Men* (1871) of Nat with his
  violin; Nat is one of the boys the later book follows. No illustration
  of *Jo's Boys* itself was found on Commons.
- *The Time Machine* uses the sphinx stamped on the cloth of the first
  edition, and *The Sign of the Four*, *The Invisible Man*, *The Wonderful
  Wizard of Oz* and *The Marvelous Land of Oz* use the pictorial part of an
  original edition's front cover, with its lettering cropped away.

## Audio

No audiobook is downloaded or stored. Every book opens with the same clip,
about 225 seconds of the LibriVox recording of *Pride and Prejudice*
(section 1, "Chapters 1-3", read by Chris Goringe), which LibriVox
dedicates to the public domain:
<https://archive.org/details/pride_and_prejudice_librivox>, catalogue page
<https://librivox.org/pride-and-prejudice-by-jane-austen/>. It is the demo
library's clip, taken from `SpokenShelf/Demo/Fixtures/Audio/` (or, if that
is not in the checkout, cut from the same file on archive.org the way
`scripts/demo/make_audio.sh` does). The rest of each book is silence
generated by ffmpeg, to the length in `catalog.json`, so the app shows
realistic durations and chapters. Both are encoded as AAC at 8 kHz mono.

On every book but *Pride and Prejudice* the clip is from a different work,
and "LibriVox Volunteers" as narrator is catalogue data for the screenshots,
not a credit.

## Typefaces

Titles are set in Literata and the smaller lines in Manrope, from the font
files the app already bundles (`SpokenShelf/Resources/Fonts/`), both under
the SIL Open Font License 1.1; their licence texts are beside them.

## Catalogue text and the account

The descriptions in `catalog.json` were written for this project. The
lengths and chapter counts are close to the real books' but are not taken
from any recording. The account ("reader"), its progress, bookmarks,
playlist and collections are invented, and exist only on the local server
that `server.sh` starts.
