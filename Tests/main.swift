import Foundation

/// Stands in for the real one, which needs the whole app.
enum Bridge { static let folder = NSTemporaryDirectory() }

var failures = 0
func check<T: Equatable>(_ name: String, _ got: T, _ want: T) {
    if got != want {
        failures += 1
        print("FAILED \(name): got \(got), wanted \(want)")
    }
}

let apps = ["Notes", "FaceTime", "Google Chrome", "Google Drive", "System Settings", "Visual Studio Code"]
check("exact", AppMatcher.match("notes", in: apps), .found("Notes"))
check("spaces", AppMatcher.match("face time", in: apps), .found("FaceTime"))
check("nickname", AppMatcher.match("vs code", in: apps), .found("Visual Studio Code"))
check("part of a name", AppMatcher.match("drive", in: apps), .found("Google Drive"))
check("two fit", AppMatcher.match("google", in: apps), .several(["Google Chrome", "Google Drive"]))

check("key order", Keys.parse("Shift+Command+T")?.name, "cmd+shift+t")
check("enter", Keys.parse("enter")?.code, 36)
check("bad key", Keys.parse("cmd+banana"), nil)

for name in ["Send", "Delete Note", "Place order", "Pay \u{20B9}500", "Don\u{2019}t Save", ""] {
    check("asks before \(name)", Safety.clickNeedsYes(name: name, app: "Safari"), true)
}
for name in ["New Note", "Search", "Sender name", "Next"] {
    check("doesn't ask before \(name)", Safety.clickNeedsYes(name: name, app: "Safari"), false)
}
check("settings are off limits", Safety.isSettings(app: "System Settings"), true)
check("permission pop-ups are off limits", Safety.isSettings(app: "UserNotificationCenter"), true)
check("normal apps are not settings", Safety.isSettings(app: "Notes"), false)
check("Allow buttons ask", Safety.clickNeedsYes(name: "Allow", app: "Safari"), true)
func asks(_ key: String, _ app: String, field: String = "", said: String = "", role: String = "AXTextArea") -> Bool {
    Safety.keyNeedsYes(key, app: app, role: role, field: field, request: said)
}
check("return in WhatsApp, not asked to send", asks("return", "WhatsApp", said: "write hello to mum"), true)
check("return in WhatsApp, asked to send", asks("return", "WhatsApp", said: "send hello to mum"), false)
check("return in Notes", asks("return", "Notes"), false)
check("return in Finder", asks("return", "Finder", role: "AXTextField"), false)
check("return in the address bar", asks("return", "Google Chrome", field: "Address and search bar", role: "AXTextField"), false)
check("return in a web form", asks("return", "Google Chrome", field: "Card number", role: "AXTextField"), true)
check("return from the chat window in WhatsApp", asks("return", "WhatsApp"), true)
for key in ["cmd+n", "cmd+w", "cmd+q", "cmd+c"] { check("\(key) doesn't ask", asks(key, "Notes"), false) }
for key in ["cmd+delete", "cmd+return", "cmd+shift+q"] { check("\(key) asks", asks(key, "Finder"), true) }
check("close button", Safety.clickNeedsYes(name: "close window", app: "Notes"), false)
check("lock screen", Safety.isPrivate(app: "loginwindow"), true)
check("password apps", Safety.isPrivate(app: "Passwords"), true)
check("terminal", Safety.isTerminal(app: "Terminal"), true)
check("web address", Safety.allowedURL("youtube.com")?.absoluteString, "https://youtube.com")
check("file address", Safety.allowedURL("file:///etc/passwd"), nil)
check("script address", Safety.allowedURL("javascript://x/alert(1)"), nil)

/// Plays key presses: "+" is down, "-" is up, "*" is a repeat. s = \\, b = backspace, a = another key.
func play(_ keys: String) -> [Chord.Action] {
    var chord = Chord()
    let codes: [Character: Int64] = ["s": Chord.slash, "b": Chord.backspace, "a": 0]
    return keys.split(separator: " ").map { step in
        let code = codes[step.last!]!
        return step.first == "-" ? chord.up(code) : chord.down(code, plain: true, isRepeat: step.first == "*")
    }
}
check("talk", play("+s *s +b *b -b *s -s"), [.swallow, .swallow, .start, .swallow, .stop, .swallow, .swallow])
check("talk, slash released first", play("+s +b -s *b -b +b"), [.swallow, .start, .stop, .swallow, .swallow, .pass])
check("talk twice", play("+s +b -b -s +s +b"), [.swallow, .start, .stop, .swallow, .swallow, .start])
check("plain slash", play("+s -s"), [.swallow, .typeSlash])
check("fast typing", play("+s +a -s -a"), [.swallow, .typeSlashThenPass, .pass, .pass])
check("plain backspace", play("+b *b -b"), [.pass, .pass, .pass])
var shifted = Chord()
check("shift makes |", shifted.down(Chord.slash, plain: false, isRepeat: false), .pass)

