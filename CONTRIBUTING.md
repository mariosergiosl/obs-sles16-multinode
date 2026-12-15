# Contributing

## Git hooks

The git hooks of this repository are in `tools/hooks/`. Enable them once per clone:

```bash
git config core.hooksPath tools/hooks
```

- `commit-msg` checks the commit message (Conventional Commits, first line up to 72 characters).
- `pre-commit` and `pre-push` run `tools/hooks/client_data_guard.py`, which refuses commits and pushes that carry
  data of the environments where the tools run (addresses, host names, internal identifiers) or package and image
  files. The patterns are kept outside the repository; the header of the guard explains where they are read from.
- Fictitious examples accepted by this repository are listed in `tools/hooks/client-data-allow.txt`.
- Material that must not be published goes to `internal/`, which git ignores.

Tests of the hooks and of the tracked files:

```bash
python3 -m unittest tests.test_hook_commit_msg tests.test_client_data_guard tests.test_client_data -v
```
