# BoardHydra Desk 1.2.1

Fixes how `setup.sh` saves the API key for synced mode, reported against f156c97.
The script wrote the key to a predictable `config.json.tmp` before checking who owned
the folder or the file. If another local account could alter that folder, it could
plant a link or a readable file there and receive the key.

`setup.sh` now:

- checks the config folder and every folder above it the same way the desk checks its
  own storage: no symlinks, owned by you or root, not writable by anyone else;
- writes the key only into a fresh file it has just created (`mktemp`: exclusive
  creation, mode 600, a random name), then moves it into place in one step;
- refuses to replace a `config.json` that is a link, another user's, or hard-linked;
- accepts only an `https://` API address, or `http://` for this computer, so the key
  can't be sent in the clear to another host.

`tests/setup.sh` runs the real script against a mock API with planted files, symlinks,
a folder others can write to, a hard-linked config and a plain-http address. It fails
on 1.2.0 and passes on 1.2.1.

Nothing else changes. If you only use local mode, you don't need to do anything.
Upgrade with:

```bash
omarchy plugin update boardhydra.desk
omarchy restart shell
```

If you already ran `setup.sh` once, your saved `config.json` keeps working. To be safe
on a shared machine, check that `~/.config/boardhydra-desk` is mode 700 and rerun
`setup.sh` if you want it to apply the new checks.

# BoardHydra Desk 1.1.1

Fixes a local storage privacy issue reported against 8e3978a. A different local
user could replace a private data directory through a searchable, nonsticky
shared ancestor after initialization; subsequent saves could expose new cards.

Storage initialization now validates the ownership, permissions and directory
structure of every ancestor of the data, configuration and cache folders. It
rejects unsafe shared ancestors and symlink paths before enabling storage.
Existing JSON files are checked for ownership, regular-file type and hard links,
and made private. Permission and migration failures keep storage disabled.

Upgrade with:

```bash
omarchy plugin update boardhydra.desk
omarchy restart shell
```

Normal private home directories require no changes. Custom storage paths using
symlinks or shared writable ancestors now require real, safely owned directories.
The plugin logs an initialization warning rather than enabling unsafe storage.

Validation: storage regression tests, live Quickshell workspace persistence and
failed-initialization tests, shell syntax checks and Omarchy plugin validation.
