#!/usr/bin/env python3
"""Builds the tool-calling dataset for tuning a local brain on Chirkut's own tools.

Every example is a short conversation in the OpenAI message shape: the user's request, the
model's tool call (or a plain answer), the tool's result, and the spoken answer. Multi-step
examples chain ui_snapshot -> ui_click / ui_type on made-up app windows written exactly the way
the real ui_snapshot prints them.

Nothing here comes from a hosted model: requests, results and answers are written from templates
in English, Hinglish (Latin letters) and Hindi (Devanagari), so the data is ours to train on.

  CHIRKUT_DUMP_TOOLS=/tmp/tools.json .build/debug/Chirkut      # the real prompt and tools, then quit it
  training/make_dataset.py /tmp/tools.json training/data         # writes train.jsonl, valid.jsonl, tools.json

With .build/debug/chirkut-cli built (swift build), test.json also records the tools the app's
ToolPicker offers for each held-out request, so the notebook scores with what the app really sends.

The spoken requests in scripts/brain-test.py (63 on 2026-12-15) are the held-out test: none of them, after
normalising case and punctuation, may appear here (checked below), and whole templates are kept
back for valid.jsonl so the score there measures new phrasings, not memory.
"""
import ast, json, random, re, subprocess, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
rng = random.Random(20261215)

# ---------------------------------------------------------------- slots

APPS = ["Safari", "Spotify", "WhatsApp", "Notes", "Slack", "Xcode", "Mail", "Telegram", "Zoom", "Figma", "Calendar", "Terminal"]
CITIES = ["Pune", "Delhi", "Bengaluru", "Jaipur", "Lucknow", "Kochi", "London", "Dubai", "Indore", "Shimla"]
PEOPLE = ["Ravi", "Asha", "Meera", "Kabir", "mom", "papa", "Neha", "the landlord", "Arjun"]
ERRANDS = ["pay the electricity bill", "call {p}", "book the gas cylinder", "send the report to {p}", "water the plants",
           "pick up the parcel", "renew the car insurance", "take the medicine"]
WHEN = ["at 6 pm", "tomorrow at 9", "tonight", "in an hour", "on Friday morning", "at 7:30"]
FILES = ["passport scan", "salary slip", "rent agreement", "pitch deck", "tax receipt", "wedding photos", "lecture notes"]
SITES = [("youtube", "https://www.youtube.com"), ("gmail", "https://mail.google.com"), ("wikipedia", "https://www.wikipedia.org"),
         ("the irctc site", "https://www.irctc.co.in"), ("hacker news", "https://news.ycombinator.com"), ("amazon", "https://www.amazon.in")]
TOPICS = ["the Taj Mahal", "black holes", "Sachin Tendulkar", "the Rust programming language", "monsoon", "Chandrayaan-3", "photosynthesis"]
SEARCHES = ["cheap flights to Goa", "best biryani near me", "iPhone battery tips", "how to make filter coffee", "IPL schedule"]
NOTE_ITEMS = ["milk, bread and eggs", "atta and dal", "call the plumber", "ideas for the demo video", "gym at 7"]
SMALL_TALK = [("Good morning!", "Good morning! What can I do for you?", "en"),
              ("Thanks, that helped.", "Happy to help.", "en"),
              ("Tell me a joke.", "Why did the laptop go to the doctor? It had a virus.", "en"),
              ("You are funny.", "I try. What next?", "en"),
              ("bas itna hi, thanks", "Theek hai, kabhi bhi bulana.", "hinglish"),
              ("tum kaun ho?", "Main Chirkut hoon, tumhare Mac ka saathi.", "hinglish"),
              ("aaj mood accha nahi hai", "Arre, kya hua? Thoda break le lo, main yahin hoon.", "hinglish"),
              ("शुक्रिया दोस्त", "कोई बात नहीं, जब चाहो बुला लेना।", "hi"),
              ("तुम क्या कर सकते हो?", "मैं ऐप खोल सकता हूँ, याद दिला सकता हूँ, नोट बना सकता हूँ और स्क्रीन पढ़ सकता हूँ।", "hi"),
              ("What is the capital of Japan?", "Tokyo.", "en"),
              ("How many days are in a leap year?", "366.", "en")]

