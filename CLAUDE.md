# Instructions for Claude

## Documentation goes with every change

A change is not finished until the documentation it affects is updated, in the
same commit: `README.md` (examples must still compile; version numbers must
name the current release), `CHANGELOG.md` (under Unreleased, Keep a Changelog
format), and the Haddock of `src` (every new declaration gets one, and
comments that the change made wrong are fixed). If a change needs no
documentation update, say so and why.

Write for a human reader: start with what a thing is for, then how to use it;
plain words, short sentences; say what problem it solves and when not to use it.
Keep to the structure the README has.

## Line length

Every line of code, in Haskell, YAML, cabal, workflows, scripts and documentation
examples, is under 120 columns. Split long strings with `unwords [...]`,
`unlines [...]` or string gaps (`\` at the end of a line and at the start of
the next); split long constants such as hex vectors into equal pieces. Leave
a line long only where a tool needs it so (a URL, a lock file) and say why.

## Scripts

Put multi-line scripts in their own files (for example under `scripts/`), not
inside workflows. If one must stay embedded, put one command per line.

## Tests

A test passes or fails on events (a message, an MVar, a count), never on time:
no sleep, no "nothing happens within N ms". A `timeout` is only a backstop
whose expiry is a failure. Avoid `threadDelay`; where it is the honest tool
(pacing, simulated work), keep it with a one-line comment saying why.

## Checks

`haskell-dev docs` must build with no warnings about broken markup. List the
long lines with
`git ls-files '*.hs' '*.yaml' '*.md' | xargs grep -n '.\{120,\}'`.
