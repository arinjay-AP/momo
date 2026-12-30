# Mo 0.12

A bridge that lets Claude control this Mac.

- **By voice:** say "Mo", then what you want. Or hold `\` then backspace, speak, let go. Your words go to Claude Code, which uses Mo's tools.
- **From a Claude chat:** the Claude desktop app can use Mo after you say yes. That lasts 1 hour.

Build and open it with `bash build.sh`. Press the shortcut again to stop Claude.

## What you can say
- "Remind me in 20 minutes to call home", "what timers are set", "cancel the first one"
- "Volume down", "set the volume to 30", "pause the music", "next song", "brightness up"
- "Dictate", then talk. It types your exact words without Claude. "New line" and "stop dictation" work.
- "Explain this page simply", "quiz me on this page"
- "Find my latest PDF", "open the second one". Claude sees file names, folders and dates, not what is inside.
- "Remember that my exam is on Monday", "forget my exam"

## In the menu
- The icon shows whether Mo is waiting, listening, working or talking.
- **Activity:** what Mo did and when. Saved only in `activity.json` in its own folder on this Mac. Typed text isn't saved.
- **Edit Shortcuts:** your own phrases, one per line, like `study mode = Open Notes, then open Spotify`.
- **Voice:** pick how Mo sounds. Better voices are a free download from Apple.
- **Speak Replies**, **Listen for "Mo"** and **Open at Login** can be turned on and off.

After it answers, Mo listens for about 6 seconds more, so you can carry on without saying its name.

## What Claude can do
Open apps and web pages, read the names of things in the front window, click, type, press keys and scroll.
It has no shell, no file access and takes no screenshots.

## Who can give commands
- Whoever can speak near the Mac. It can't tell voices apart.
- Its own Claude, and the real Claude app after you say yes. Mo checks this with Apple's signature.
- Every other program is refused.

## Rules in the code (Safety.swift)
- Asks you before sending, deleting, paying, posting, installing and similar
- Opening, closing and Return don't ask. In chat apps and web forms, Return still asks unless your command said to send or search
- Never changes security settings or permissions. It can open System Settings but can't read or click anything there
- Never touches password apps or password fields, and never types in Terminal
- These rules go by button names, so they can miss something. Watch it work.

## The shortcut
macOS has no built-in shortcut for two ordinary keys, so key presses pass through Mo while it looks for these two.
It never saves or sends them (`HotKey.swift`).

## What leaves this Mac
Your words and the text of the window in use go to Anthropic through Claude Code. Your voice stays here.
While it waits for "Mo", the microphone is on. What it hears is checked on this Mac and dropped at once.
It uses the Mac's own microphone, so AirPods keep their music quality.
Turn that off in the menu. It pauses while the screen is locked.
Mo itself has no tracking and makes no network requests. Its bridge is a file only your account can open.
