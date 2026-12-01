"""Offline, serial Laya CPU reference probe over the frozen synthetic dataset."""
import argparse
import hashlib
from importlib.metadata import version
import json
import math
import os
from pathlib import Path
import platform
import sys
from time import perf_counter

HERE = Path(__file__).resolve().parent


def verify_file(path, expected_hash):
    with path.open("rb") as stream:
        actual = hashlib.file_digest(stream, "sha256").hexdigest()
    if actual != expected_hash:
        raise ValueError(f"SHA-256 mismatch: {path.name}")


def emit(record):
    print(json.dumps(record, ensure_ascii=False, allow_nan=False), flush=True)


def milliseconds(start):
    return round((perf_counter() - start) * 1000, 3)


def probe_states(text, experiment, profile_probe):
    # The inference boundary accepts meeting text, never the annotated dataset row.
    state = dict.fromkeys(experiment["features"]["input_fields"])
    state.update(task_type=experiment["task_type"], input_text=text,
                 task_contract_version=experiment["task_contract_version"],
                 feasible_candidates=experiment["zero_shot_question"]["choices"],
                 quality_profile=experiment["quality_profile"])
    if profile_probe is None:
        yield {}, json.dumps(state, ensure_ascii=False, separators=(",", ":"))
        return

    device = profile_probe["device_snapshot"]
    for key in ("device_profile_id", "local_model_warm", "network_class",
                "thermal_class", "remaining_deadline_ms"):
        state[key] = device[key]
    # Resolve the profile ID outside model input so its name cannot cue the decision.
    del state["local_profile_id"]
    for profile_id, profile in profile_probe["local_profiles"].items():
        state["local_capabilities"] = {"applies_later_corrections": profile["applies_later_corrections"]}
        serialized = json.dumps(state, ensure_ascii=False, separators=(",", ":"))
        # The SDK strips literal mask tokens. Preserve them inside JSON strings.
        yield {"local_profile_id": profile_id}, serialized.replace("<", "\\u003c")


def predict_state(agent, state_text, question, header_tokens, limit):
    state_ids = agent.tok(state_text.replace(agent.tok.mask_token, " "), add_special_tokens=False)["input_ids"]
    length = header_tokens + len(state_ids)
    if length > limit:
        return {"input_tokens": length, "status": "input_too_long", "max_input_tokens": limit}
    raw = agent.system_one(state_text, {"route": question})
    answer = raw["answers"]["route"]
    choice = answer["choice"]
    scores = answer["probabilities"]
    choices = question["criteria"]
    if (raw["usage"]["input_tokens"] != length or choice not in choices or set(scores) != set(choices)
            or not all(math.isfinite(s) and 0 <= s <= 1 for s in scores.values())):
        raise ValueError("Unexpected token count, choice or scores")
    return dict(input_tokens=length, status="predicted", decision=choice, raw_score=scores[choice],
                calibrated_local_pass_probability=None, raw=raw)


def verified_config(model_dir):
    manifest = json.loads((HERE / "router-manifest.json").read_text())
    experiment_path = HERE / "configs/experiment.v1.json"
    verify_file(experiment_path, manifest["experiment_sha256"])
    experiment = json.loads(experiment_path.read_text())
    lock = HERE / "requirements-macos-arm64.lock"
    verify_file(lock, manifest["requirements_sha256"])
    if platform.python_version() != manifest["python_version"]:
        raise ValueError(f"Reference probe requires Python {manifest['python_version']}")
    for pin in lock.read_text().splitlines():
        name, expected = pin.split("==")
        if version(name) != expected:
            raise ValueError(f"Dependency mismatch: expected {pin}")
    for name, digest in manifest["checkpoint_files_sha256"].items():
        verify_file(model_dir / name, digest)
    return manifest, experiment


