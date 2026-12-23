#!/usr/bin/env python3
"""Which on-device model makes a good brain for Chirkut?

For each model: start llama-server the way the app does, send real spoken orders with the app's
own system prompt and tools, and check the FIRST step the model takes. No tool is ever run, so
nothing on the Mac changes. Reports right first steps, time to the first word, speed and memory.

  CHIRKUT_DUMP_TOOLS=/tmp/tools.json .build/debug/Chirkut      # writes the prompt and tools, then quit it
  scripts/brain-test.py /tmp/tools.json <llama-server> model1.gguf model2.gguf ...

  --pick <chirkut-cli>   offer each order only the tools the app's picker chooses
  --mmproj <file>        load the vision file too, as the app does
  --lora <file>          load a tool-call add-on on top of the model
"""
import json, os, socket, subprocess, sys, time, urllib.request

# (what the user says, the tools that are a right first step; None = just answer, no tool)
CASES = [
    ("open YouTube", {"open_url", "open_app"}),
    ("open WhatsApp", {"open_app"}),
    ("what's the weather today", {"weather"}),
    ("weather in Mumbai tomorrow", {"weather"}),
    ("what is on my screen right now", {"read_front_window", "front_app", "read_screen_text", "ui_snapshot"}),
    ("which app am I using", {"front_app"}),
    ("summarise this page", {"read_front_window", "browser_read_page", "browser_tabs", "read_screen_text"}),
    ("what do I have on my calendar tomorrow", {"calendar_events"}),
    ("am I free at 4 pm today", {"calendar_events"}),
    ("remind me to call mom at 5 pm", {"create_reminder"}),
    ("make a note: buy milk and eggs", {"create_note"}),
    ("find my resume file", {"spotlight_search", "recent_files"}),
    ("what files did I work on recently", {"recent_files"}),
    ("what did I copy", {"read_clipboard"}),
    ("copy the word hello to my clipboard", {"copy_to_clipboard"}),
    ("scroll down", {"scroll"}),
    ("go sit on the left side", {"move_character"}),
    ("come here and dance", {"move_character"}),
    ("what time is it", {"current_time", None}),
    ("which shortcuts do I have", {"list_shortcuts"}),
    ("undo that", {"undo_last_action"}),
    ("click the Send button in this window", {"ui_snapshot"}),
    ("which tabs are open in my browser", {"browser_tabs"}),
    ("go to github.com", {"open_url"}),
    ("what are my coding agents doing", {"chirkut_status"}),
    ("is Claude done yet", {"chirkut_status"}),
    ("make yourself bigger", {"chirkut_setting"}),
    ("turn off the lyrics", {"chirkut_setting"}),
    ("turn on quiet mode", {"chirkut_setting"}),
    ("change your colour to pink", {"chirkut_setting"}),
    ("मौसम कैसा है आज", {"weather"}),
    ("kal mera calendar mein kya hai", {"calendar_events"}),
    ("YouTube kholo", {"open_url", "open_app"}),
    ("mujhe 6 baje yaad dilana ki dawai leni hai", {"create_reminder"}),
    ("pause for a second, what's on the calendar this week", {"calendar_events"}),
    ("add milk to my notes", {"create_note"}),
    ("how hot is it outside", {"weather"}),
    ("search for the invoice pdf", {"spotlight_search"}),
    ("read what's on this window", {"read_front_window", "read_screen_text", "ui_snapshot"}),
    ("launch Spotify", {"open_app"}),
    ("scroll up a little", {"scroll"}),
    ("go home", {"move_character"}),
    ("set a reminder for tomorrow morning to pay rent", {"create_reminder"}),
    ("any approvals waiting for me", {"chirkut_status"}),
    ("make the text bigger", {"chirkut_setting"}),
    ("stop reading answers aloud", {"chirkut_setting"}),
    ("Notes app kholo", {"open_app"}),
    ("aaj baarish hogi kya", {"weather"}),
    ("meri screen par kya hai", {"read_front_window", "front_app", "read_screen_text", "ui_snapshot"}),
    ("आज मेरी कोई मीटिंग है क्या", {"calendar_events"}),
    ("thoda neeche scroll karo", {"scroll"}),
    ("good morning", {None}),
    ("who wrote the Ramayana", {None}),
    ("what is 15 percent of 240", {None}),
    ("explain what an API is in one line", {None}),
    ("tum kaise ho", {None}),
    ("good night", {None}),
    ("what can you do for me", {None}),
    ("refresh this page", {"ui_press_keys", "ui_snapshot"}),
    ("hello, how are you", {None}),
    ("what is the capital of France", {None}),
    ("tell me a short joke", {None}),
    ("thank you", {None}),
]


# Small talk or a plain question answered with "I cannot" is a wrong answer.
import re
REFUSAL = re.compile(r"\b(cannot|can't|unable to|not able to|no tools?)\b", re.I)


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def picked_tools(cli, tools, prompts):
    """The few tools the app would offer for each prompt (chirkut-cli pick-tools)."""
    names = ",".join(tool["function"]["name"] for tool in tools)
    out = subprocess.run([cli, "pick-tools", names], input="\n".join(prompts) + "\n", capture_output=True, text=True).stdout
    by_name = {tool["function"]["name"]: tool for tool in tools}
    return [[by_name[name] for name in json.loads(line)] for line in out.splitlines()]


