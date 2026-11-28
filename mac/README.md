# LukeOS for Mac

The native Mac app: SwiftUI with Liquid Glass, the same sidebar and pages as the website on a computer, and
Claude Code built in (⌘J). It talks to the same server as the website and the iPhone app, and shares the
iPhone app's server code, models and Markdown (see `project.yml`).

## Install or update

```sh
mac/install.sh --open
```

Needs Xcode 26 or newer and XcodeGen (`brew install xcodegen`). The first time, the old web-wrapper app is kept as
`/Applications/LukeOS (old).app`.

Sign in with a code from Settings › Devices on the website.

## Claude

The Claude panel runs the `claude` command line tool that is installed and signed in on the Mac, in `~/LukeOS`.
Chat is drawn natively from Claude Code's streaming format; Terminal is the full tool. LukeOS's own tools are
given to Claude through the app's sign-in (`/api/mcp` accepts it), so there is no connector to set up. Claude asks
before running anything outside LukeOS.

## Developing

```sh
cd mac && xcodegen generate && open LukeOS.xcodeproj
```

From the command line, `xcodebuild` needs `-skipPackagePluginValidation` (SwiftTerm has a build step Xcode asks about the first time).

- `-demo` runs on the bundled sample data with no network (the "LukeOS Demo" scheme).
- `-demo -shots <folder>` walks every page in light and dark and saves a picture of each. It pictures the window from the window server (so Liquid Glass shows); with the screen locked it draws the window's layers itself instead, without the glass blur. `-shotsOnly <word>` keeps only the pages whose name has that word.
- `-demo -claudeLive` uses the real `claude` command line tool on the demo data, to check the Claude panel without signing in to LukeOS.
- `screenshots/` holds the main pages, taken with the tour.
- `-baseURL http://localhost:3000` points the app at a local server.

Layout: `App/` (window, sidebar, menus), `Stores/` (app state, tasks), `Features/` (one folder per section),
`Claude/` (the panel), `Support/` (design tokens and shared components).
