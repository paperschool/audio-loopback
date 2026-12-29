# Contributing

## Commit rules

These apply to everyone, including AI tools.

1. **Use a GitHub noreply email** as author and committer. Never commit with a personal address.
2. **No AI attribution.** No `Co-Authored-By` lines for Claude or other AI tools, and no "Generated with" lines in commits or pull requests.
3. **One logical change per commit.** Split unrelated work by area: engine, MIDI, UI, tooling, docs.
4. **Subject line:** imperative, starts with a capital, no full stop, 72 characters or fewer. Example: `Add MIDI channel filter`. Explain why in the body if it isn't obvious.
5. **Never commit** build output, the generated `.xcodeproj`, secrets or local settings.

## Setup

Run once per clone. Find your noreply address in GitHub under Settings > Emails.

```bash
git config core.hooksPath .githooks
git config user.email "ID+USERNAME@users.noreply.github.com"
```

The `commit-msg` hook rejects commits that break rule 1 or 2, or that have a subject over 72 characters. The other rules are checked by eye.
