# Tuning a local brain on Chirkut's tools

LoRA fine-tuning of an open-weight model so it calls Chirkut's tools well. The first target is Gemma 4 E4B (Apache-2.0),
which Chirkut already offers as a local brain.

## Steps

1. Write the real system prompt and tool list. Run a debug build with nothing else open, then quit it:

   ```
   swift build && CHIRKUT_DUMP_TOOLS=/tmp/tools.json .build/debug/Chirkut
   ```

2. Build the data (no hosted model involved; the requests are generated from templates):

   ```
   training/make_dataset.py /tmp/tools.json training/data
   ```

   `test.json` holds the spoken requests of `scripts/brain-test.py`. The script refuses to write any of them into training.

3. Train on Colab, in the browser or with the [Colab CLI](https://github.com/googlecolab/google-colab-cli):

   ```
   colab new -s tune --gpu L4
   for f in training/data/*; do colab upload -s tune $f /content/data/${f:t}; done
   colab exec -s tune --timeout 0 -f training/chirkut_tool_tuning.ipynb
   colab download -s tune /content/out ./tuned
   colab stop -s tune
   ```

   An L4 burns about 1.7 to 1.9 compute units an hour and an A100 40 GB about 5.4 (community measurements, 2026).
   Set `EVAL_ONLY = True` in the first cell to score the base model without training.
   Train on an L4 or A100. The T4 has no bfloat16, so Unsloth loads Gemma 4 in float32 there: fine for scoring, slow and
   tight for training. `colab upload` needs the folder to exist first:
   `echo 'import os; os.makedirs("/content/data", exist_ok=True)' | colab exec -s tune`, then upload file by file.

   Base score (free T4, 2026-12-15): stock Gemma 4 E4B, 57 of 63 right first steps with the tools the app offers per request
   (53 of 63 with every tool offered). Real misses: it asks instead of acting on "click the Send button" and "refresh this
   page", and pauses the music on "pause for a second, what is on the calendar".  This is the bar a tuned model must beat.

4. Judge it on the Mac. Run `scripts/brain-test.py` with the tuned GGUF next to the stock one, then run the task suite
   (`CHIRKUT_TASK_SUITE`, see `Sources/Chirkut/TaskSuiteRunner.swift`). It is worth keeping only if it beats the stock model
   on both and gets no worse at answering without tools.

`training/data` and the outputs are not committed.
