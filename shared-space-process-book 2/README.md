# Shared Space process book

A static website. No build step: Netlify (or Vercel) serves these files as they are.

## Editing the text

All the words live in `content/`, one Markdown file per section:

| File | What it holds |
|---|---|
| `overview.md` | Title, one-line summary, team, links (working doc, TestFlight, GitHub, demo video) |
| `a.md` to `h.md` | Sections A to H |
| `video.md` | The text under the demo video |
| `ai.md` | The AI note |
| `closing.md` | The “Try the beta” card at the end |

The easiest way to edit: open the file on GitHub, click the pencil, change the text and commit. If the site is connected to GitHub, Netlify redeploys on its own in about 30 seconds; with Netlify Drop, drag the folder in again.

### How to write a section

```markdown
---
letter: D
title: The design system we authored
short: Design system            <- the name in the sidebar
headline: One line that sums up the section
---

### Branding                     <- each ### becomes a part, and a link in the sidebar

> One-line subtitle in grey under the heading.

A paragraph. Leave a blank line between paragraphs.

- **Label:** a bullet with a bold label

| Column | Column |
|---|---|
| Cell | Cell |

![Fig. D1. Caption under the figure.](assets/d1-color-tokens.png)
![Fig. D2. A wider figure.](assets/d2.png "wide")

> "A participant quote."
> — P10, Round 2
```

### Styling that happens on its own

- Participant IDs (P1 to P12) anywhere in the text become small blue-grey tags.
- A table cell that starts with Blocker, Major or Minor becomes a colored severity tag. So does a bullet labeled `**Blocker:**`, `**Major:**` or `**Minor:**`.
- `> **Note:** ...` (also Faked or Disclosure) becomes a sage note bar. `> **Limitation:** ...` (also Warning or Still open) becomes a brick one.
- A quote whose last line starts with "— P6" gets the quote style.

- Put images in `assets/` and point to them as above. `(#)` instead of a path shows a grey placeholder.
- A quote ending in a "— P1" line gets the quote style.
- To copy from the Google Doc: File > Download > Markdown (.md), then paste the part you need into the right file and tidy it.
- The demo video: paste a YouTube, Vimeo or Google Drive link into `video:` in `overview.md`.

## Previewing on your computer

`index.html` loads the Markdown files, which browsers block when you double-click the file. Run a small server in this folder instead:

```
npx serve .
```

then open the address it prints.

## Deploying to Vercel

1. Put this folder in a GitHub repo (its own repo, or a `processbook/` folder in the project repo).
2. On vercel.com: Add New > Project > Import that repo.
3. Framework preset: **Other**. Build command: leave empty. Output directory: leave empty. If the folder sits inside a bigger repo, set **Root Directory** to `processbook`.
4. Deploy. Every commit to the main branch redeploys the site.
