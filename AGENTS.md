# Rules for anyone who writes code in this repository

## BoxLang scripts first, shell last

When a job can be done in BoxLang, write it in BoxLang: a `.bxs` script or a `.bx` class run with MatchBox. This covers build, release, CI, test, packaging and installer tooling, not only the product itself.

- Use shell only when BoxLang cannot do the job or cannot run yet:
  - a bootstrap that downloads and checks MatchBox, then hands off to a `.bxs`;
  - files another tool requires as shell, such as a `PKGBUILD`, a package hook or a CI `run:` step;
  - a few lines that only call other commands in order.
- Keep those shell scripts small. Once MatchBox is there, hand the work to BoxLang.
- Do not add new Python.
- If BoxLang or MatchBox lacks something you need (a crypto function, a download option, a system call), do not work around it in shell. Say so, and propose adding it to BoxLang and MatchBox. Both take the same function names, so a script runs on either.
- When you rewrite most of an existing shell script, move it to BoxLang in the same change, or say in the PR why it stays shell.
- BoxLang scripts follow the same rules as the rest of the code: DocBox on every function, spelled-out names, tabs, and a test.

In this repository, `bootstrap.sh` is to be the one shell script a Mac runs (MAC-2, see `docs/CONTRACT.md`): it downloads MatchBox, checks its pinned sha256, and runs `install.bxs`. Everything else (refusals, catalog and signature checks with `signatureVerify()`, downloads, running the Asahi engine, Recovery steps) is BoxLang. A stock Mac has no Homebrew, no `jq` and a `/usr/bin/openssl` that cannot check Ed25519, so do not rely on them.
