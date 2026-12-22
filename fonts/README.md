# Fonts for the feed landing page

`tools/publish-feed-ci.sh` copies this directory to the feed root, so the page can load
these instead of reaching out to Google Fonts. The page then makes no external request at
all, which matters because the people reading it are mid-install on a router whose network
is about to change.

| File | Font | Copyright | License |
|---|---|---|---|
| `russo-one.woff2` | Russo One, weight 400 | Jovanny Lemonad (jovanny.ru) | OFL-1.1, `OFL-russo-one.txt` |
| `open-sans.woff2` | Open Sans, variable, weights 300-800 | The Open Sans Project Authors | OFL-1.1, `OFL-open-sans.txt` |
| `jetbrains-mono.woff2` | JetBrains Mono, variable, weights 400-700 | The JetBrains Mono Project Authors | OFL-1.1, `OFL-jetbrains-mono.txt` |

All are the **latin subset only**, taken from the woff2 files Google Fonts serves, which is
why they are 7 KB, 47 KB and 31 KB rather than several hundred. They each cover U+0000-00FF plus
the usual punctuation; the page has no other scripts in it.

To refresh them, fetch the stylesheet with a browser user-agent and take the `latin`
`@font-face` block's URL for each family:

```sh
curl -fsSL -A "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36" \
  "https://fonts.googleapis.com/css2?family=Russo+One&family=Open+Sans:wght@400;600;700&family=JetBrains+Mono:wght@400..700&display=swap"
```

The `unicode-range` in the page's `@font-face` rules must stay in step with the subset you
download, or glyphs outside it silently fall back to Impact and system-ui.