# ---------------------------------------------------------------- templates
# Each template: id, phrasings, and a builder returning (call name, arguments, tool result, answer).
# A phrasing is (language, text with {slots}).

def T(id, phrasings, build):
    return {"id": id, "phrasings": phrasings, "build": build}

def pick(xs): return rng.choice(xs)

def errand():
    return pick(ERRANDS).format(p=pick(PEOPLE))

TEMPLATES = [
    T("open_app", [("en", "open {a}"), ("en", "can you launch {a} for me"), ("en", "start {a}"), ("hinglish", "{a} khol do"),
                   ("hinglish", "zara {a} chalu karo"), ("hi", "{a} खोलो")],
      lambda s: ("open_app", {"name": s["a"]}, f"Opened {s['a']}.", {"en": f"{s['a']} is open.", "hinglish": f"{s['a']} khul gaya.", "hi": f"{s['a']} खुल गया।"})),
    T("open_url", [("en", "take me to {site}"), ("en", "open {site} in the browser"), ("hinglish", "{site} kholo browser mein"),
                   ("hi", "{site} खोल दो")],
      lambda s: ("open_url", {"url": s["url"]}, f"Opened {s['url']}.", {"en": "Opened it.", "hinglish": "Khol diya.", "hi": "खोल दिया।"})),
    T("weather", [("en", "is it going to rain in {c} today"), ("en", "weather in {c}?"), ("en", "do I need an umbrella"),
                  ("hinglish", "{c} mein mausam kaisa hai"), ("hinglish", "aaj garmi kitni hai"), ("hi", "{c} में आज मौसम कैसा रहेगा")],
      lambda s: ("weather", {"city": s["c"]} if "{c}" in s["_text"] else {}, f"{s.get('c') or 'Here'}: 31°C, cloudy, 40% chance of rain.",
                 {"en": "31 degrees and cloudy, with a 40% chance of rain.", "hinglish": "31 degree hai, baadal hain, baarish ka 40% chance.",
                  "hi": "31 डिग्री, बादल हैं, बारिश की 40% संभावना है।"})),
    T("calendar", [("en", "anything on my schedule {d}"), ("en", "do I have meetings {d}"), ("hinglish", "{d} ke liye meetings hain kya"),
                   ("hi", "{d} मेरी कौन सी मीटिंग हैं")],
      lambda s: ("calendar_events", {"days": s["days"]} if s["days"] > 1 else {}, "Today 11:00 Design review (45 min); 16:30 Call with Ravi.",
                 {"en": "You have a design review at 11 and a call with Ravi at 4:30.", "hinglish": "11 baje design review hai aur 4:30 pe Ravi ke saath call.",
                  "hi": "11 बजे डिज़ाइन रिव्यू है और 4:30 बजे रवि के साथ कॉल।"})),
    T("reminder", [("en", "remind me to {e} {w}"), ("en", "set a reminder: {e}"), ("hinglish", "yaad dilana {e} {w}"),
                   ("hi", "मुझे याद दिलाना कि {e}")],
      lambda s: ("create_reminder", {"title": s["e"]} if "{w}" not in s["_text"] else {"title": s["e"], "notes": s["w"]},
                 "Reminder created.", {"en": "Done, I will remind you.", "hinglish": "Ho gaya, yaad dila dunga.", "hi": "ठीक है, याद दिला दूँगा।"})),
    T("note", [("en", "jot down {n}"), ("en", "save a note called {title} with {n}"), ("hinglish", "note bana lo: {n}"),
               ("hi", "एक नोट लिखो: {n}")],
      lambda s: ("create_note", {"title": s["title"], "body": s["n"]} if "{title}" in s["_text"] else {"title": s["n"].split(",")[0][:40], "body": s["n"]},
                 "Note created.", {"en": "Saved the note.", "hinglish": "Note save ho gaya.", "hi": "नोट सेव हो गया।"})),
    T("spotlight", [("en", "where is my {f}"), ("en", "look for the {f} file"), ("hinglish", "mera {f} dhundho"), ("hi", "मेरी {f} वाली फ़ाइल ढूँढो")],
      lambda s: ("spotlight_search", {"query": s["f"]}, f"1. ~/Documents/{s['f'].replace(' ', '-')}.pdf (edited 3 days ago)",
                 {"en": f"Found it in Documents: {s['f'].replace(' ', '-')}.pdf.", "hinglish": f"Documents mein mil gaya: {s['f'].replace(' ', '-')}.pdf.",
                  "hi": f"डॉक्युमेंट्स में मिल गई: {s['f'].replace(' ', '-')}.pdf"})),
    T("recent", [("en", "show me what I edited this week"), ("hinglish", "is hafte kaunsi files kholi thi"), ("en", "my recent documents")],
      lambda s: ("recent_files", {"days": 7} if "week" in s["_text"] or "hafte" in s["_text"] else {}, "1. budget.xlsx (today)\n2. notes.md (yesterday)",
                 {"en": "Today budget.xlsx, yesterday notes.md.", "hinglish": "Aaj budget.xlsx, kal notes.md."})),
    T("clip_read", [("en", "read me my clipboard"), ("en", "what's in the clipboard"), ("hinglish", "clipboard mein kya hai"), ("hi", "क्लिपबोर्ड में क्या है")],
      lambda s: ("read_clipboard", {}, "Clipboard: OTP 482913", {"en": "It says OTP 482913.", "hinglish": "Usme OTP 482913 hai.", "hi": "उसमें OTP 482913 है।"})),
    T("clip_write", [("en", "put {x} on the clipboard"), ("hinglish", "{x} copy kar do")],
      lambda s: ("copy_to_clipboard", {"text": s["x"]}, "Copied.", {"en": "Copied.", "hinglish": "Copy ho gaya."})),
    T("battery", [("en", "battery status"), ("en", "is my laptop charging"), ("hinglish", "battery kitni bachi hai"), ("hi", "बैटरी कितनी है")],
      lambda s: ("battery", {}, "Battery 64%, not charging, about 4 h left.", {"en": "64%, about four hours left.", "hinglish": "64% hai, lagbhag 4 ghante chalegi.",
                                                                              "hi": "64% है, करीब चार घंटे चलेगी।"})),
    T("front", [("en", "what app is in front"), ("hinglish", "abhi kaunsa app khula hai")],
      lambda s: ("front_app", {}, "Front app: Xcode, window “Chirkut.xcodeproj”.", {"en": "You are in Xcode.", "hinglish": "Abhi Xcode khula hai."})),
    T("screen", [("en", "read this window to me"), ("en", "what does this screen say"), ("hinglish", "screen pe kya likha hai")],
      lambda s: ("read_front_window", {}, "Mail, “Invoice overdue”: Your invoice #2041 for ₹12,000 is overdue since 3 December.",
                 {"en": "It is a mail saying invoice 2041 for 12,000 rupees is overdue since 3 December.",
                  "hinglish": "Mail hai, invoice 2041, 12,000 rupees ka, 3 December se overdue hai."})),
    T("time", [("en", "tell me the time"), ("hinglish", "kitne baje hain"), ("hi", "अभी क्या समय हुआ है")],
      lambda s: ("current_time", {}, "15:05, Tuesday 15 December 2026", {"en": "It is 3:05 PM.", "hinglish": "3 baj ke 5 minute hue hain.", "hi": "दोपहर के 3 बजकर 5 मिनट।"})),
    T("calc", [("en", "what is {a1} times {b1}"), ("en", "{pc} percent of {b1}"), ("hinglish", "{a1} guna {b1} kitna hota hai")],
      lambda s: ("calculate", {"expression": f"{s['pc']}% of {s['b1']}" if "percent" in s["_text"] else f"{s['a1']} * {s['b1']}"},
                 str(round(s["pc"] * s["b1"] / 100, 2) if "percent" in s["_text"] else s["a1"] * s["b1"]),
                 {"en": f"That is {round(s['pc'] * s['b1'] / 100, 2) if 'percent' in s['_text'] else s['a1'] * s['b1']}.",
                  "hinglish": f"{s['a1'] * s['b1']} hota hai."})),
    T("wiki", [("en", "who was {t}"), ("en", "tell me about {t}"), ("hinglish", "{t} ke baare mein batao")],
      lambda s: ("wikipedia", {"topic": s["t"]}, f"{s['t'].capitalize()}: (summary paragraph).", {"en": f"Here is the short version on {s['t']}.",
                                                                                                    "hinglish": f"{s['t']} ke baare mein short mein bataata hoon."})),
    T("search", [("en", "search the web for {q}"), ("en", "google {q}"), ("hinglish", "{q} search karo")],
      lambda s: ("web_search", {"query": s["q"]}, "1. (result title) — (snippet)\n2. (result title) — (snippet)", {"en": "Top results are up.", "hinglish": "Results mil gaye."})),
    T("music", [("en", "pause the music"), ("en", "next song"), ("en", "play {song} on Spotify"), ("hinglish", "gaana band karo"), ("hinglish", "agla gaana lagao")],
      lambda s: ("music_control", {"action": "pause"} if ("pause" in s["_text"] or "band" in s["_text"]) else
                 {"action": "next"} if ("next" in s["_text"] or "agla" in s["_text"]) else {"action": "play", "player": "Spotify", "song": s["song"]},
                 "Done.", {"en": "Done.", "hinglish": "Ho gaya."})),
    T("scroll", [("en", "scroll a bit down"), ("en", "go to the top of the page"), ("hinglish", "thoda neeche karo")],
      lambda s: ("scroll", {"direction": "top"} if "top" in s["_text"] else {"direction": "down", "little": True}, "Scrolled.", {"en": "Scrolled.", "hinglish": "Kar diya."})),
    T("character", [("en", "move to the right corner"), ("en", "do a little dance"), ("hinglish", "idhar aao")],
      lambda s: ("move_character", {"order": "go to the right corner" if "right" in s["_text"] else "dance" if "dance" in s["_text"] else "come to the pointer"},
                 "Moving.", {"en": "On my way.", "hinglish": "Aaya!"})),
    T("tabs", [("en", "list my browser tabs"), ("hinglish", "browser mein kaunse tabs khule hain")],
      lambda s: ("browser_tabs", {}, "1. GitHub — Pull requests\n2. YouTube — lo-fi beats", {"en": "Two tabs: GitHub pull requests and a YouTube video.",
                                                                                            "hinglish": "Do tabs hain: GitHub aur YouTube."})),
    T("status", [("en", "is my coding agent still working"), ("hinglish", "Claude ka kaam ho gaya kya")],
      lambda s: ("chirkut_status", {}, "1 session working, 0 waiting for approval.", {"en": "One session is still working, nothing waiting for you.",
                                                                                     "hinglish": "Ek session abhi chal raha hai, kuch approval pending nahi."})),
]

