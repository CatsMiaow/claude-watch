# claude-watch

A small floating panel for macOS that shows what all your Claude Code sessions are doing. [한국어](README.ko.md)

<img src="assets/panel.png" width="434" alt="The panel in its actual size: six Claude Code sessions in three repositories, one line each, with a status sign, the folder, the branch and the session name">

## Who it is for

- You run `claude` in a terminal or in VS Code, not in an agent IDE that already lists your sessions.
- You have several sessions, repositories or worktrees going at once.
- You want to see how they are doing while you work in another window.
- You run `claude` in the VS Code terminal and want to click a repository name to [jump to its window](#open-the-folder-in-vs-code).

## What you gain

| What you do by hand now | With claude-watch |
| --- | --- |
| Click through terminals to see which session is finished | See every session on one line each, on top of your other windows |
| Notice late that a session has been waiting for your permission | Get a notification when a session finishes or needs your input |
| Look for the VS Code window of a project | [Click the repository name](#open-the-folder-in-vs-code) |
| Look up a session's name to message it from another session | [Click the session name to copy it](#connect-two-sessions) |
| Type `/usage` to check your weekly limit | [Glance at the bar](#weekly-usage), even while every session is idle |

- **Keep the tools you have.** It shows your sessions no matter which terminal or editor you started them in.
- **Put it where you look.** The panel is a window of its own, not an icon with a fixed place in the menu bar. Drag it to any corner or to another display. It stays in view on every desktop, even over full-screen apps.
- **Give it its own screen.** In [full screen](#choose-how-much-you-see) it fills a small extra monitor, such as a 3.5-inch one next to your keyboard.
- **Nothing to set up.** It finds the sessions by itself. It adds no hooks and leaves your Claude Code settings alone.
- **Light.** The download is 0.5 MB, and it takes 30 to 40 MB of memory. On an Apple M3 it uses less than 1% of the total CPU, helper commands included. Watching your sessions uses no tokens.

## Install

You need macOS 14 or later and Claude Code 2.1.145 or later. Run this in a terminal:

```bash
curl -fsSL https://github.com/CatsMiaow/claude-watch/releases/latest/download/ClaudeWatch.zip -o /tmp/ClaudeWatch.zip
ditto -xk /tmp/ClaudeWatch.zip /Applications
open /Applications/ClaudeWatch.app
```

To update, close the panel and run the same commands again.

> [!IMPORTANT]
> The app is not notarized by Apple. If you download `ClaudeWatch.zip` from [Releases](https://github.com/CatsMiaow/claude-watch/releases/latest) in a browser instead, macOS blocks the first launch. After trying to open it once, go to **System Settings > Privacy & Security**, scroll down and click **Open Anyway**.

On the first launch macOS asks whether the app may send notifications. Allow them to hear about sessions that finish or need you.

To start the panel when you log in, add ClaudeWatch in **System Settings > General > Login Items & Extensions**.

## Read the panel

The signs and colors are the ones Claude Code uses itself, so you already know them. The panel also follows the light or dark theme you set in Claude Code.

| Sign | Meaning |
| --- | --- |
| ✽ orange, turning | Working |
| ✻ yellow | Needs input, such as a permission or an answer |
| ✻ green | Completed, ready for your next prompt |
| ∙ | A background session whose process has ended |

- A tree line connects a git worktree to its repository.
- A number such as ② marks another session in the same folder.
- A blue phone means that Remote Control is on, so you can check before you leave your desk.
- `bg` marks a background session.

The list refreshes every 5 seconds. One-off `claude -p` runs that other tools start are left out.

The panel is in English or Korean, following your system language.

## Choose how much you see

The three buttons at the bottom right change the size, and the panel remembers your choice.

**Session names off**: the smallest list, for a corner of your screen.

<img src="assets/names-off.png" width="318" alt="The panel without the session name column">

**Collapsed**: only the session that needs you most, and how many are waiting, working and completed. Double-clicking an empty spot collapses and expands the panel too.

<img src="assets/collapsed.png" width="367" alt="The collapsed panel: one line with the session that needs input, and the count for each status below it">

**Details on**: the status in words, what the session waits for and its topic.

<img src="assets/details.png" width="725" alt="The panel with the detail column: Working, Completed or Needs input, followed by the topic of each session">

**Full screen**: drag the panel to the monitor you want, click it and press <kbd>Ctrl</kbd> <kbd>Cmd</kbd> <kbd>F</kbd>. The text grows to fill the screen, so a 3.5-inch mini monitor (960×540) becomes a status board you can read at a glance. When many sessions would make the text too small, the repositories with the most sessions fold into one line each, with the count for each status. The same keys bring the panel back.

<img src="assets/full-screen.png" width="480" alt="The panel in full screen on a 960 by 540 monitor, with large text">

## Open the folder in VS Code

Click a repository or worktree name and VS Code opens that folder. If it is already open, VS Code brings that window to the front instead of opening another one.

With several projects and worktrees open, the panel works as a switcher: see which session needs you, click, and you are in the right window.

Only this click needs VS Code. The panel shows sessions from any terminal.

## Connect two sessions

Claude Code sessions can [send messages to each other](https://code.claude.com/docs/en/cross-session-messaging), and a session's name is its address. Click a name in the panel to copy it. You get the full name, even if the panel had to shorten it.

Then type `@` in another session and paste the name in quotes:

```text
Tell @"search-filters" that login() is now called signIn()
```

Claude passes the message on, and you don't have to explain the change again in the other terminal. Mentioning a session this way needs Claude Code 2.1.232 or later.

## Notifications

When a session finishes its work or needs your input, you hear a sound and get a notification. This one says that a session in the `payments-api` repository is waiting for your permission:

<img src="assets/notification.png" width="345" alt="macOS notification from Claude Sessions: payments-api: Needs input: permission">

When the session runs in a git worktree, the name of the worktree folder follows the repository name, as in `storefront / storefront-login: Completed`.

You can keep working in another window and come back when there is something to do.

## Weekly usage

The bar at the bottom shows how much of your weekly limit is used. The tick on it marks how far the week has gone: if the filled part is past the tick, you are on course to run out before the week ends.

It turns yellow at 70% and red at 90%. Point at it to see when the limit resets. The bar appears with a subscription such as Pro or Max.

## Uninstall

Close the panel, then:

```bash
rm -r /Applications/ClaudeWatch.app
defaults delete io.github.catsmiaow.claude-watch
```
