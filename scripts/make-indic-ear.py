#!/usr/bin/env python3
"""Makes the second ear's Hindi recogniser: AI4Bharat IndicConformer 600M (multilingual, MIT) as a
sherpa-onnx NeMo CTC model, run by the sherpa-onnx and ONNX Runtime the app already ships.

The model is gated on Hugging Face (accept its terms, then `hf auth login`), so each user downloads
it under their own account and this script converts it on their Mac; Chirkut never redistributes it.

Upstream ships it for a Python pipeline: a TorchScript mel front end, an ONNX encoder whose weights
sit in ~400 side files, and an ONNX CTC head over 22 languages (5,633 tokens). sherpa-onnx reads one
ONNX file into memory (under 2 GB, no side files), wants log-probs over one language's tokens, a
tokens.txt with <blk>, and metadata. So this:

  1. splices the CTC head into the encoder graph,
  2. keeps one language's tokens (257 for Hindi; the last is the blank) and adds a log-softmax,
  3. quantizes MatMul weights to INT8 (2.4 GB of weights to a 0.9 GB file),
  4. writes the metadata sherpa-onnx reads, and tokens.txt.

The mel front end is sherpa-onnx's NeMo path (Hann window, Slaney mel, 0.97 pre-emphasis, per-feature
normalisation), the same settings as upstream's preprocessor. Measured 2026-12-14 on 25 FLEURS Hindi
clips: 10.7% of words wrong through sherpa-onnx, 10.8% through upstream's own pipeline.

Needs: python3 with onnx, onnxruntime, numpy, huggingface_hub (pip install onnx onnxruntime numpy
huggingface_hub). Peak memory about 4.5 GB.

Usage: scripts/make-indic-ear.py [snapshot dir] [--lang hi] [--out DIR]
  Without a snapshot dir it downloads ai4bharat/indic-conformer-600m-multilingual (about 2.5 GB).
  The default output is where the app looks: ~/Library/Application Support/Chirkut/Ear/indic-conformer-hi
"""
import argparse, json, os, shutil, sys, tempfile

import numpy as np
import onnx
from onnx import TensorProto, helper, numpy_helper
from onnxruntime.quantization import QuantType, quantize_dynamic

REPO = "ai4bharat/indic-conformer-600m-multilingual"
EAR = os.path.expanduser("~/Library/Application Support/Chirkut/Ear")

parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
parser.add_argument("snapshot", nargs="?", help=f"a downloaded snapshot of {REPO}")
parser.add_argument("--lang", default="hi", help="one of the model's 22 language codes (default hi)")
parser.add_argument("--out", help="output folder (default: the app's Ear folder)")
args = parser.parse_args()
out_dir = args.out or os.path.join(EAR, f"indic-conformer-{args.lang}")
if args.out is None and args.lang != "hi":
    print("note: the app looks only for indic-conformer-hi for now", file=sys.stderr)

snapshot = args.snapshot
if snapshot is None:
    from huggingface_hub import snapshot_download
    snapshot = snapshot_download(REPO)   # gated: needs the terms accepted and `hf auth login`

os.makedirs(out_dir, exist_ok=True)
# onnx refuses external weight files reached through symlinks, and a Hugging Face cache snapshot is
# all symlinks, so work from a resolved copy of the assets.
work = tempfile.mkdtemp(dir=out_dir, prefix=".work-")
try:
    assets = os.path.join(work, "assets")
    shutil.copytree(os.path.join(snapshot, "assets"), assets, symlinks=False)

    masks = json.load(open(os.path.join(assets, "language_masks.json")))
    if args.lang not in masks:
        sys.exit(f"unknown language {args.lang!r}; the model has: {', '.join(sorted(masks))}")
    vocab = json.load(open(os.path.join(assets, "vocab.json")))[args.lang]
    keep = np.flatnonzero(np.array(masks[args.lang], dtype=bool)).astype(np.int64)
    assert len(keep) == len(vocab), (len(keep), len(vocab))
    blank = len(vocab) - 1          # upstream's BLANK_ID: the last kept token

    # Structure only: the encoder's weights stay in their side files (protobuf cannot hold a message
    # over 2 GB). The merged graph is saved beside them so the references resolve.
    enc = onnx.load(os.path.join(assets, "encoder.onnx"), load_external_data=False)
    ctc = onnx.compose.add_prefix(onnx.load(os.path.join(assets, "ctc_decoder.onnx")), "ctc_")
    assert [i.name for i in enc.graph.input] == ["audio_signal", "length"], [i.name for i in enc.graph.input]
    assert [i.name for i in ctc.graph.input] == ["ctc_encoder_output"], [i.name for i in ctc.graph.input]
    # By hand: onnx.compose.merge_models runs the checker, which cannot follow the side files here.
    for node in ctc.graph.node:
        node.input[:] = ["outputs" if x == "ctc_encoder_output" else x for x in node.input]
    g = enc.graph
    g.initializer.extend(ctc.graph.initializer)
    g.node.extend(ctc.graph.node)
    default_opset = {o.version for o in enc.opset_import if o.domain in ("", "ai.onnx")}
    for o in ctc.opset_import:
        if o.domain in ("", "ai.onnx"):
            assert o.version in default_opset, ("opset mismatch", o.version, default_opset)
    g.initializer.append(numpy_helper.from_array(keep, name="lang_token_ids"))
    g.node.extend([
        helper.make_node("Gather", ["ctc_logprobs", "lang_token_ids"], ["lang_logits"], axis=2),
        helper.make_node("LogSoftmax", ["lang_logits"], ["logprobs"], axis=-1),
    ])
    # sherpa-onnx reads output 0 as log-probs and feeds features (N, 80, T) then lengths.
    del g.output[:]
    g.output.extend([helper.make_tensor_value_info("logprobs", TensorProto.FLOAT, None),
                     helper.make_tensor_value_info("encoded_lengths", TensorProto.INT64, None)])
    merged = os.path.join(assets, "merged.fp32.onnx")
    onnx.save(enc, merged)
    del enc

    model_path = os.path.join(out_dir, "model.int8.onnx")
    quantize_dynamic(merged, model_path, weight_type=QuantType.QInt8, op_types_to_quantize=["MatMul"],
                     use_external_data_format=False)
    m = onnx.load(model_path)
    meta = {"vocab_size": str(len(vocab)), "subsampling_factor": "8", "normalize_type": "per_feature",
            "model_type": "EncDecCTCModelBPE", "language": args.lang,
            "source": f"{REPO} (MIT), CTC head, INT8 MatMul, by Chirkut scripts/make-indic-ear.py"}
    del m.metadata_props[:]
    for k, v in meta.items():
        m.metadata_props.append(onnx.StringStringEntryProto(key=k, value=v))
    onnx.save(m, model_path)
    with open(os.path.join(out_dir, "tokens.txt"), "w") as f:
        for i, t in enumerate(vocab):
            f.write(f"{'<blk>' if i == blank else t} {i}\n")
finally:
    shutil.rmtree(work, ignore_errors=True)
print(f"{model_path}: {os.path.getsize(model_path) / 1e6:.0f} MB, {len(vocab)} tokens, blank {blank}")
