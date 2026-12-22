# Paper Finder

A macOS menu bar app that finds free, legal PDFs of research papers. Paste a DOI, arXiv id,
publisher link or paper title; it searches 15 open-access sources at once, checks that each
link really returns a PDF, and lets you open, download or star the result. It leans towards
engineering literature (NASA, US DOE, engrXiv, TechRxiv, arXiv eess, HAL and others).

## Features

- **One box, any input.** DOI, `arXiv:` id, publisher URL, plain title or a pasted citation.
  Copy something, open the menu, and it's searched automatically.
- **15 sources in parallel,** with duplicates merged and each copy labelled Published,
  Accepted or Preprint.
- **Verified links.** The app peeks at each PDF link to confirm it is a real PDF, and ranks
  verified ones first.
- **Starred library.** Save papers by DOI into a folder tree you can also browse in Finder,
  with the PDF linked to its DOI.
- **Brand kit.** One `brandkit.json` controls the look, every icon, all interface text,
  the window size, which sources run and the "More" menu links.
- **Fast.** Per-source time limits, an early finish once a verified PDF is found, and
  trimmed API responses.

## Build and run

Needs macOS 13 or later, the Xcode Command Line Tools (`xcode-select --install`) and
`python3` (included with the tools).

```bash
cd PaperFinder
chmod +x build.sh
./build.sh
open "dist/Paper Finder.app"
```

`UNIVERSAL=1 ./build.sh` builds for Apple Silicon and Intel together (needs full Xcode).

The app has no Dock icon; look for the icon in the menu bar. The build is ad-hoc signed for
personal use, so on first launch macOS may block it: right-click the app, choose Open, and
confirm. Drag it into Applications to keep it, and switch on "Open at login" in Settings
if you like.

## Using it

1. Copy a DOI, link, arXiv id or title.
2. Click the menu bar icon. The clipboard is searched automatically, or paste into the
   box and press Return.
3. Results are grouped into **PDFs** and **Web pages**. Each row has buttons to open it in
   your browser, download the PDF, and copy the link. Hover a row to see which sources found it.
4. Click the "N sources searched" line to see each source's status, timing and any error.

Status icons on a row: a green seal means the link was verified as a PDF, a globe means it
opens a web page, a padlock means the site blocks automated checks (it usually works in a
browser), and a red triangle means it didn't respond.

### Settings (gear icon)

| Setting | What it does |
|---|---|
| Email | Needed for Unpaywall, the biggest source. Also speeds up Crossref and OpenAlex. |
| Library proxy | Your university's EZproxy/OpenAthens prefix. Adds a Library button that opens the paper through your own login. Use `{url}` where the link must be encoded in the middle. |
| CORE API key | Optional, free from core.ac.uk. Turns on CORE. |
| Library | Where starred papers are kept. |
| Downloads | Where non-starred PDFs are saved. |
| Toggles | Search the clipboard on open, verify links, show in Finder after download, save the PDF when starring, open at login. |
| Brand kit | Edit, Reload, Show and Reset for `brandkit.json`. |

## Sources

| Source | Why it's here |
|---|---|
| Unpaywall | Open-access copies of nearly any DOI (needs your email) |
| OpenAlex | Every OA location, including institutional repositories |
| CORE | Large repository aggregator (needs a free API key) |
| arXiv | Preprints, including electrical engineering & systems science |
| NASA NTRS | Aerospace and mechanical technical reports |
| OSTI.gov | US DOE: energy, materials, nuclear, power |
| engrXiv | The open engineering preprint server |
| TechRxiv | IEEE's engineering preprint server (via figshare) |
| Semantic Scholar | Extra OA PDF links |
| Internet Archive | Scholar Archive: preserved copies of millions of papers |
| DOAJ | Articles in fully open-access journals |
| Europe PMC | Biomedical engineering |
| HAL | French open archive, strong in engineering |
| Zenodo | Preprints, theses, reports |
| bioRxiv / medRxiv | Bioengineering preprints (bioRxiv DOIs only) |

Crossref is also used to read a paper's details, and publisher PDFs are listed when Crossref
says they carry a Creative Commons licence. Sources that can't apply to a paper (for example
bioRxiv for a non-bioRxiv DOI) are left out of the search rather than listed as skipped.

The **More** menu opens searches on other sites in your browser (Google Scholar, CORE,
Semantic Scholar, engrXiv, TechRxiv, NASA NTRS, OSTI.gov, IEEE Xplore). You can change
the list in `brandkit.json`.

## Library

Tap the star on a paper to save its DOI to your library. The library is an ordinary folder
(default `~/Documents/Paper Finder Library`) and its sub-folders are your collections.

- Click the star to file the paper in the collection you used last, or open the star's menu
  to pick a collection or make a new folder.
- The books icon in the footer opens the library: browse the folder tree, filter, move
  papers between collections, open a PDF, or search again for a paper that has none yet.
- Each starred paper is a small `Name.paper.json` file holding its DOI, title, authors,
  year and venue. A PDF downloaded for it is saved beside it as `Name.pdf` and linked in
  that record. With "Save the PDF when I star a paper" on (the default), starring also
  downloads the best verified PDF found so far.
