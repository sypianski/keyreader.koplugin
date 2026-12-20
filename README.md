<div align="center">
  <h1>Keyreader</h1>
  <p>Shortcuts, a command palette and selection from the keyboard.</p>
  <p>by <a href="https://sypian.ski/">Jakub Sypiański</a> · License: AGPL-3.0</p>
  <p>Version 0.1 · updated 24 July 2026</p>

  [![License: AGPL-3.0](https://img.shields.io/badge/License-AGPL--3.0-blue.svg)](LICENSE)
  ![Platform](https://img.shields.io/badge/platform-KOReader-brightgreen)
</div>

> **Part of the KOReader family.** Related apps:
> [Rosetta](https://github.com/sypianski/rosetta.koplugin), a translation under the book text;
> [Hairline](https://github.com/sypianski/hairline.koplugin), a thin progress bar at the bottom edge;
> [KoTheme](https://github.com/sypianski/kotheme.koplugin), rounded corners and thinner borders;
> and others.

A [KOReader](https://github.com/koreader/koreader) plugin that turns an external physical keyboard into a first-class input device. Six things in one plugin:

| Feature | Default key | What it does |
|---|---|---|
| **Key remap** | (always on) | Vim/Colemak-ish global shortcuts for paging, ToC, search, bookmarks, dictionary, AI assistant, book info, etc. |
| **Command palette** | **O** | Fuzzy-search over the entire upper menu — every action one keystroke away |
| **Word search** | **D** | Fuzzy picker over visible page words → KOReader dictionary (**Enter**); AI is a separate key (**Shift+Enter**) |
| **Visel** | **Space** | Vim-style visual sentence/word selection on EPUB, with highlight / copy / dictionary / AI (AI sends only the selection) |
| **Hilite** | (menu) | Keyboard picker over the saved highlights on the page: view, edit note, delete, copy |
| **Menupage** | (always on) | `.`/`,` page-turn keys inside KOReader menus + a focus manicule on the active row |

KOReader's UI is touch-first. On a desktop, laptop, or any device with a wired/Bluetooth keyboard, that means lifting your hands off the keys to mouse-click or tap menus. Keyreader makes the keyboard the primary interface — everything reachable through paging keys, fuzzy search, and visual selection without leaving the home row.

## Install

Copy the files of this repository into a folder named `keyreader.koplugin/` (the name must end in `.koplugin`) inside KOReader's `plugins/` directory:

| Platform | Path |
|---|---|
| Linux (native) | `~/.config/koreader/plugins/` |
| Linux (Flatpak) | `~/.var/app/rocks.koreader.KOReader/config/koreader/plugins/` |
| Kobo / Kindle / PocketBook | `koreader/plugins/` on the device |
| Android | `koreader/plugins/` in KOReader's storage folder |

Restart KOReader.

## What it does

The plugin has six parts: key remap, command palette, word search, Visel, Hilite and Menupage. The key bindings are below. They are taken from the code: global keys from the `BINDINGS` table in `keyremap.lua`, the rest from the `key_events` of each sub-controller (see *Where the keys are defined*). Letter keys assume a US-Colemak layout.

### Global (reader + file manager)

| Key | Action | | Key | Action |
|---|---|---|---|---|
| **T** / **A** | next / prev page (left hand) | | **.** / **,** | next / prev page (right hand) |
| **L** | Table of Contents | | **K** | File Manager |
| **E** | AI assistant | | **J** | Book info |
| **M** | Book map | | **U** | Bookmark list |
| **B** | Toggle bookmark | | **S** | Toggle footer mode |
| **P** | Back to previous link | | **H** | Reading history |
| **Q** | Open the main menu (works over other menus too) | | **Z** | Open the config (bottom) menu |
| **+** / **-** | Font size up / down | | **?** or **/** | Show the list of shortcuts |
| **O** | Command palette | | **D** | Word search (reader only) |
| **Space** | Visel — visual selection (reader only) | | **Print** / **F12** / **F22** | Screenshot |

Global keys stand down while a menu, a dialog, a Keyreader overlay or a text field has the keyboard. The built-in **H** crosshair selector (`StartHighlightIndicator`) is permanently disabled at load time.

### Command palette (after pressing O)

| Key | Action |
|---|---|
| type | fuzzy-filter every entry of the upper menu |
| **↑** / **↓** | move the selection |
| **Enter** (or tap) | run the entry |
| **Shift+Enter** | open the menu at that entry instead of running it |
| **Tab** | add / remove the entry from favourites (shown first) |
| **Esc** / **Back** | close |

### Word search (after pressing D)

| Key | Action |
|---|---|
| type | fuzzy-filter the words of the page |
| **↑** / **↓** | move the selection |
| **Enter** (or tap) | look the word up in the KOReader dictionary; no network request |
| **Shift+Enter** (or hold) | ask the AI about the word; sends the word and the one sentence it appears in, nothing else |
| **Esc** / **Back** | close |

The footer of the dialog shows the two actions.

### Visel (after pressing Space)

| Key | Action |
|---|---|
| **Space** | open / close the overlay |
| **I** | page-wide flash search: type the first letters of a word, pick by number when several match (works without Space too) |
| **→** / **←**, **Tab** / **Shift+Tab** | move the selection forward / backward |
| **Shift+→** / **Shift+←**, or **T** / **A** | extend / trim the selection |
| **↑** / **↓** | first sentence of the previous / next paragraph |
| **W** | word mode (inside the selected sentence); **W** again goes back |
| **F** | highlight the selection |
| **D** | dictionary lookup |
| **E** | AI explanation of the selection (sends only the selection; see *AI and privacy*) |
| **V** | Vortuyo / Vortpaf vocabulary lookup |
| **C** or **Y** | copy to clipboard |
| **N** | add a note (to the focused saved highlight, or highlight + note on the selection) |
| **X** | delete the focused saved highlight (asks first); in word mode, delete the Vortpaf gloss of the word |
| letters | with letter labels (default): jump to the labelled sentence |
| digits | with letter labels: pick a saved highlight in the right margin (**0** leaves it); with number labels: jump to the sentence; in flash search: pick a match |
| **Enter** | view the focused saved highlight, otherwise close |
| **Esc** / **Back** | close (**Back** first deletes a typed flash letter) |

In word mode typed letters flash-search the words of the sentence.

### Hilite (Keyreader → Hilite → Select highlight)

Hilite has no opening key: every free letter is taken by the global keys or by Visel. Open it from the menu; it numbers the saved highlights of the page in the right margin.

| Key | Action |
|---|---|
| **→** / **←**, **Tab** / **Shift+Tab** | next / previous highlight (wraps) |
| digits | jump to the highlight with that label (type it as drawn: 01, 02, …) |
| **Enter** | view note, text excerpt and date |
| **N** | edit the note |
| **D** | delete the highlight (asks first) |
| **Y** | copy its text |
| **Space** / **Esc** / **Back** | close |

### Menus (Menupage)

| Key | Action |
|---|---|
| **.** / **,** | next / previous page of any menu, list or table of contents |
| **A**–**Z** | move the focus (☞) to the row with that letter; **Enter** opens it |
| **Tab** / **Shift+Tab** | next / previous tab of the main menu |
| **Shift+Enter**, **←** / **→** (or hold) | expand / collapse the focused chapter in the table of contents |

The letter hints, the chapter indicator in the table of contents and the file-list layout can be switched off in *Keyreader → Menu appearance*.

## AI and privacy

Nothing is sent to an AI service except through the two explicit AI actions, and each tells you what it sends:

- **Word search, Shift+Enter (or hold)** sends the word and the single sentence it appears in (at most 400 characters). The rest of the page stays on the device. **Enter** is the KOReader dictionary and never touches the network.
- **Visel, E** sends the selected text (at most 4000 characters). Nothing else from the page is sent unless you switch on *Keyreader → Visel → AI: also send surrounding text (up to 600 characters)*; it is off by default. When on, up to 600 characters of neighbouring sentences go along, marked in the prompt as background that must not be explained.
- The first time you use each AI action, a notice states what is sent and asks you to confirm. The choice is remembered in `settings/keyreader_ai.lua`. Switching the surrounding-text option on or off shows the notice again.
- The AI service is the one configured for Keyreader (`llm_config.lua`) or, failing that, the assistant plugin.

## Technical notes

### How it works

Six sub-controllers in one plugin entry; each module is loaded through `safe_require`, and the reader-only ones (visel, hilite, wordsearch) are also created inside `pcall`, so a failure there does not stop the others:

- **keyremap** — `InputContainer` registered in `ui.active_widgets` so global shortcuts reach the reader even when sub-menus are on top
- **palette** — fuzzy `Menu` over the recursively walked upper-menu tree
- **wordsearch** — fuzzy `Menu` over `paginmapo.collect_words(doc, screen_h)` results; Enter → `ui.dictionary`, Shift+Enter → AI with one sentence
- **aictx** — pure-Lua module (no KOReader requires) that decides what an AI request may contain: sentence around a word, capped surrounding text, the prompt messages, the first-use notice; covered by `tests/`
- **visel** — `controller.lua` (input) + `overlay.lua` (paint) + `shape.lua` (rect helpers); shapes its highlight boxes from CRengine xpointers via `paginmapo`
- **hilite** — keyboard picker over the saved highlights of the page; the list logic (collecting, deleting, notes, counters) is shared with Visel's highlight focus in `hilitelist.lua`, the numbered labels in `digitpick.lua`
- **menupage** — runtime patches `Menu` / `TouchMenu` / `MenuItem` / `TouchMenuItem` / `Button` / `ReaderToc` / CoverBrowser's list to add `.`/`,` paging, letter focus keys and a `☞` focus manicule on the active row; one patch function per class

### Where the keys are defined

The tables above are written by hand from the code. The source of truth is `keyremap.lua` (`BINDINGS` plus the `+`, `-`, `?` keys in `KeyRemap:init`) for global keys, and the `key_events` tables in `palette.lua`, `wordsearch.lua`, `visel/controller.lua` (with the letter actions in its `always_actions` table and flash handlers), `hilite.lua` and `menupage.lua`. When you change a binding, update this README too.

### Tests

The logic that does not need KOReader (fuzzy matching, digit picking, the highlight list, AI context, key stripping, menu patch loading with stand-ins, …) is covered by plain-Lua tests in `tests/`. Run them all from the repository root:

```sh
tests/run_all.sh
```

### Integrations with other plugins

Keyreader cooperates with sibling plugins through `pluginaro` (`pluginaro.lua`, vendored here), a small opt-in registry. Every integration is **off by default** and switched on in keyreader's menu under *Extensions*; if the other plugin is missing, nothing changes.

- **[kopad](https://github.com/sypianski/kopad.koplugin)** (gamepad) — "visel: Steer also with gamepad (kopad)". While the visel overlay is open, kopad's D-pad / L-stick move the selection, the bumpers extend / trim it and **B** closes it. Visel exposes the same actions as its keys; kopad decides which button does what.
- **[marjenoti](https://github.com/sypianski/marjenoti.koplugin)** (margin notes) — "visel: Skok do notatek marjenoti". In visel's sentence picking mode **N** jumps to the next margin note on the page instead of adding a note.

Only one overlay (visel, hilite, or kopad's selection) owns the screen at a time; the others stand down until it closes. The contracts and rules for adding an integration are in [`CLAUDE.md`](CLAUDE.md).

### Bundled `paginmapo.lua`

This plugin vendors `paginmapo.lua` (Ido for "page-map") — a CRengine helper that extracts visible words with screen positions and xpointer anchors. It is also used by the sibling plugins kopad, marjenoti, and the assistant. Each ships its own copy so they remain runtime-independent.

If you maintain a fork or copy and edit `paginmapo.lua` here, keep it identical to the upstream copies in those plugins.

### Compatibility

Tested with KOReader 2026.03 on desktop Linux with a US-Colemak external keyboard. Most bindings are layout-agnostic (`.`, `,`, Space, arrows); the letter bindings (T, A, L, K, …) presume Colemak — remap inside `keyremap.lua` for QWERTY.

## How this was made

Keyreader was written largely by Claude, working from my specifications and
under my direction ("vibe coding"). I reviewed and tested the results, but
the code has not had an independent audit. Treat it as you would any young
project and report what you find.

## Feedback

Keyreader is a young project. If something breaks, behaves oddly or is missing, tell me:

<!-- feedback-form: https://sypian.ski/uwagi/?app=keyreader -->
- [Open an issue on GitHub](https://github.com/sypianski/keyreader.koplugin/issues/new). Bug reports, ideas and questions are all fine there; include your KOReader version, your keyboard layout and the version of Keyreader (0.1).
- Or email jakub.sypianski@gmail.com.

## Support

Keyreader is free. If it is useful to you, you can [buy me a coffee on Ko-fi](https://ko-fi.com/sypianski).

## License and credits

Keyreader is licensed under the GNU Affero General Public License v3.0 (AGPL-3.0), see [LICENSE](LICENSE).

Keyreader matches KOReader's license. It vendors `paginmapo.lua`, a CRengine word-extraction helper that is shared with the sibling plugins (see Technical notes).

---

<p align="center">Keyreader · <a href="https://sypian.ski/">Jakub Sypiański</a> · AGPL-3.0</p>
