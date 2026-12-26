# PulseLab

Shows what your Claude Code, Codex and Antigravity sessions are doing on a
[SidePulse](https://sidepulse.io). It works with the Pro (8 lights) and the Dot (2 lights), and
without a device as a preview.

| Color | Session |
|---|---|
| Blue, breathing | working |
| Orange, breathing | needs you: a question or a permission prompt |
| Green | done, for 3 minutes |
| Red | stopped by an error, for 10 minutes or until you continue |

Each session gets an equal share of the lights, in the order they became active. The lights of a session
always change together, and sessions next to each other breathe in turns, so you can tell them apart. When
there are more sessions than lights, the most urgent ones are shown: error, needs you, working, done.

With many sessions, that gets hard to read. **Device shows: Each state** in the panel divides the lights
between the states instead, however many sessions are in each. If all of them are working, all lights are
blue. If some are done, half of the lights are green. The most urgent state comes first, and no light stays
dark. If the shares can't be equal, the most urgent states get one light more. The Dot shows the two most
urgent states. This is only about the device and its preview in the panel, not about the camera.
The panel only shows this setting and the device's brightness while a SidePulse is connected.

A question that has been open for a minute breathes twice as fast.

On a MacBook, the sessions also show at the camera. **Show at the notch** in the panel picks how, or
turns it off:

| Style | Shows |
|---|---|
| Strip | a strip with a piece for each session |
| Dots | a dot for each session |
| Outline | a line around the camera, with a piece for each session |
| Symbols | a symbol for each state, and how many sessions are in it. It covers some of the menu bar on the left of the camera |
| Glow | a soft light around the camera, only for the most urgent session |

Strip and Dots are above the camera. If the camera is in a notch that reaches the top edge of the
screen, they are below it. All of this works without a SidePulse and disappears when there is nothing to
show. Picking a style without any sessions shows a sample for five seconds.

When macOS shows something of its own at the camera, such as the music that is playing or an app that uses
the keyboard, the lights go around that. A click there opens it instead of a session, but resting the pointer
on it still opens the list of sessions. While it's open in its large size, the lights and the list are hidden.
**Outline width** in the panel goes from 1.5 to 5 points, but around such an activity there is only room for 3.5.

Click the camera to open the most urgent session, and of several equally urgent ones the one with the
latest news. In the Claude and ChatGPT apps, that shows the session itself. For Antigravity, and for
sessions in a terminal or an editor, it only brings that app to the front. The lights around the camera
let clicks through.

Rest the pointer on the camera for a list of all active sessions, most urgent first, with their project,
their state and how long they have been in it. Click one to open it. The list closes when the pointer
leaves. ChatGPT and Antigravity run all their sessions in one process, so those only show the app's name.

When a session finishes, fails or needs you, rings in its new color spread from the camera for eight
seconds, in every style. In the outline, its piece also swells. **Highlight changes** in the panel sets
how long that lasts, which changes get it and how big the rings are, or turns it off. Every choice shows
a sample. If the Mac is set to reduce motion, the rings stay in place and only fade. A question that is
still open after five minutes gets its rings once more.

PulseLab lives in the menu bar and has no Dock icon. Click its icon for the switches, the brightness
and the power button. If the icon is hidden, open the app again to show the panel. Quitting turns the
lights off.

It needs macOS 15 or later, and none of SidePulse's own software. It makes no network connections.

PulseLab is an independent project, not made or endorsed by the makers of SidePulse.

## Build

There is no ready-made app to download yet, so you build it yourself. That takes Xcode with Swift 6 or
later. It's only tested with Xcode 27.3.

You can paste this into your coding agent:

```text
Install PulseLab from https://github.com/anri-asaturov/PulseLab on this Mac.
Clone or update the repo, then read scripts/build.sh and Sources/PulseCore/AgentHooks.swift and tell me what the app will change on my Mac.
If I'm OK with that, run scripts/build.sh, copy build/PulseLab.app to /Applications and open it.
Don't edit my agents' settings yourself. I'll turn them on in the app's menu bar panel.
```

Or do it yourself:

    git clone https://github.com/anri-asaturov/PulseLab.git
    cd PulseLab
    scripts/build.sh
    open build/PulseLab.app

The script signs the app with your Apple Development certificate if you have one. Without it, the app works
too, but macOS asks again for access to the SidePulse after each build.

To run the tests:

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
- `SessionMotion` takes a session's levels from such a program once, `NotchDrawing` turns the result into
  animations in the picked `NotchStyle`, and macOS plays them at the notch without waking the app.
- `SessionOpener` opens a session or its app. `claude://resume`, the link that shows a session in Claude,
  isn't documented. It would take over a session that runs in a terminal, so it's only used for those that
  run in Claude itself.
- `SessionProcess` finds the app that a session's process belongs to, and its project from the folder it
  runs in. That isn't stored either.
- macOS keeps the pointer's events on the camera for itself, so `CameraPointer` watches for them instead of
  using a window. While there are sessions, every movement of the pointer wakes the app for a moment.
  `CameraPanel` is the list.
- `CameraActivity` finds out what macOS shows at the camera, and how wide it is. macOS doesn't tell, but it
  keeps clicks there for itself, and an app may ask which window would get a click. PulseLab asks about a few
  points ten times a second while there are sessions, and about all of it twice a second or after a change. The height and the border are measured on macOS 27.3 and fixed. The
  camera's own pill also grows and leans towards the pointer, but that is no activity.
- `CameraHover` makes the lights do the same as that pill. What macOS claims only changes in whole points, so
  following it looks jerky. Instead, it starts the same spring, with numbers fitted to a recording. An
  activity's pill does it too, but less, so while the pointer is there its size isn't updated for that.
- `Transitions` moves the lights along when an activity comes, goes or changes, and fades everything else, in
  0.2 seconds at most. If the Mac is set to reduce motion, it only fades.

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
- `LEDProgram` makes the text, and calculates what the device shows, for the preview in the panel.
- The device doesn't report bad programs, it only blinks red. So the tests check every kind of program, and
  the preview, with SidePulse's own LED engine (`sdled.wasm`). The app itself doesn't contain it.
- A Mac's card reader powers the device down after about three idle minutes. The app reads
  `STATUS.TXT` every 45 seconds to prevent that (Keep Device Awake in the ⋯ menu).
- `INIT.LED` holds the startup animation. The app never touches it.

`sdled.wasm` comes from [inteliwear/sidepulse](https://github.com/inteliwear/sidepulse) at commit
`7e2eff9`, under the MIT license in `ThirdParty/SidePulse-LICENSE.txt`.

## License

[MIT](LICENSE)