- Every PDF the app downloads also gets its DOI written into its Finder comment, so it can
  be found by DOI in Spotlight even after it leaves the library.
- Because it is all plain files, you can reorganise in Finder and the app re-reads the
  folder. Removing a star moves only the details file to the Bin; the PDF stays.

macOS asks once for permission to use your Documents folder.

## Brand kit

`brandkit.json` holds the look and the features:

| Section | Controls |
|---|---|
| `app` | Name, menu bar icon, optional menu bar title |
| `window` | Panel width and height, padding, spacing, corner radius, light/dark/system appearance |
| `typography` | Font design (default, rounded, serif, monospaced) and four sizes |
| `colors` | Accent, success, warning, danger, muted, row background, as `#RRGGBB` or `"system"` |
| `icons` | Every icon in the app |
| `text` | Every label and message (placeholders such as `{n}` are filled in by the app) |
| `features` | Which sources run, time limits, early finish, badges, recents, library on/off, the More menu links |

How it works:

- On first launch the app writes its copy to
  `~/Library/Application Support/PaperFinder/brandkit.json`. Edit it from Settings → Brand
  kit. Saved changes load the next time you open the menu, or press Reload.
- You only need the keys you want to change. Anything missing falls back to the defaults,
  and a mistake in the file shows an error in Settings instead of breaking the app.
  Reset restores the defaults (and discards your edits). Lists such as `moreLinks` replace
  the default list as a whole, so a long-lived copy won't pick up new default entries
  until you add them or Reset.
- Icons are SF Symbol names (browse them in Apple's free SF Symbols app) or a path to a
  `.png`, `.pdf` or `.svg`. Relative paths are relative to the folder holding the file.
  Image files are drawn as single-colour template icons.
- The panel has a fixed size, with the content scrolling inside it, so the window never
  resizes or jumps as results arrive.
- The `brandkit.json` in the project folder is the built-in default. `./build.sh` bakes it
  into the app via `tools/embed_brandkit.py`, which also checks it matches the app's
  schema and stops the build with a message if it doesn't.

Useful switches:

```json
"features": {
  "sources": { "HAL": false },
  "sourceTimeoutSeconds": 8,
  "sourceTimeouts": { "CORE": 15 },
  "fastFinishSeconds": 6,
  "showTimings": true,
  "showLibrary": true
}
```

## Speed

- Sources run in parallel. A DOI or arXiv id starts them immediately instead of waiting for
  the title lookup; only sources that search by title (arXiv, NASA NTRS, engrXiv) wait for it.
- Each source has a time limit (`sourceTimeoutSeconds`, with per-source overrides in
  `sourceTimeouts`). Link checks give up after 6 seconds.
- Once a verified PDF is on screen and `fastFinishSeconds` have passed, the search stops
  waiting for slow sources, which then show as "stopped early". Set it to 0 to always wait.
- Responses are trimmed to the fields the app uses.
- If one source is always slow, check its time on the summary line and switch it off under
  `features.sources`.

## Privacy and network

The app talks only to the services listed above and to the links it finds. Your email, if
you set one, is sent only to Crossref, OpenAlex and Unpaywall, which ask for a contact
address. Your CORE key goes only to CORE. Nothing is sent to any server of mine, and the
library lives in your own folders.

## Project layout

| Path | Contents |
|---|---|
| `Sources/PaperFinder/` | The app: input parsing, metadata lookup, source finders, library, views |
| `brandkit.json` | Default look, icons, text and feature switches |
| `tools/embed_brandkit.py` | Bakes `brandkit.json` into the app and checks its schema |
| `Resources/concierge.icns` | App icon |
| `build.sh` | Builds `dist/Paper Finder.app` |

## Limits and troubleshooting

- **Free and legal only.** Nothing here touches Sci-Hub or similar, and the app does not try
  to get around sites' bot protection. It doesn't scrape publisher pages or ResearchGate.
- **Publisher links without a DOI** (IEEE, ScienceDirect and others) are first looked up in
  Semantic Scholar and OpenAlex. If that finds nothing, paste the DOI or the title instead.
- **A source shows an orange chip.** Click the summary line to read the error. HTTP 401 or
  403 usually means a rejected key, 429 a rate limit, "no answer after Ns" a slow server.
  The other sources keep working.
- **Unpaywall or CORE missing.** They need your email or an API key; a hint appears under
  the paper with a link to Settings.
- **Less certain parts.** The NASA NTRS, OSTI, engrXiv, TechRxiv, DOAJ, Internet Archive and
  CORE lookups, and the URL lookups via Semantic Scholar and OpenAlex, were written from
  memory of their public APIs. If one stops returning results, its chip turns orange.
- **Icon still generic** after building: run `touch "dist/Paper Finder.app"` or move the
  app to Applications, because macOS caches icons.
- **Build errors:** this code was written without a Mac to compile it on. If something fails
  to build, the error message points at the file and line.
