# Contributing

## Add a package

Each package lives in its own folder, which ReaPack shows as its category. One file in it carries
the [package header](https://github.com/cfillion/reapack-index/wiki/Packaging-Documentation) and
lists the others under `@provides`. Every other script file in the folder needs `@noindex` in its
first line.

reapack-index also treats other file types as packages, `.txt` among them. Exclude test folders
with an `--ignore` line in `.reapack-index.conf`.

## Release

Versions are per package.

1. Run the package's tests locally; GitHub does not run them. For DI Quantize:
   `pwsh "DI Quantize\tests\run_tests.ps1"`
2. In the package header, raise `@version` and replace `@changelog`.
3. Commit and push to `main`. GitHub Actions checks all packages and, if they pass, adds the
   version to `index.xml` and commits it.
4. `git pull` to get that commit.

- Without a new `@version`, nothing is released: each release points at the files of one commit.
- To fix a release, release a higher version.
- A version such as `1.1.0pre1` is a pre-release, offered only to users who enable those.
- Number as `major.minor.patch`: patch for fixes, minor for features, major when existing presets
  or `DIQ` markers stop working.

Apart from the repository `name`, do not edit `index.xml` by hand.
