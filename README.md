# PulseLab

Shows what your Claude Code, Codex and Antigravity sessions are doing on a
[SidePulse](https://sidepulse.io). It works with the Pro (8 lights) and the Dot (2 lights), and
without a device as a preview.

| Color | Session |
|---|---|
| Blue, moving | working |
| Orange, breathing | needs you: a question or a permission prompt |
| Green | done, for 3 minutes |
| Red | stopped by an error, for 10 minutes or until you continue |

Each session gets an equal share of the lights, in the order they became active. When there are more
sessions than lights, the most urgent ones are shown: error, needs you, working, done.

On a MacBook, the sessions also show at the camera. **Show at the notch** in the panel picks how, or
turns it off:

| Style | Shows |
|---|---|
| Strip | the same as the device, with a piece for each session |
| Dots | a dot for each session |
| Outline | a line around the camera, with a piece for each session |
| Symbols | a symbol for each state, and how many sessions are in it. It covers some of the menu bar on the left of the camera |
| Glow | a soft light around the camera, only for the most urgent session |

Strip and Dots are above the camera. If the camera is in a notch that reaches the top edge of the
screen, they are below it. All of this works without a SidePulse, disappears when there is nothing to
show, and ignores clicks. Picking a style without any sessions shows a sample for five seconds.

When a session finishes, fails or needs you, rings in its new color spread from the camera for eight
seconds, in every style. In the outline, its piece also swells. **Highlight changes** in the panel sets
how long that lasts, which changes get it and how big the rings are, or turns it off. Every choice shows
a sample. If the Mac is set to reduce motion, the rings stay in place and only fade.

PulseLab lives in the menu bar and has no Dock icon. Click its icon for the switches, the brightness
and the power button. If the icon is hidden, open the app again to show the panel. Quitting turns the
lights off.

It needs macOS 15 or later, and none of SidePulse's own software. It makes no network connections.

**Debug**, in the panel's ⋯ menu, controls the lights by hand, on the device and as a strip at the notch. It
also has the program that is sent, a log and a write speed test.

## Build

    scripts/build.sh
    open build/PulseLab.app

    swift test

## How it works

### Sessions

A switch in the panel adds hooks to that app's settings, and turning it off removes them:

| App | Settings | Hooks |
|---|---|---|
| Claude Code | `~/.claude/settings.json` | [documentation](https://code.claude.com/docs/en/hooks) |
| Codex, also in ChatGPT | `~/.codex/hooks.json` | [documentation](https://developers.openai.com/codex/hooks) |
| Antigravity | `~/.gemini/config/hooks.json` | [documentation](https://antigravity.google/docs/hooks) |

Codex ignores new hooks until you approve them, in ChatGPT's Hooks settings or with `/hooks` in the
command line tool. When an update of PulseLab changes them, it asks again.

Each hook passes the event name, session and subagent IDs, and process ID to the app over a local
socket. Claude Code's also pass the kinds of background tasks. Codex's also pass a tool's name, whether
a request to the model failed, and whether the session is saved. Antigravity's also pass a tool's name,
call ID and time limit, why a turn ended, and whether something is still running. Prompts, commands and
replies are left out, and nothing is stored.

- `AgentHooks` edits the settings, `HookListener` receives the events.
- `HookEvent` translates each app's events into changes, and `SessionBoard` keeps the state of each
  session.
- `SessionLights` turns those states into a program for the lights.
- `SessionMotion` samples that program once, `NotchDrawing` turns the result into animations in the
  picked `NotchStyle`, and macOS plays them at the notch without waking the app.

What the apps don't report:

- **Claude Code** and **Codex** don't say when you approve a command, so a session stays orange until
  that command finishes. Claude Code reports a permission prompt after about six seconds.
- **Codex** doesn't say when it gives up after failed requests, so red comes five seconds after the
  last one. In ChatGPT, it can end its turn while a question is still open. That stays orange until you
  write something, or for ten minutes, because Codex doesn't say when you skip it. Sessions that aren't
  saved don't show, because ChatGPT uses them for its own small tasks. Temporary chats are likely among
  them.
- **Antigravity** doesn't report permission prompts at all. PulseLab infers them: a command that is
  silent for two seconds beyond the time limit Antigravity gave it, or a file tool that takes three
  seconds, is waiting for you. That usually takes 3 to 12 seconds. It needs version 2.41.1 of the app
  or 1.5.30 of the command line tool, because older ones refuse those tools when a hook has no opinion.
  It also ends its turn to wait for a slow command. That stays blue for up to a minute, then turns
  green, because the command may be a server that keeps running.
- Cloud sessions don't use local settings, so they don't show.

### SidePulse

A SidePulse is a tiny USB or SD drive. Writing a text program to its `LEDS.LED` file plays it, and
`STATUS.TXT` holds the serial number, firmware version and temperature.
[LEDS_FORMAT.md](https://github.com/inteliwear/sidepulse/blob/main/LEDS_FORMAT.md) describes the language.

- Programs are written in place, never as a new file that replaces the old one.
- The device doesn't report bad programs, it only blinks red. `LEDEngine` runs SidePulse's own LED
  engine (`sdled.wasm`) to check programs and draw the preview.
- A Mac's card reader powers the device down after about three idle minutes. The app reads
  `STATUS.TXT` every 45 seconds to prevent that (Keep Device Awake in the ⋯ menu).
- `INIT.LED` holds the startup animation. The app never touches it.

`sdled.wasm` comes from [inteliwear/sidepulse](https://github.com/inteliwear/sidepulse) at commit
`7e2eff9`, under the MIT license in `ThirdParty/SidePulse-LICENSE.txt`.
