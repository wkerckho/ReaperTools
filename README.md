# ReaperTools

Scripts for [REAPER](https://www.reaper.fm/).

| Package | What it does |
|---|---|
| [DI Quantize](https://github.com/wkerckho/ReaperTools/tree/main/DI%20Quantize) | Tightens guitar and bass DIs by slip editing, without time stretching |

## Install with ReaPack

1. Install [ReaPack](https://reapack.com/) and restart REAPER.
2. **Extensions > ReaPack > Import repositories**, and paste:

   ```
   https://github.com/wkerckho/ReaperTools/raw/main/index.xml
   ```

3. **Extensions > ReaPack > Browse packages**, then install the scripts you want.

## Adding a script

Each package lives in its own folder, which ReaPack shows as its category. One file in it carries
the [package header](https://github.com/cfillion/reapack-index/wiki/Packaging-Documentation) and
lists the others under `@provides`. Every other script file in the folder, tests included, needs
`@noindex` in its first line.

To release, raise `@version`, update `@changelog` and push to `main`. GitHub Actions then updates
`index.xml`; do not edit that file by hand.

## License

[MIT](https://github.com/wkerckho/ReaperTools/blob/main/LICENSE)
