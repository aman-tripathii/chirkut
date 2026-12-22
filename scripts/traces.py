#!/usr/bin/env python3
"""Training rows from confirmed jobs (slice 8.2): check them, and export them for fine-tuning.

Rows come from TraceRecorder: <folder>/confirmed/<job>.jsonl, one row per step ({"messages", "tools", "job", "step",
optional "teacher"}), with <job>.source saying who confirmed the job. Standard library only.

  scripts/traces.py check <folder> [--bench <run>.md.jsonl ...]
      Every row is well formed, carries no picture, and ends in the model's tool call; every job has a source.
      With --bench, every kept job must be a run the bench's checker passed (no row from a failed run).
      Prints confirmed jobs, steps and distinct goals against the slice's target (1,000 steps, 25 jobs).
      Exits 1 on any problem.

  scripts/traces.py export <folder> [<folder> ...] --out <dir> [--holdout 0.2] [--valid 0.1]
      Writes <dir>/train.jsonl and <dir>/valid.jsonl ({"messages", "tools"}, the chat-with-tools format mlx-lm
      reads) and <dir>/holdout-goals.txt. Rows are split by job, never one job's steps across files. Goals are held
      out whole, chosen by a hash of the goal text so the choice is the same every time: slice 8.3 tests on them,
      and no row of theirs is in either file. Identical rows are kept once.
"""
import hashlib, json, os, sys

TARGET_STEPS, TARGET_JOBS = 1000, 25


def jobs(folder):
    """(job id, rows, source) for every confirmed job in the folder."""
    confirmed = os.path.join(folder, "confirmed")
    if not os.path.isdir(confirmed):
        return
    for name in sorted(os.listdir(confirmed)):
        if not name.endswith(".jsonl"):
            continue
        job = name[:-6]
        path = os.path.join(confirmed, name)
        with open(path, encoding="utf-8") as f:
            rows = [line for line in f.read().splitlines() if line.strip()]
        source_path = os.path.join(confirmed, job + ".source")
        source = open(source_path, encoding="utf-8").read().strip() if os.path.exists(source_path) else None
        yield job, rows, source


def goal(row):
    """The job's goal: the first user message of its first step, first line."""
    for message in row.get("messages", []):
        if message.get("role") == "user":
            content = message.get("content")
            text = content if isinstance(content, str) else json.dumps(content)
            return text.strip().splitlines()[0][:200] if text.strip() else ""
    return ""


def problems_in(job, raw_rows, source):
    out = []
    if source is None:
        out.append(f"{job}: no .source file (who confirmed it is unknown)")
    if not raw_rows:
        out.append(f"{job}: no rows")
    for index, raw in enumerate(raw_rows):
        where = f"{job} row {index + 1}"
        if "image_url" in raw or "data:image" in raw or '"base64"' in raw:
            out.append(f"{where}: carries a picture")
        try:
            row = json.loads(raw)
        except json.JSONDecodeError as error:
            out.append(f"{where}: not JSON ({error})")
            continue
        messages, tools = row.get("messages"), row.get("tools")
        if not isinstance(messages, list) or len(messages) < 3:
            out.append(f"{where}: too few messages")
            continue
        if messages[0].get("role") != "system":
            out.append(f"{where}: does not start with the system prompt")
        last = messages[-1]
        calls = last.get("tool_calls") if last.get("role") == "assistant" else None
        if not calls:
            out.append(f"{where}: does not end in the model's tool call")
        else:
            for call in calls:
                function = call.get("function", {})
                try:
                    json.loads(function.get("arguments") or "{}")
                except json.JSONDecodeError:
                    out.append(f"{where}: tool call arguments are not JSON")
                names = {t.get("function", {}).get("name") for t in (tools or [])}
                if function.get("name") not in names:
                    out.append(f"{where}: calls {function.get('name')}, which was not offered")
        if row.get("job") not in (None, job):
            out.append(f"{where}: belongs to job {row.get('job')}")
    return out


def check(argv):
    folder, benches = argv[0], []
    if "--bench" in argv:
        benches = argv[argv.index("--bench") + 1:]
    passed, failed = set(), set()
    for bench in benches:
        with open(bench, encoding="utf-8") as f:
            for line in f:
                if not line.strip():
                    continue
                run = json.loads(line)
                if run.get("job"):
                    (failed if run.get("failed") else passed).add(run["job"])
    problems, steps, goals, count, teacher = [], 0, set(), 0, 0
    for job, raw_rows, source in jobs(folder):
        count += 1
        steps += len(raw_rows)
        problems += problems_in(job, raw_rows, source)
        rows = [json.loads(r) for r in raw_rows if r.strip().startswith("{")]
        teacher += sum(1 for r in rows if r.get("teacher"))
        if rows:
            goals.add(goal(rows[0]))
        if benches:
            if job in failed:
                problems.append(f"{job}: kept, but its bench run failed")
            elif job not in passed:
                problems.append(f"{job}: kept, but no bench run names it")
    pending = os.path.join(folder, "pending")
    waiting = len([n for n in os.listdir(pending) if n.endswith(".jsonl")]) if os.path.isdir(pending) else 0
    print(f"confirmed jobs: {count} (target {TARGET_JOBS}), steps: {steps} (target {TARGET_STEPS}), distinct goals: {len(goals)}")
    print(f"steps answered by a stronger model: {teacher}; jobs still pending: {waiting}")
    for problem in problems:
        print("PROBLEM:", problem)
    print("ok" if not problems else f"{len(problems)} problems")
    return 1 if problems else 0


def bucket(text, salt):
    return int(hashlib.sha256((salt + text).encode("utf-8")).hexdigest()[:8], 16) / 0xFFFFFFFF


def export(argv):
    if "--out" not in argv:
        sys.exit("export needs --out <dir>")
    out = argv[argv.index("--out") + 1]
    holdout = float(argv[argv.index("--holdout") + 1]) if "--holdout" in argv else 0.2
    valid = float(argv[argv.index("--valid") + 1]) if "--valid" in argv else 0.1
    folders = [a for i, a in enumerate(argv) if not a.startswith("--") and (i == 0 or not argv[i - 1].startswith("--"))]
    os.makedirs(out, exist_ok=True)
    train_rows, valid_rows, held, seen = [], [], set(), set()
    for folder in folders:
        for job, raw_rows, _ in jobs(folder):
            rows = [json.loads(r) for r in raw_rows]
            if not rows:
                continue
            g = goal(rows[0])
            if bucket(g, "holdout:") < holdout:
                held.add(g)
                continue
            target = valid_rows if bucket(job, "valid:") < valid else train_rows
            for row in rows:
                clean = {"messages": row["messages"], "tools": row["tools"]}
                key = json.dumps(clean, sort_keys=True, ensure_ascii=False)
                if key in seen:
                    continue
                seen.add(key)
                target.append(key)
    for name, rows in (("train.jsonl", train_rows), ("valid.jsonl", valid_rows)):
        with open(os.path.join(out, name), "w", encoding="utf-8") as f:
            f.write("".join(r + "\n" for r in rows))
    with open(os.path.join(out, "holdout-goals.txt"), "w", encoding="utf-8") as f:
        f.write("".join(g + "\n" for g in sorted(held)))
    print(f"train: {len(train_rows)} rows, valid: {len(valid_rows)} rows, held-out goals: {len(held)}")
    return 0


if __name__ == "__main__":
    if len(sys.argv) < 3 or sys.argv[1] not in ("check", "export"):
        print(__doc__)
        sys.exit(2)
    sys.exit((check if sys.argv[1] == "check" else export)(sys.argv[2:]))
