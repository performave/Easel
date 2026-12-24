<div align="center">

# Easel

**A native Mac app for Canvas, built around the thing you are working on.**

[![Release](https://img.shields.io/github/v/release/performave/Easel?label=release&color=1f6feb)](https://github.com/performave/Easel/releases/latest)
[![Build](https://img.shields.io/github/actions/workflow/status/performave/Easel/build.yml?branch=main&label=build)](https://github.com/performave/Easel/actions/workflows/build.yml)
![macOS 15 or later](https://img.shields.io/badge/macOS-15%2B-black)
[![License: MIT](https://img.shields.io/badge/license-MIT-black)](LICENSE)

[Install](#install) · [What it does](#what-it-does) · [AI apps](#ai-apps) · [Privacy](#privacy) · [Contributing](CONTRIBUTING.md)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/hero-dark.webp">
  <img src="docs/images/hero-light.webp" alt="A lab report in Easel: its files on the left, a draft in the middle and the handout on the right" width="100%">
</picture>

</div>

One lab report in Canvas can mean a tab for the assignment, one for the module, one for the handout, one for the rubric and one for the upload page. Easel gathers all of it into one row, so you can write with the handout open beside you and hand in from the same place.

## Install

```sh
brew install --cask performave/tap/easel
```

Easel needs macOS 15 or later. `brew upgrade` brings new versions, and the [changelog](CHANGELOG.md) says what is in them.

Releases are signed but not notarized by Apple, so the Homebrew cask clears the download quarantine for you.

## What it does

### Everything for an assignment, side by side

<img src="docs/images/demo.webp" alt="Opening a lab from Home, then its handout, then writing the draft beside it" width="100%">

Open an assignment and its instructions, rubric and every file it depends on are listed on the left. What you open sits beside what you were already reading.

### What is due, across every course

<table>
  <tr>
    <td width="50%"><img src="docs/images/home.webp" alt="Home, listing missing work and what is due this week"></td>
    <td width="50%"><img src="docs/images/calendar.webp" alt="A month in the calendar"></td>
  </tr>
  <tr>
    <td valign="top"><b>Home</b> lists what is missing, what is due and what is new. Work with no date in Canvas can have a date of your own.</td>
    <td valign="top"><b>Calendar</b> shows classes, due dates, groups and appointments by month, week or list.</td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/images/inbox.webp" alt="A conversation showing which messages went to everyone and which only to you"></td>
    <td width="50%"><img src="docs/images/quiz.webp" alt="A quiz with the time left and the questions answered so far"></td>
  </tr>
  <tr>
    <td valign="top"><b>Inbox</b> says who each message went to, and who your reply will reach before you send it.</td>
    <td valign="top"><b>Quizzes</b> save as you go and keep the time left in view. Answers given offline go in when you reconnect.</td>
  </tr>
</table>

Also: discussions, peer reviews, group work, grades with what-if scores, modules, files, people, notification settings, and search across courses.

### Windows that stay out of each other's way

<img src="docs/images/windows.webp" alt="The calendar, a handout and the report guidelines tiled as three windows" width="100%">

Any page, assignment or course can have its own window. ⌘-click a link, or pull a page down out of the row.

| Shortcut | Arranges Easel's windows |
|---|---|
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>1</kbd> | Side by side |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>2</kbd> | One large, the rest stacked |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>3</kbd> | In a grid |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>0</kbd> | Back where they were |

## AI apps

<img src="docs/images/ai-apps.webp" alt="A card asking whether Claude Code may send a message to an instructor" width="100%">

Easel is also an [MCP](https://modelcontextprotocol.io) server, so Claude, Claude Code and other AI apps can use your Canvas through it. Open **AI apps** from the account menu, choose **Connect an app**, and give the app the command or settings shown there.

You decide how far to trust each app. Choose Off, Ask me or Allow for each kind of thing, or start from a preset:

| Preset | Reading | Changing things |
|---|---|---|
| Read only | Allowed | Off |
| **Ask first** (default) | Allowed | A card shows exactly what will be sent, and waits for you |
| Trusted | Allowed | Allowed |

No app can take a quiz. What an app reads goes to that app and to whatever AI service it uses.

## Privacy

- You sign in on your school's own page. Easel never sees your password.
- Your Canvas session is kept in the Keychain, and signing out ends it.
- Drafts, layout and dates you set stay on your Mac.
- AI apps reach Easel through a socket that only your Mac account can open.

## What opens as Canvas's own page

Some things open as the web page inside Easel, already signed in: outside tools such as Gradescope, New Quizzes, quizzes that show one question at a time, recordings and annotated files, anonymous discussions, collaborations, editing ePortfolios, and changing your password, language or connected apps.

## Building from source

You need a current Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
git clone https://github.com/performave/Easel.git
cd Easel
xcodegen generate
open Easel.xcodeproj
```

Debug builds can run without an account, against the invented school in these pictures. [CONTRIBUTING.md](CONTRIBUTING.md) covers that, along with signing, commit messages and releases.

## License

[MIT](LICENSE). The bundled Geist typeface has its own license, the [SIL Open Font License](Easel/Resources/Fonts/OFL.txt).

Easel is not made or endorsed by Instructure, which makes Canvas.
