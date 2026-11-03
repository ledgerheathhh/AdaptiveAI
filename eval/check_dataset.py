#!/usr/bin/env python3
"""Offline contract/dataset check. No API calls, dependencies or semantic quality claims."""
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def verify(output, text):
    if type(output) is not dict or set(output) != {"items", "needs_review"}:
        raise ValueError("output fields")
    if type(output["needs_review"]) is not bool or type(output["items"]) is not list:
        raise ValueError("output types")
    if len(output["items"]) > 100:
        raise ValueError("item limit")
    for item in output["items"]:
        if type(item) is not dict or set(item) != {"action", "owner", "due_text", "evidence"}:
            raise ValueError("item fields")
        for name in ("action", "evidence"):
            if type(item[name]) is not str or not item[name].strip():
                raise ValueError("nonempty string")
        if item["evidence"] not in text:
            raise ValueError("evidence grounding")
        for name in ("owner", "due_text"):
            field = item[name]
            if field is not None and (type(field) is not str or not field.strip() or field not in item["evidence"]):
                raise ValueError("field grounding")


def main():
    cases = json.loads((ROOT / "contracts/extraction-cases.json").read_text())
    for case in cases:
        try:
            verify(case["output"], case["input"])
            valid = True
        except ValueError:
            valid = False
        assert valid == case["valid"], case["id"]
    rows = [json.loads(line) for line in (ROOT / "eval/datasets/seed-20.jsonl").read_text().splitlines() if line]
    assert len(rows) == 20
    assert len({row["sample_id"] for row in rows}) == len(rows)
    groups = {}
    for row in rows:
        assert row["source"] == "synthetic" and row["annotation_status"] == "single_pass_draft"
        assert type(row["cloud_eval_allowed"]) is bool
        assert row["split"] in {"development", "holdout_draft"}
        assert groups.setdefault(row["group_id"], row["split"]) == row["split"], "group leakage"
        verify(row["gold"], row["input"])
    print(f"PASS: {len(cases)} shared contract cases; {len(rows)} synthetic drafts; no group leakage.")
    print("No real model run or semantic annotation review has been performed.")


if __name__ == "__main__":
    main()
