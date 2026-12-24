# Changelog

All notable changes to Easel are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).
What counts as a breaking change here, and how a release is cut, is in
[CONTRIBUTING.md](CONTRIBUTING.md).

## [Unreleased]

## [0.3.0] - 2026-12-24

An assignment is now one page, with what you open beside it in tabs, in place
of the row of columns.

### Added

- An app icon.
- An assignment's page has it all in one place: when it is due and closes, its
  points and share of your grade, attempts used, who graded it and when, the
  class's low, mean and high, instructions, files, rubric and comments.
- Course pages show the term, the instructor, your score and how much is
  graded. Modules and assignments show due times, points and what you have
  submitted.
- An arrow on every assignment, page and file opens it in a new window, and so
  does right-clicking it. ⌥⌘N does the same for what is on screen.
- New windows open beside the one you are using when there is room.
- Back is always at the top left, next to where you are.

### Changed

- Due dates always include the time, and lists show points.
- Easel uses Canvas's own words, such as Submit, Submitted and New attempt.
- Confirming a submission happens on the page instead of in a dialog.
- Drafts and quizzes fill the window, and what was open beside the assignment
  stays open.
- The AI app tool `hand_in` is now `submit_assignment`, and assignments are read
  with `submitted` and `cannot_submit` in place of `handed_in` and
  `cannot_hand_in`.

### Removed

- The row of columns, its overview, and the list of open work in the sidebar.
  Search still puts recent assignments first.

### Fixed

- The clock for a running quiz goes back to its questions, not its first page.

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

[Unreleased]: https://github.com/performave/Easel/compare/v0.3.0...HEAD
[0.3.0]: https://github.com/performave/Easel/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/performave/Easel/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/performave/Easel/releases/tag/v0.1.0