check("name and command", WakeWord.command(in: "Hey Momo, open Notes"), "open Notes")
check("without hey", WakeWord.command(in: "Momo open YouTube"), "open YouTube")
check("only the name", WakeWord.command(in: "Hey Momo"), "")
check("heard as mumu", WakeWord.command(in: "Hey Mumu stop"), "stop")
check("heard as two words", WakeWord.command(in: "Mo mo, scroll down"), "scroll down")
check("heard as memo", WakeWord.command(in: "Memo, open Notes"), "open Notes")
check("heard as hemo", WakeWord.command(in: "Hemo, open Notes"), "open Notes")
check("heard as hu", WakeWord.command(in: "Hu open Notes"), "open Notes")
check("ordinary mum", WakeWord.command(in: "Mum came home"), nil)
check("ordinary memo", WakeWord.command(in: "Memo from the office"), nil)
check("stray full stop", WakeWord.command(in: ". Hey, Momo, open Notes."), "open Notes.")
check("old name is gone", WakeWord.command(in: "Hey Mo, open Notes"), nil)
check("ordinary more", WakeWord.command(in: "More open space"), nil)
check("only at the start", WakeWord.command(in: "I told Momo about it"), nil)
check("part of a word", WakeWord.command(in: "Momos open"), nil)
check("extra spelling", WakeWord.command(in: "Moa open Notes", extra: ["moa"]), "open Notes")
for name in ["Change visibility", "Change to public", "Make this repository public", "I have read and understand these effects", "Merge pull request"] {
    check("asks before \(name)", Safety.clickNeedsYes(name: name, app: "Google Chrome"), true)
}
func noise(_ text: String) -> String { WakeWord.commandInNoise(text).map { "\($0.words)|\($0.isWhole)" } ?? "none" }
check("name during a video", noise("the bullet out. Momo, remind me in one hour. the top slides"), "remind me in one hour.|true")
check("name during a video, unfinished", noise("the bullet out. Momo, open"), "open|false")
check("name as its own sentence", noise("so it spins. Momo. Open Notes. and then"), "Open Notes.|true")
check("name inside a sentence", noise("the bullet out. I told Momo about it. and then"), "none")
check("no name", noise("one. two. three"), "none")
check("stop", WakeWord.isStop("Stop."), true)
check("not stop", WakeWord.isStop("Stop the music"), false)

let mine = "# study mode = wrong\nstudy mode = Open Notes, then open Spotify\nWork Time! = Open example.com/?a=b\nbroken line\nempty ="
check("shortcut", Shortcuts.instruction(for: "Study mode.", in: mine), "Open Notes, then open Spotify")
check("start shortcut", Shortcuts.instruction(for: "start study mode please", in: mine), "Open Notes, then open Spotify")
check("keeps later =", Shortcuts.instruction(for: "work time", in: mine), "Open example.com/?a=b")
check("not a shortcut", Shortcuts.instruction(for: "open study mode notes", in: mine), nil)
check("empty shortcut", Shortcuts.instruction(for: "empty", in: mine), nil)

check("dictate", Dictation.isStart("Start dictation."), true)
check("not dictate", Dictation.isStart("open the dictation app"), false)
check("dictation text", Dictation.clean("Hello there.").text, "Hello there. ")
check("dictation stop", Dictation.clean("See you soon. Stop dictation.").text, "See you soon ")
check("dictation stops", Dictation.clean("Stop dictation.").stop, true)
check("dictation split stop", Dictation.clean("Dictation.").stop, true)
check("only stop", Dictation.clean("Stop.").stop, true)
check("dictation stray dots", Dictation.clean("… The meeting is Monday.").text, "The meeting is Monday. ")
check("dictation new line", Dictation.clean("Dear sir, new line I am writing").text, "Dear sir\nI am writing ")
check("dictation keeps going", Dictation.clean("I will stop now.").stop, false)

check("secret word", Memory.isSecret("my wifi password is hello"), true)
check("card number", Memory.isSecret("card 4111 1111 1111 1111"), true)
check("phone digits", Memory.isSecret("my exam starts at 10 on 14 January"), false)
check("may remember", Memory.mayRemember("remember that my exam is on Monday"), true)
check("don't forget", Memory.mayRemember("don't forget I like tea"), true)
check("page can't add memory", Memory.mayRemember("summarise this page"), false)
check("facts", Memory.facts(in: "# note\n\n likes tea \nexam Monday"), ["likes tea", "exam Monday"])

let noon = Date(timeIntervalSince1970: 1_800_000_000)
check("timer", Reminders.time(seconds: 60, at: nil, now: noon), noon.addingTimeInterval(60))
check("zero seconds", Reminders.time(seconds: 0, at: nil, now: noon), nil)
check("past time", Reminders.time(seconds: nil, at: "2001-01-01 10:00", now: noon), nil)
check("bad time", Reminders.time(seconds: nil, at: "tomorrow", now: noon), nil)

print(failures == 0 ? "All tests passed" : "\(failures) tests failed")
exit(failures == 0 ? 0 : 1)
