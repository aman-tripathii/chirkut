# chirkut.sakama.in

The website. Plain HTML, CSS and JavaScript, no packages: `build.mjs` puts the pages together.

```bash
cd site
node build.mjs                             # writes public/
python3 -m http.server 4173 -d public      # look at it
```

- `src/home.html`: the home page. `src/posts/*.html`: one file per update, with its facts in the comment at the top.
- `src/site.css`, `src/site.js`: everything the pages share.
- `src/cast/`: the character, filmed from the app's own puppet with a transparent background
  (`.mov` is for Safari, `.webm` for other browsers, `.webp` for Reduce Motion).
- The song, the agents' messages and the numbers in the demo notch are stand-ins.

The site loads nothing from other hosts and sets no cookies; `vercel.json` enforces the first part.
The character and its art are not covered by the code licence (see [TRADEMARKS.md](../TRADEMARKS.md)).
Product logos belong to their owners.
