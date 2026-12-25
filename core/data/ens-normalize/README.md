# ENSIP-15 normalization data (third-party, unmodified)

| File | What | Source |
|---|---|---|
| `spec.json` | ENSIP-15 character data: valid / mapped / ignored characters, script groups, emoji sequences, whole-script confusables, combining-mark rules | `derive/output/spec.json` |
| `nf.json` | Unicode normalization (NFC / NFD) data for the same Unicode version | `derive/output/nf.json` |
| `LICENSE` | MIT, Copyright (c) 2021 Andrew Raffensperger | repository root |
| `../../tests/vectors/ens-normalize-tests.json` | the official validation vectors (38,614 entries) | `validate/tests.json` |

Source: <https://github.com/adraffy/ens-normalize.js>, commit `845cb5acf5ea9553cb79568e4b43dfbd48d57980`,
package version 1.11.1, Unicode 17.0.0. This is the reference implementation named by ENSIP-15
(<https://docs.ens.domains/ensip/15>). The vectors' own header records `spec_hash 4febc8f5…9c84`.

These files are **inputs**. The browser does not read them at run time. `core/scripts/gen-ens-normalize-data.py`
turns them into the C++ tables in `components/web3_resolver/core/ens/ens_normalize_data.inc` and, with `--check`,
runs a Python port of the algorithm over every vector. The C++ unit tests run the same vectors against the C++.

To update: replace the three files from a newer commit of the repository, run the generator with `--check`,
rebuild, run the unit tests with the new vectors, and record the new commit here.
