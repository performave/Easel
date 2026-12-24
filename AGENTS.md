# Agent Instructions

- This is a native SwiftUI macOS app. Source lives in `Easel/`.
- The Xcode project (`Easel.xcodeproj`) is generated from `project.yml` via XcodeGen and is not checked in. Run `xcodegen generate` after changing the file layout or `project.yml`.
- Commits follow Conventional Commits, versions follow SemVer, and a change a person would notice adds a line under `[Unreleased]` in `CHANGELOG.md` in the same commit. `CONTRIBUTING.md` has the rules and how a release is cut.
- Signing settings go in the untracked `Local.xcconfig`, never in `project.yml`.
