"""One request from the Mac CLI via private stdin/stdout pipes."""
import json
import sys
from pathlib import Path
from time import perf_counter

# Python isolated mode omits the script directory. Import only the adjacent probe.
sys.path.insert(0, str(Path(__file__).resolve().parent))
from predict import HERE, emit, load_model, predict_state, verified_config


def main():
    request = json.load(sys.stdin)
    start = perf_counter()
    model_dir = HERE / "models/multilingual"
    manifest, experiment = verified_config(model_dir)
    agent, question, header_tokens, limit = load_model(model_dir, manifest, experiment)
    state = dict.fromkeys(experiment["features"]["input_fields"])
    state.update(task_type=experiment["task_type"], input_text=request["text"],
                 task_contract_version=experiment["task_contract_version"],
                 feasible_candidates=["local", "cloud"], quality_profile=experiment["quality_profile"],
                 remaining_deadline_ms=max(0, request["remainingMS"] - int((perf_counter() - start) * 1000)))
    if not state["remaining_deadline_ms"]:
        raise TimeoutError("Request deadline reached")
    serialized = json.dumps(state, ensure_ascii=False, separators=(",", ":")).replace("<", "\\u003c")
    result = predict_state(agent, serialized, question, header_tokens, limit)
    emit({"requestID": request["requestID"], "artifactID": manifest["artifact_id"],
          "status": result["status"], "location": result.get("decision"), "score": result.get("raw_score")})


if __name__ == "__main__":
    main()
