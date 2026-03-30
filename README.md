# shellswitch 🐚

I got tired of shell switches messing with my history, so I cleaned this up into a real little tool.

`shellswitch` helps you move between bash and zsh without leaving your command history behind. It backs up your files first, rebuilds a shared history, refreshes both shell history files, and only then switches your login shell if you ask it to.

---

## Why this exists

Switching shells is easy.

Keeping your history intact is the annoying part.

If you've ever used bash for a while, moved to zsh, and then realized half your useful commands were stuck in the other shell, that's the whole reason this project exists.

I wanted something simple that:

- actually checks whether the system is ready
- keeps backups before touching anything
- understands both bash and zsh history formats properly
- doesn't pretend everything worked if a write fails

---

## What it does

- switches your login shell between bash and zsh
- creates timestamped backups in `~/.shellswitch_backups/`
- builds a unified history file at `~/.unified_history`
- refreshes both `~/.bash_history` and `~/.zsh_history` from that unified history
- parses bash timestamp records and zsh `EXTENDED_HISTORY` records correctly
- preserves repeated commands when they are separate history entries
- validates the target shell before calling `chsh`
- includes a `check` command so you can test everything before switching

---

## Usage

Run the interactive menu:

```bash
./shellswitch.sh
```

Or use it directly:

```bash
./shellswitch.sh check
./shellswitch.sh sync
./shellswitch.sh switch zsh
./shellswitch.sh switch bash
./shellswitch.sh info
```

If you're using it for the first time, `check` is the right first command.

You can also run the local test suite:

```bash
make test
```

---

## What `check` does

The preflight check verifies:

- required commands are installed
- bash and zsh exist on your machine
- the shell paths are valid for `chsh`
- your history files can be parsed cleanly

That means you can find obvious problems before doing a real switch.

---

## How history is handled

This version is stricter than the old script.

Instead of just smashing lines together and sorting them, it rebuilds history records properly:

1. backs up your current files
2. reads bash history as bash history
3. reads zsh history as zsh history
4. merges them into `~/.unified_history`
5. rewrites both shell history files from that merged result

That matters because zsh stores history differently from bash, and naive merging can silently wreck ordering, timestamps, or duplicate entries.

---

## Recommended shell settings

For best results, let both shells write timestamps to their history files.

### Bash

Put this in `~/.bashrc`:

```bash
export HISTTIMEFORMAT='%s '
shopt -s histappend
```

### zsh

Put this in `~/.zshrc`:

```zsh
setopt EXTENDED_HISTORY
setopt APPEND_HISTORY
```

---

## Files involved

| File | Purpose |
|------|---------|
| `~/.bash_history` | Bash history file |
| `~/.zsh_history` | zsh history file |
| `~/.unified_history` | Canonical merged history |
| `~/.shellswitch_backups/` | Timestamped backups before every sync or switch |

---

## A few honest notes

- `sync` rewrites the history files after backing them up. That's intentional.
- `switch bash` and `switch zsh` always run a sync first.
- `chsh` can still fail on some systems because of PAM or account restrictions.
- Very old bash histories that mix timestamped and untimestamped entries can still be ambiguous.
- This has been tested locally on Linux with real bash and zsh history files, not just toy examples.
- There is a GitHub Actions workflow in place to run the test suite on pushes and pull requests.

---

## License

MIT. If it helps, use it. If it breaks, open an issue and I'll look at it.
