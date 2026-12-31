# Momo

**Your Mac, on voice.** Say *"Hey Momo, open Spotify"* and watch it happen.

Momo lives in your menu bar, listens for its name, and uses Claude to click, type and find things for you.
Native Swift, no tracking, and your voice stays on your Mac.

## Try saying

| Say | Momo does |
|---|---|
| "Hey Momo, open Spotify" | Opens apps and websites |
| "Hey Momo, click the search box and type physics notes" | Clicks, types and scrolls |
| "Hey Momo, start dictation" | Types what you say, in any app |
| "Hey Momo, quiz me on this page" | Reads the page and asks you questions |
| "Hey Momo, explain this simply" | Explains what's on screen, out loud |
| "Hey Momo, remind me in 20 minutes to call home" | Sets timers and reminders |
| "Hey Momo, find my latest PDF" | Finds files by name, type or date |
| "Hey Momo, next song" | Controls music, volume and brightness |
| "Hey Momo, remember that my exam is on Monday" | Remembers it for later |

Prefer keys? Hold `\` and backspace while you speak.

## More in the menu bar

- **Your own shortcuts:** `study mode = Open Notes, then open Spotify`
- **Activity:** everything Momo did, and when
- **Voices:** pick how Momo sounds
- **Live icon:** see if it's waiting, listening, working or talking

## Install

You need macOS 26 or later, Apple's Command Line Tools (`xcode-select --install`), and
[Claude Code](https://code.claude.com) signed in with your own plan.

```bash
git clone https://github.com/arinjay-AP/momo.git
cd momo
bash make-key.sh   # once, so updates keep your permissions
bash build.sh      # tests, builds and opens Momo
```

Allow **Accessibility**, **Microphone** and **Speech Recognition** when macOS asks, then say "Hey Momo".

## How it works

1. Your Mac turns your voice into text, using Apple's on-device speech.
2. Your request goes to Claude Code, which picks from a short list of tools.
3. Momo checks each step against its [safety rules](Sources/Safety.swift), then does it.

## Safety and privacy

- Momo asks before buttons like Send, Delete, Pay or Make public.
- It stays out of System Settings, password apps, password fields and Terminal.
- Requests go to Anthropic through Claude Code, along with the text of the window in front, file names or saved facts when they're
  needed. Dictation and everything Momo hears before its name stay on your Mac.
- Accessibility lets Momo click and type for you, and it answers to any voice nearby. It's an early version, so keep an eye on it
  while it works.

To remove it, quit Momo and delete `~/Applications/Momo.app` and `~/Library/Application Support/Momo`.

## Licence

[MIT](LICENSE) © 2026 Arinjay Pareek. Not affiliated with Anthropic or Apple.
