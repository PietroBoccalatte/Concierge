# Paper Finder

A macOS menu bar app that finds free, legal PDFs of research papers. Search using URLs, DOIs or Paper titles. The app will then search for the paper across 15 open source databases (which don't violate copyright law) and verifies if a link returns a PDF. All results are shown with priority given to PDF results. Focuses mainly on engineering libraries (Due to dev's needs) but covers many areas

## Features
- **15 sources in parallel,** with duplicates merged and results labelled Published,
  Accepted or Preprint.
- **Verified links.** The app looks at each PDF link to confirm it is a real PDF, and ranks
  verified ones first.
- **Starred library.** Save papers by DOI into a folder tree you can also browse in Finder,
  with the PDF linked to its DOI.
- **One Config File** One `brandkit.json` controls the look of the app all in one file.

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

**Blocked by MacOS**
The build is ad-hoc signed for personal use. 
On the first run, MacOS may flag it so right click the app and choose "Open"

The app can also be dragged from the "build" folder into the "Applications" folder

## Using it

1. Copy a DOI, URL or Title.
2. Click the menu bar icon. The clipboard is automatically searched so it should instantly search. Alternatively you can type or paste a query in the search bar.
4. Results are grouped into **PDFs** and **Web pages**. Each row has buttons to open them in
   your browser or download the PDF. You can also see which source it was found from.
5. Click the "N sources searched" line to see each source's status, time taken and any errors.

**Status icons on a row:** 
Green Tick Seal: Verified PDF
Globe: Opens a webpage
Lock: The app was unable to check what the link leads to
Error Triangle: Something went wrong... (Site didn't respond)


### Settings

| Setting | What it does |
|---|---|
| Email | Needed for Unpaywall, the biggest source. Also speeds up Crossref and OpenAlex. |
| Library proxy | You can add a library proxy which gives the option of opening the paper through your institution login if your. Uses EZproxy/OpenAthens prefix. |
| CORE API key | Free from core.ac.uk. Allows you to use CORE. OPTIONAL |
| Library | Where saved papers are kept. |
| Downloads | Where non-saved PDFs are saved. |
| Toggles | Customise the app and change some features |
| Config |Modify the look of the app with a JSON file |

## Sources

Unpaywall (Requires Email), OpenAlex, CORE (Requires free API), arXiv,NASA NTRS, OSTI.gov, engrXiv, TechRxiv, Semantic Scholar, Internet Archive, DOAJ, Europe PMC, HAL, Zenodo, bioRxiv / medRxiv 

The **More** menu searches other sites on your browser such as Google Scholar and IEE Xplore. The list of sites that are searched can be modified in `brandkit.json`.

## Library

Tap the star on a paper to save its DOI to your library. The library is an ordinary folder
(default `~/Documents/Paper Finder Library`) and its sub-folders are your collections.

- Clicking the star next to a result saves a paper to our las used library folder. You can modify this in settings.
- The books icon in the footer opens the library: browse the folder tree, filter, move
  papers between collections, open a PDF, or search again for a paper that has none yet.
- Each starred paper is a small `Name.paper.json` file holding its metadata like DOI, title, authors,
  year and venue. A PDF downloaded for it is saved beside it as `Name.pdf` and linked in
  that record.
- Because it is all plain files, you can reorder them in Finder. Removing a star moves only the details file to the Bin so the PDF stays (It doesn't show up in the app basically).

macOS asks once for permission to use your Documents folder.

## Brand kit

`brandkit.json` controls the app appearance:

| Section | Controls |
|---|---|
| `app` | Name & menu bar icon |
| `window` | Panel width and height, padding, spacing, corner radius, light/dark/system appearance |
| `typography` | Font design (default, rounded, serif, monospaced) and 4 sizes |
| `colors` | Accent, success, warning, danger, muted, row background, as `#RRGGBB` or `"system"` |
| `icons` | Every icon in the app |
| `text` | Every label and message (placeholders such as `{n}` are filled in by the app) |
| `features` | Which sources run, time limits, early finish, badges, recents, library on/off, the More menu links |

All icons are Apple SF Symbols


## Speed

- Sources run in parallel. Sources that accept the DOI start searching immediately instead of waiting for the paper title like other sources.
- Each source has a time limit. Link checks give up after 6 seconds.
- Once a verified PDF is on screen and the timeout has passed the search stops
  waiting for slow sources, which then show as "stopped early". Set it to 0 to always wait.
- Responses are trimmed to the fields the app uses.
- If one source is always slow, check its time on the summary line and switch it off under
  `features.sources`.

## Privacy and network

The app talks only to the services listed above and to the links it finds. Your email, if
you set one, is sent only to Crossref, OpenAlex and Unpaywall, which ask for a contact
address. Your CORE key goes only to CORE. Nothing is sent to any server of mine, and the
saved library is stored locally on your Mac.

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
- **A source shows an orange chip.** Click the summary line to read the error. HTTP 401 or
  403 usually means a rejected key, 429 a rate limit, "no answer after Ns" a slow server.
  The other sources keep working. You can raise the timeout if you want in Brandkit.json
- **Unpaywall or CORE missing.** They need your email or an API key; a hint appears under
  the paper with a link to the settings. Other sources work anyways
- **Icon not rendering** after building: run `touch "dist/Paper Finder.app"` or move the
  app to Applications, because macOS caches icons.
- **Build errors:** These should not happen as this app has been tested. If something breaks feel free to raise an issue on this repo or send me an email at pietro.a.f.boccalatte@gmail.com I'll try to fix it!

## License

This software is provided as is under the General Public License Version 3 (GPL v3). It is a copyleft license. Commercial license are available. Contact pietro.a.f.boccalatte@gmail.com for more information.