def load_model(model_dir, manifest, experiment):
    # Configure local-only loading before importing the Hub or Transformers.
    os.environ.update(HF_HUB_OFFLINE="1", TRANSFORMERS_OFFLINE="1",
                      HF_HUB_DISABLE_TELEMETRY="1", LAYA_CPU_AMP="off")
    import torch
    from laya import Agent

    torch.set_num_threads(manifest["cpu_threads"])
    agent = Agent(str(model_dir.resolve()), device="cpu")
    if agent.device.type != "cpu" or agent.amp_enabled or any(
        p.device.type != "cpu" or p.dtype != torch.float32 for p in agent.model.parameters()
    ):
        raise ValueError("Expected a CPU float32 model")
    limit = experiment["router_candidate"]["max_input_tokens"]
    if agent.cfg["max_len"] != limit:
        raise ValueError("Checkpoint sequence limit differs from the experiment")
    spec = experiment["zero_shot_question"]
    choices = spec["choices"]
    question = {"type": "choice", "instructions": spec["text"], "criteria": dict.fromkeys(choices)}
    # Replay the pinned SDK's actual framing with an empty state, including special tokens.
    internal = {"route": agent._to_internal(question)}
    header = agent._encode_state("", ["route"], internal)[0]["ids"]
    full_header = agent._encode_state("", ["route"], internal, max_len=100000, head_max_len=100000)[0]["ids"]
    if header != full_header:
        raise ValueError("Question exceeds checkpoint head budget")
    return agent, question, len(header), limit


def run(model_dir, sample_id, use_profiles=False):
    start = perf_counter()
    manifest, experiment = verified_config(model_dir)
    profile_probe = None
    probe_metadata = {}
    if use_profiles:
        config_path = HERE / "configs/profile-probe.v1.json"
        verify_file(config_path, manifest["profile_probe_sha256"])
        profile_probe = json.loads(config_path.read_text())
        spec = experiment["zero_shot_question"]
        if profile_probe["question_version"] != spec["version"] or spec["choices"] != ["local", "cloud"]:
            raise ValueError("Profile probe requires the frozen question and local/cloud order")
        probe_metadata = {"probe_id": profile_probe["probe_id"], "probe_sha256": manifest["profile_probe_sha256"],
                          "state_serialization": profile_probe["serialization_version"], "question_version": spec["version"]}
    dataset = experiment["dataset"]
    data_path = HERE.parent / dataset["path"]
    verify_file(data_path, dataset["sha256"])
    rows = [json.loads(line) for line in data_path.read_text().splitlines()]
    if sample_id:
        rows = [row for row in rows if row["sample_id"] == sample_id]
        if not rows:
            raise ValueError(f"Unknown sample: {sample_id}")
    verification_ms = milliseconds(start)

    start = perf_counter()
    agent, question, header_tokens, limit = load_model(model_dir, manifest, experiment)
    emit({"event": "prepared", "artifact_id": manifest["artifact_id"],
          "experiment_sha256": manifest["experiment_sha256"], "dataset_sha256": dataset["sha256"],
          "verification_ms": verification_ms, "prepare_ms": milliseconds(start), **probe_metadata})

    failures = 0
    for row in rows:
        record = {"event": "sample", "sample_id": row["sample_id"]}
        if row[dataset["cloud_permission_field"]] is not True:
            emit({**record, "status": "policy_only", "reason": "privacy_local_only"})
            continue
        for metadata, state_text in probe_states(row["input"], experiment, profile_probe):
            start = perf_counter()
            try:
                result = predict_state(agent, state_text, question, header_tokens, limit)
            except Exception as exc:
                result = dict(status="inference_error", error_type=type(exc).__name__, detail=str(exc))
                failures += 1
            emit({**record, **metadata, **result, "duration_ms": milliseconds(start)})
    return int(failures > 0)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--model-dir", type=Path, default=HERE / "models/multilingual")
    parser.add_argument("--sample-id", help="Run one frozen sample, e.g. seed-001")
    parser.add_argument("--profile-probe", action="store_true", help="Run D3 controlled capability profiles")
    args = parser.parse_args()
    try:
        sys.exit(run(args.model_dir, args.sample_id, args.profile_probe))
    except Exception as exc:
        sys.exit(f"Probe setup failed: {exc}")