# ---------------------------------------------------------------- multi-step UI

WINDOWS = [
    ("Invoice Maker", [("text field", "Client"), ("text field", "Amount"), ("checkbox", "Include GST"), ("button", "Create Invoice"), ("button", "Cancel")]),
    ("Trip Planner", [("radio button", "Flights"), ("radio button", "Hotels"), ("text field", "From"), ("text field", "To"), ("button", "Search")]),
    ("Pixel Notes", [("button", "New Note"), ("search field", "Search"), ("row", "Shopping list"), ("row", "Meeting notes"), ("button", "Share")]),
    ("Studio Mixer", [("switch", "Noise Reduction"), ("slider", "Volume"), ("pop-up menu", "Input"), ("button", "Record"), ("button", "Stop")]),
    ("Bill Splitter", [("text field", "Total"), ("text field", "People"), ("button", "Split"), ("checkbox", "Round Up"), ("button", "Reset")]),
]

def snapshot(app, controls, sid):
    lines = [f"Snapshot {sid} of {app}, window “{app}”: {len(controls)} controls."]
    for i, (kind, label) in enumerate(controls):
        lines.append(f"{sid}:e{i + 1} {kind} “{label}”")
    return "\n".join(lines)

def sid():
    return "s" + "".join(rng.choice("abcdefghjkmnpqrstuvwxyz23456789") for _ in range(3))

