"""Chirkut's helper for the Mithi voices (Oomni, Apache-2.0). Runs in its own Python, as its own process.

Reads one JSON request per line from stdin: {"id", "text", "lang", "voice"}.
Answers on stdout: one JSON line {"id", "bytes", "error"?}, then that many bytes of 24 kHz mono float32.
Ends when stdin closes, so it never outlives Chirkut.
"""
import json
import os
import sys

# Libraries print; keep the real stdout for answers only.
out = os.fdopen(os.dup(1), "wb")
os.dup2(2, 1)

model = sys.argv[1]
sys.path.insert(0, model)
os.chdir(model)

import numpy as np  # noqa: E402
import torch  # noqa: E402

torch.set_num_threads(4)
from run import Mithi  # noqa: E402


def answer(id, sound=b"", error=None):
    header = {"id": id, "bytes": len(sound)}
    if error:
        header["error"] = error
    out.write(json.dumps(header).encode() + b"\n" + sound)
    out.flush()


tts = Mithi(device="cpu")
# The first sentence in each language is slow; get it over with.
for lang, text in (("en", "Hello there."), ("hi", "नमस्ते।")):
    tts.synthesize(text, lang=lang, voice="anirban")
answer("ready")

for line in sys.stdin:
    request = json.loads(line)
    try:
        sound = tts.synthesize(request["text"], lang=request["lang"], voice=request["voice"])
        answer(request["id"], np.asarray(sound, dtype="<f4").tobytes())
    except Exception as problem:  # a sentence it cannot read must not end the helper
        answer(request["id"], error=str(problem)[:200])
