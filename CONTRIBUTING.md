# Contributing

## Setting up

```sh
brew install xcodegen
git config core.hooksPath .githooks   # checks commit messages as you write them
cp Local.xcconfig.example Local.xcconfig   # optional: sign with your own certificate
xcodegen generate
```

Your certificate and team go in `Local.xcconfig`, never in `project.yml`.

## Trying it without an account

Debug builds can run against an invented school, with no network and nothing
sent anywhere:

```sh
Easel.app/Contents/MacOS/Easel -demo YES
```

`-show work` opens an assignment; `calendar`, `inbox`, `grades`, `courses`,
`course` and `search` work too. `-do "wait 2; tap Inbox; shot inbox"` plays
steps and saves pictures to the folder in `EASEL_SHOTS`, without showing the app
or taking focus; add `-seen YES` to watch. To run the same steps against a
Canvas server of your own, set `EASEL_LIVE` to a JSON file with its `origin` and
a `session`. The steps are in `Easel/Demo/DemoScript.swift`.

The pictures in the README come from this school, taken at double size with
`EASEL_SHARP=1`. Never commit anything from a
real Canvas account.

## Where things are

```
Easel/
  App/        Entry point, windows, menu commands
  Auth/       Sign-in, Keychain, session
  Canvas/     Requests, models, endpoints, disk cache
  Store/      Course library, layout and drafts, gathering an assignment's materials, files
  Shell/      Main window, sidebar, search, sign-in screen
  Page/       An assignment's page, its draft, and the tabs beside them
  Documents/  Pages, files, PDFs, discussions, quizzes, web pages
  Course/     Course sections and grades
  Panes/      Home, calendar, inbox
  Connect/    The MCP server, its tools, trust and approvals
  Windows/    Opening and arranging windows
  Design/     Colors, type, icons, dates
  Demo/       The invented school and its test driver (debug only)
```

## Commit messages

Every commit subject follows
[Conventional Commits 1.0.0](https://www.conventionalcommits.org/en/v1.0.0/):

```
<type>(<scope>): <what is now true>
```

| Type | For |
|---|---|
| `feat` | something a person can do that they could not before |
| `fix` | something that did not work and now does |
| `perf` | faster or lighter, with the same behaviour |
| `refactor` | the same behaviour, different code |
| `style` | formatting only |
| `test` | tests only |
| `docs` | documentation only |
| `build` | `project.yml`, signing, packaging |
| `ci` | `.github/workflows/` |
| `chore` | anything else, release commits included |
| `revert` | undoing an earlier commit |

The scope is optional and names the area, usually a folder in `Easel/` in lower
case, such as `auth`, `course` or `connect`. A breaking change puts `!` before
the colon and says what breaks in a `BREAKING CHANGE:` footer.

The hook and CI check new commits. Commits from before this rule stay as they are.

## Versions

The version is `MARKETING_VERSION` in `project.yml`, per
[Semantic Versioning 2.0.0](https://semver.org/spec/v2.0.0.html). What it
protects is what a person relies on: what they can do in Easel, the drafts and
layout kept on their Mac, and the MCP tools their AI apps use.

- **MAJOR**: an update takes one of those away.
- **MINOR**: something new.
- **PATCH**: fixes only.

Until `1.0.0`, a breaking change or something new raises MINOR, and everything
else raises PATCH. `CURRENT_PROJECT_VERSION` is the build number and goes up by
one with every release.

## The changelog

[CHANGELOG.md](CHANGELOG.md) follows
[Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/). It is written by
hand, for someone deciding whether to update.

A change a person would notice adds a line under `[Unreleased]` in the same
commit, in its group: Added, Changed, Deprecated, Removed, Fixed or Security.
Say what changed for them, not how.

## Cutting a release

1. Choose the version from what is under `[Unreleased]`.
2. Rename `## [Unreleased]` to `## [x.y.z] - YYYY-MM-DD`, start an empty
   `## [Unreleased]` above it, and update the links at the bottom.
3. Set `MARKETING_VERSION` and raise `CURRENT_PROJECT_VERSION`.
4. Commit as `chore(release): x.y.z`, then tag it: `git tag -a vx.y.z -m x.y.z`.
5. Push the commit and the tag.

The [release workflow](.github/workflows/release.yml) builds and signs the app,
publishes it, and updates `Casks/easel.rb` in
[homebrew-tap](https://github.com/performave/homebrew-tap).

The workflow signs with the repository's `APPLE_CERTIFICATE`,
`APPLE_CERTIFICATE_PASSWORD` and `APPLE_SIGNING_IDENTITY` secrets. Set them from
the certificate in your `Local.xcconfig`:

```sh
scripts/set-signing-secrets.sh
```

It updates the tap with `HOMEBREW_TAP_TOKEN`, a fine-grained token that can read
and write the contents of `homebrew-tap` and nothing else. Without it, or once it
expires, the release still goes out and the cask keeps the previous version.

```sh
gh secret set HOMEBREW_TAP_TOKEN --repo performave/Easel
```

A free account's Apple Development certificate lasts a year. When it runs out,
run `scripts/set-signing-secrets.sh` again with the new one. A release can also be made on a Mac that has
the certificate: `scripts/package.sh` leaves the same zip, checksum and notes in
`build/`, and the workflow stands aside for a tag that is already published.

Releases aren't notarized, which needs a paid Apple Developer account.