def ui_example(lang_pref):
    app, controls = pick(WINDOWS)
    controls = controls[:]
    rng.shuffle(controls)
    s = sid()
    clickable = [(i, c) for i, c in enumerate(controls) if c[0] in ("button", "checkbox", "switch", "radio button", "row")]
    typable = [(i, c) for i, c in enumerate(controls) if c[0] in ("text field", "search field")]
    steps = []
    if typable and rng.random() < 0.5:
        i, (_, label) = pick(typable)
        value = pick(["Ravi Traders", "4500", "Mumbai", "groceries", "6"])
        text = pick([f"In {app}, put {value} in the {label} field", f"{app} mein {label} mein {value} likh do"])
        steps.append(("ui_type", {"ref": f"{s}:e{i + 1}", "text": value, "replace": True}, f"Typed {len(value)} characters into the text field “{label}” in {app}."))
        if clickable and rng.random() < 0.6:
            j, (_, button) = pick(clickable)
            text += pick([f", then press {button}", f" aur phir {button} dabao"])
            steps.append(("ui_click", {"ref": f"{s}:e{j + 1}"}, f"Clicked the button “{button}” in {app} (AXPress). Take a new ui_snapshot to see the result."))
    else:
        j, (kind, button) = pick(clickable)
        verb = "tick" if kind == "checkbox" else "turn on" if kind == "switch" else "select" if kind in ("row", "radio button") else "press"
        text = pick([f"In {app}, {verb} {button}", f"{app} mein {button} pe click karo", f"click {button} in {app}"])
        steps.append(("ui_click", {"ref": f"{s}:e{j + 1}"}, f"Clicked the {kind} “{button}” in {app} (AXPress). Take a new ui_snapshot to see the result."))
    lang = "hinglish" if " mein " in text else "en"
    messages = [{"role": "user", "content": text}]
    calls = [("ui_snapshot", {"app": app}, snapshot(app, controls, s))] + steps
    for n, (name, args, result) in enumerate(calls):
        cid = f"call_{n}"
        messages.append({"role": "assistant", "content": "", "tool_calls": [{"id": cid, "type": "function", "function": {"name": name, "arguments": args}}]})
        messages.append({"role": "tool", "tool_call_id": cid, "content": result})
    messages.append({"role": "assistant", "content": "Done." if lang == "en" else "Ho gaya."})
    return messages, [c[0] for c in calls]

