"""Export a fixed-shape seed-001 probe for iOS 17+ using the pinned D2 tokenizer."""
import json
import sys
import os

import coremltools as ct
import numpy as np
import torch
from laya.common import collate_items

from predict import HERE, load_model, probe_states, verified_config


class ChoiceScores(torch.nn.Module):
    def __init__(self, model, batch):
        super().__init__()
        self.model = model
        for key in ("attention_mask", "marker_pos", "marker_mask", "qtype"):
            self.register_buffer(key, batch[key])

    def forward(self, ids):
        logits, _ = self.model(ids, self.attention_mask, self.marker_pos, self.marker_mask, self.qtype)
        return logits.softmax(-1)


def main():
    model_dir = HERE / "models/multilingual"
    manifest, exp = verified_config(model_dir)
    agent, question, _, _ = load_model(model_dir, manifest, exp)
    row = json.loads((HERE.parent / exp["dataset"]["path"]).read_text().splitlines()[0])
    assert row["sample_id"] == "seed-001"
    _, state = next(probe_states(row["input"], exp, None))
    items = agent._encode_state(state, ["route"], {"route": agent._to_internal(question)})
    batch = collate_items([items], agent.tok.pad_token_id)
    ids = batch["input_ids"].int()
    reference = agent.system_one(state, {"route": question})["answers"]["route"]["probabilities"]
    print(json.dumps({"tokens": ids.numel(), "reference": reference}), flush=True)
    torch.backends.mha.set_fastpath_enabled(False)
    with torch.no_grad():
        wrapper = ChoiceScores(agent.model, batch).eval()
        scores = wrapper(ids).numpy()[0]
        np.testing.assert_allclose(scores, list(reference.values()), atol=0.0001)
        traced = torch.jit.freeze(torch.jit.trace(wrapper, ids, check_trace=False))
    traced.save(str(HERE / "models/seed001.pt"))
    (HERE / "models" / "seed001-ids.json").write_text(json.dumps(ids.tolist()[0]))
    os.environ["PYTHONPATH"] = str(HERE / "models/converter-deps")
    os.execv(sys.executable, [sys.executable, __file__, "--convert", str(ids.numel())])


def convert(token_count):
    traced = torch.jit.load(str(HERE / "models/seed001.pt"))
    model = ct.convert(traced, inputs=[ct.TensorType(name="ids", shape=(1, token_count), dtype=np.int32)],
                       outputs=[ct.TensorType(name="scores")], minimum_deployment_target=ct.target.iOS17,
                       compute_units=ct.ComputeUnit.CPU_ONLY, skip_model_load=True)
    output = HERE / "models/LayaSeed001.mlpackage"
    model.save(str(output))
    print(output)


if __name__ == "__main__":
    if sys.argv[1:2] == ["--convert"]:
        convert(int(sys.argv[2]))
    else:
        main()
