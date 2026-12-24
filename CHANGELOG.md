# Changelog

All notable changes to Easel are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).
What counts as a breaking change here, and how a release is cut, is in
[CONTRIBUTING.md](CONTRIBUTING.md).

## [Unreleased]

## [0.2.0] - 2026-12-24

Easel is now a native Mac app, rebuilt around the thing you are working on
instead of the course it is filed under.

### Added

- An assignment opens as a row: its facts, instructions, rubric and every file
  it depends on are gathered on the left, and what you open sits beside what
  you were already reading.
- Home lists what is due across every course, what is missing, and what is new.
  Work with no date in Canvas can have a date of your own.
- Any page, assignment or course can have its own window, and Easel can arrange
  its windows side by side, around a large one, or in a grid.
- Handing in files, text with pictures and links, alone or for a group, and
  handing in a draft as a PDF.
- Quizzes of every classic question type, saved as you go. Answers given
  without a connection go in when it comes back, for as long as Canvas takes
  them.
- An inbox that says who each message went to, and who your reply will reach
  before you send it.
- Discussions, peer reviews, appointments, to-dos, notification settings, and
  search across courses.
- Grades with what-if scores and "What do I need?".
- AI apps: Claude, Claude Code and anything else that speaks MCP can use your
  Canvas through Easel, as far as you trust each one.
- Reading what you opened before while offline.
- Installing and updating with Homebrew.
- The source is open under the MIT License.

### Changed

- Easel needs macOS 15 or later.
- When your Canvas session ends, the sign-in page comes back over the app and
  your windows stay where they are.

### Removed

- The Windows and Linux versions, and updating from inside the app. Use
  Homebrew to update.

## [0.1.0] - 2026-05-02

First proof of concept, for macOS, Windows and Linux.

[Unreleased]: https://github.com/performave/Easel/compare/v0.2.0...HEAD
[0.2.0]: https://github.com/performave/Easel/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/performave/Easel/releases/tag/v0.1.0
