"""Write local synthetic parity fixtures for the simulator checker."""
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from predict import HERE, load_model, probe_states, verified_config

directory = HERE / "models/multilingual"
manifest, experiment = verified_config(directory)
agent, question, _, _ = load_model(directory, manifest, experiment)
dataset = HERE.parent / experiment["dataset"]["path"]
samples = [json.loads(line) for line in dataset.read_text().splitlines()]
texts = [row["input"] for row in samples if row["cloud_eval_allowed"]]
texts += ["明早由阿宁寄样品。", "原定周五发布，改为下周一。", "Cancel  QA 🚀 <eos> /beta",
          'e\u0301 和 é\n\t引号" / <mask>', "  <start_of_turn>后续", "任务▁▁测试"]
rows = []
for text in texts:
    _, state = next(probe_states(text, experiment, None))
    ids = agent._encode_state(state, ["route"], {"route": agent._to_internal(question)})[0]["ids"]
    scores = None
    if len(ids) <= 256:
        scores = list(agent.system_one(state, {"route": question})["answers"]["route"]["probabilities"].values())
    rows.append(dict(text=text, ids=ids, scores=scores))
(HERE / "models/simulator-reference.json").write_text(json.dumps(rows))