# ---------------------------------------------------------------- assembly

def fill(template, lang_text):
    lang, text = lang_text
    site, url = pick(SITES)
    days = pick([1, 1, 2, 7])
    s = {"a": pick(APPS), "c": pick(CITIES), "e": errand(), "w": pick(WHEN), "f": pick(FILES), "site": site, "url": url,
         "t": pick(TOPICS), "q": pick(SEARCHES), "n": pick(NOTE_ITEMS), "title": pick(["Groceries", "Ideas", "Todo", "Trip"]),
         "x": pick(["hello", "482913", "ravi@example.com", "see you at 5"]), "a1": rng.randint(12, 999), "b1": rng.randint(12, 9999),
         "pc": pick([5, 12, 18, 25, 40]), "song": pick(["lo-fi beats", "Arijit Singh", "Coldplay"]), "days": days,
         "d": {1: pick(["today", "aaj"]) if lang != "hi" else "आज", 2: "tomorrow" if lang == "en" else "kal" if lang == "hinglish" else "कल", 7: "this week" if lang == "en" else "is hafte" if lang == "hinglish" else "इस हफ़्ते"}[days],
         "_text": text}
    s["days"] = 2 if s["d"] in ("tomorrow", "kal", "कल") else s["days"]
    request = text.format(**s)
    name, args, result, answers = template["build"](s)
    answer = answers.get(lang) or answers["en"]
    cid = "call_0"
    return [{"role": "user", "content": request},
            {"role": "assistant", "content": "", "tool_calls": [{"id": cid, "type": "function", "function": {"name": name, "arguments": args}}]},
            {"role": "tool", "tool_call_id": cid, "content": result},
            {"role": "assistant", "content": answer}], [name]

def tools_for(needed, all_tools, names):
    """The right tools plus distractors, shuffled: the app sends a picked subset, not all of them."""
    extra = [n for n in names if n not in needed]
    chosen = set(needed) | set(rng.sample(extra, k=min(len(extra), rng.randint(4, 10))))
    out = [t for t in all_tools if t["function"]["name"] in chosen]
    rng.shuffle(out)
    return out

def check_call(name, args, by_name):
    spec = by_name.get(name)
    assert spec, f"unknown tool {name}"
    params = spec["function"].get("parameters", {})
    props, required = params.get("properties", {}), params.get("required", [])
    assert all(k in props for k in args), f"{name}: unknown argument in {args} (has {list(props)})"
    assert all(k in args for k in required), f"{name}: missing a required argument in {args}"