def ask(port, system, tools, prompt):
    body = {"model": "m", "stream": True, "max_tokens": 200, "temperature": 0,
            "messages": [{"role": "system", "content": system}, {"role": "user", "content": prompt}]}
    if tools:
        body["tools"] = tools
    request = urllib.request.Request(f"http://127.0.0.1:{port}/v1/chat/completions", json.dumps(body).encode(),
                                     {"Content-Type": "application/json", "Authorization": "Bearer test"})
    start, first, name, arguments, text, tokens = time.time(), None, None, "", "", 0
    with urllib.request.urlopen(request, timeout=120) as response:
        for line in response:
            line = line.decode().strip()
            if not line.startswith("data: ") or line == "data: [DONE]":
                continue
            delta = (json.loads(line[6:]).get("choices") or [{}])[0].get("delta", {})
            if first is None and (delta.get("content") or delta.get("tool_calls")):
                first = time.time() - start
            text += delta.get("content") or ""
            tokens += 1
            for call in delta.get("tool_calls") or []:
                function = call.get("function", {})
                if call.get("index", 0) == 0:
                    name = name or function.get("name")
                    arguments += function.get("arguments") or ""
    return name, arguments, text, first or time.time() - start, time.time() - start, tokens


def memory(pid):
    out = subprocess.run(["footprint", str(pid)], capture_output=True, text=True).stdout
    for line in out.splitlines():
        if "phys_footprint:" in line:
            return line.split("phys_footprint:")[1].strip()
    return "?"


def main():
    parts = json.load(open(sys.argv[1]))
    # --pick <chirkut-cli>: offer each order only the tools the app's picker chooses, as the app does for local models.
    cli = None
    if "--pick" in sys.argv:
        at = sys.argv.index("--pick")
        cli = sys.argv[at + 1]
        del sys.argv[at:at + 2]
    extra = []
    for option in ("--mmproj", "--lora"):
        if option in sys.argv:
            at = sys.argv.index(option)
            extra += sys.argv[at:at + 2]
            del sys.argv[at:at + 2]
    server, models = sys.argv[2], sys.argv[3:]
    parts.setdefault("plain", "You are Chirkut, a helpful assistant that lives in the Mac's notch. Answer concisely and directly.")
    offered = picked_tools(cli, parts["tools"], [prompt for prompt, _ in CASES]) if cli else [parts["tools"]] * len(CASES)
    if cli:
        missing = [prompt for (prompt, good), tools in zip(CASES, offered) if None not in good and not good & {t["function"]["name"] for t in tools}]
        print(f"picker: {sum(len(t) for t in offered) / len(offered):.1f} tools offered on average; right tool not offered for {len(missing)}: {missing}")
    names = {tool["function"]["name"] for tool in parts["tools"]}
    for model in models:
        port, began = free_port(), time.time()
        process = subprocess.Popen([server, "-m", model, "--host", "127.0.0.1", "--port", str(port), "--api-key", "test", "--no-webui",
                                    "-np", "1", "-c", "8192", "--log-disable", "--reasoning", "off", "--cache-ram", "1024"] + extra,
                                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                                   env={k: v for k, v in os.environ.items() if not k.startswith("LLAMA_")})
        try:
            while True:
                if process.poll() is not None:
                    raise RuntimeError("the engine cannot run this model")
                try:
                    urllib.request.urlopen(f"http://127.0.0.1:{port}/health", timeout=1)
                    break
                except Exception:
                    time.sleep(0.05)
            load = time.time() - began
            ask(port, parts["system"], parts["tools"], "hi")  # warm the prompt cache, as the app's second question would be
            right, firsts, speeds, wrong = 0, [], [], []
            for (prompt, good), tools in zip(CASES, offered):
                name, arguments, text, first, total, tokens = ask(port, parts["system"] if tools else parts["plain"], tools, prompt)
                valid = name is None or name in names
                if name is not None:
                    try:
                        json.loads(arguments or "{}")
                    except ValueError:
                        valid = False
                ok = valid and name in good and (name is not None or text.strip() != "") and not (name is None and REFUSAL.search(text))
                right += ok
                firsts.append(first)
                if total > first and tokens > 5:
                    speeds.append(tokens / (total - first))
                if not ok:
                    wrong.append(f"    {prompt!r} -> {name or 'no tool'} {arguments[:60] if name else text.strip()[:60]!r}")
            firsts.sort()
            print(f"\n{os.path.basename(model)}\n  right first step: {right}/{len(CASES)}\n  loads in {load:.2f} s, first word after {firsts[len(firsts) // 2]:.2f} s (median), "
                  f"{sum(speeds) / max(len(speeds), 1):.0f} tokens/s, memory {memory(process.pid)}")
            print("\n".join(wrong))
        except Exception as error:
            print(f"\n{os.path.basename(model)}\n  failed: {error}")
        finally:
            process.terminate()
            process.wait()


def apple(path):
    """Scores Apple's on-device model from the file the app writes (CHIRKUT_APPLE_BENCH)."""
    rows = [json.loads(line) for line in open(path) if line.startswith("{")]
    right, wrong, firsts = 0, [], []
    for (prompt, good), row in zip(CASES, rows):
        name = (row.get("call") or {}).get("name")
        ok = name in good and not row["text"].startswith("ERROR") and (name is not None or row["text"].strip() != "") and not (name is None and REFUSAL.search(row["text"]))
        right += ok
        firsts.append(row["total"])
        if not ok:
            wrong.append(f"    {prompt!r} -> {name or 'no tool'} {row['text'].strip()[:70]!r}")
    firsts.sort()
    print(f"\nApple Intelligence (with the picker)\n  right first step: {right}/{len(rows)}\n  whole answer after {firsts[len(firsts) // 2]:.2f} s (median)")
    print("\n".join(wrong))


if __name__ == "__main__":
    if len(sys.argv) > 1 and sys.argv[1] == "--prompts":
        print("\n".join(prompt for prompt, _ in CASES))
    elif len(sys.argv) > 2 and sys.argv[1] == "--apple":
        apple(sys.argv[2])
    else:
        main()
