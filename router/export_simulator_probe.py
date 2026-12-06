"""Build the simulator's padded 256-token probe and its pinned tokenizer tables."""
import json
from pathlib import Path
import struct
import os
import sys

import torch
from laya.common import collate_items
from predict import HERE, load_model, probe_states, verified_config

OUT = HERE / "models/SimulatorRouter"
CAPACITY = 256


class Scores(torch.nn.Module):
    def __init__(self, agent, batch):
        super().__init__()
        self.model = agent.model
        for key in ("marker_pos", "marker_mask", "qtype"):
            self.register_buffer(key, batch[key])

    def forward(self, ids, mask):
        logits, _ = self.model(ids, mask, self.marker_pos, self.marker_mask, self.qtype)
        return logits.softmax(-1)


def prepare():
    OUT.mkdir(exist_ok=True)
    directory = HERE / "models/multilingual"
    manifest, exp = verified_config(directory)
    agent, question, _, _ = load_model(directory, manifest, exp)
    sentinel = "PLACEHOLDER"
    _, state = next(probe_states(sentinel, exp, None))
    prefix, suffix = state.split(sentinel)
    internal = {"route": agent._to_internal(question)}
    item = agent._encode_state("", ["route"], internal)[0]
    header, end = item["ids"][:-1], item["ids"][-1]
    tokenizer = json.loads((directory / "tokenizer/tokenizer.json").read_text())
    vocab = tokenizer["model"]["vocab"]
    scalar_ids = {str(ord(k)): v for k, v in vocab.items() if len(k) == 1}
    config = dict(header=header, end=end, pad=agent.tok.pad_token_id, prefix=prefix, suffix=suffix,
                  capacity=CAPACITY, scalars=scalar_ids, bytes=[vocab.get(f"<0x{i:02X}>", agent.tok.unk_token_id) for i in range(256)],
                  stripLeft=[t["content"] for t in tokenizer["added_tokens"] if t["lstrip"]], added={t["content"]: t["id"] for t in tokenizer["added_tokens"]})
    (OUT / "framing.json").write_text(json.dumps(config, ensure_ascii=False))
    with (OUT / "merges.bin").open("wb") as f:
        for a, b in tokenizer["model"]["merges"]:
            f.write(struct.pack("<III", vocab[a], vocab[b], vocab[a+b]))
    batch = collate_items([[item]], agent.tok.pad_token_id)
    ids = torch.ones(1, CAPACITY, dtype=torch.int32)
    mask = torch.ones_like(ids)
    mask[:, 190:] = 0
    torch.backends.mha.set_fastpath_enabled(False)
    with torch.no_grad():
        traced = torch.jit.freeze(torch.jit.trace(Scores(agent, batch).eval(), (ids, mask), check_trace=False))
    traced.save(str(OUT.parent / "simulator.pt"))
    os.environ["PYTHONPATH"] = str(OUT.parent / "converter-deps")
    os.execv(sys.executable, [sys.executable, __file__, "--convert"])


if __name__ == "__main__":
    if "--convert" in sys.argv:
        import coremltools as ct
        import numpy as np
        model = ct.convert(torch.jit.load(str(OUT.parent / "simulator.pt")),
                           inputs=[ct.TensorType(name=n, shape=(1, CAPACITY), dtype=np.int32) for n in ("ids", "mask")],
                           outputs=[ct.TensorType(name="scores")], minimum_deployment_target=ct.target.iOS17,
                           skip_model_load=True)
        model.save(str(OUT / "Router.mlpackage"))
    else:
        prepare()