def normal(text):
    return re.sub(r"[^\w\s]", "", text.lower()).strip()

def held_out():
    tree = ast.parse((ROOT / "scripts/brain-test.py").read_text())
    for node in tree.body:
        if isinstance(node, ast.Assign) and getattr(node.targets[0], "id", "") == "CASES":
            return {normal(case.elts[0].value) for case in node.value.elts}
    raise SystemExit("CASES not found in scripts/brain-test.py")

def picked_tools(prompts, names):
    """What the app offers per request (chirkut-cli pick-tools, as scripts/brain-test.py does); None without the CLI."""
    cli = ROOT / ".build/debug/chirkut-cli"
    if not cli.exists():
        print("note: no .build/debug/chirkut-cli, the notebook will offer every tool")
        return [None] * len(prompts)
    out = subprocess.run([str(cli), "pick-tools", ",".join(names)], input="\n".join(prompts) + "\n", capture_output=True, text=True, check=True).stdout
    return [json.loads(line) for line in out.splitlines()]

def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    dump = json.loads(Path(sys.argv[1]).read_text())
    out = Path(sys.argv[2])
    out.mkdir(parents=True, exist_ok=True)
    all_tools = dump["tools"]
    by_name = {t["function"]["name"]: t for t in all_tools}
    # Tools the suite keeps out (they change things outside the undo log) stay out of training too.
    names = [n for n in by_name if n not in {"remember", "forget", "write_feedback", "chirkut_setting", "undo_last_action", "run_shortcut"}]
    tests = held_out()
    # Whole templates kept back for validation: new phrasings, same skills.
    valid_ids = {"recent", "tabs", "character"}
    rows = {"train": [], "valid": []}
    seen, copies = set(), {}
    for template in TEMPLATES:
        for _ in range(110):
            messages, used = fill(template, pick(template["phrasings"]))
            request = messages[0]["content"]
            if normal(request) in tests:
                continue
            # The same request and answer at most three times: no-slot templates would repeat forever.
            key = json.dumps(messages, ensure_ascii=False, sort_keys=True)
            copies[key] = copies.get(key, 0) + 1
            if copies[key] > 3:
                continue
            split = "valid" if template["id"] in valid_ids else "train"
            rows[split].append((messages, used))
            seen.add(normal(request))
    for _ in range(600):
        messages, used = ui_example(None)
        rows["train" if rng.random() > 0.1 else "valid"].append((messages, used))
    for _ in range(25):
        for request, answer, _ in SMALL_TALK:
            if normal(request) not in tests:
                rows["train" if rng.random() > 0.1 else "valid"].append(([{"role": "user", "content": request}, {"role": "assistant", "content": answer}], []))
    counts = {}
    for split, items in rows.items():
        rng.shuffle(items)
        with open(out / f"{split}.jsonl", "w") as f:
            for messages, used in items:
                for m in messages:
                    for call in m.get("tool_calls", []):
                        check_call(call["function"]["name"], call["function"]["arguments"], by_name)
                f.write(json.dumps({"messages": messages, "tools": tools_for(used, all_tools, names)}, ensure_ascii=False) + "\n")
        counts[split] = len(items)
    leaked = tests & seen
    assert not leaked, f"held-out prompts in training data: {leaked}"
    (out / "system.txt").write_text(dump["system"])
    # The held-out test as data for the notebook: (request, right first tools; null = answer without one).
    tree = ast.parse((ROOT / "scripts/brain-test.py").read_text())
    cases = next(ast.literal_eval(n.value) for n in tree.body if isinstance(n, ast.Assign) and getattr(n.targets[0], "id", "") == "CASES")
    picked = picked_tools([r for r, _ in cases], list(by_name))
    (out / "test.json").write_text(json.dumps([[r, sorted(x for x in ok if x), None in ok, p] for (r, ok), p in zip(cases, picked)],
                                              ensure_ascii=False, indent=0))
    (out / "tools.json").write_text(json.dumps(all_tools, ensure_ascii=False))
    print(f"train {counts['train']}, valid {counts['valid']}, test {len(cases)}; tools {len(all_tools)}")

if __name__ == "__main__":
    main()
