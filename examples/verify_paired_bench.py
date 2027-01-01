"""Verify generated-benchmark manifest, measurements and legacy projection.
Usage: python examples/verify_paired_bench.py NEW_RUN_DIR
Only reads local benchmark artifacts; no model training or application.
"""
import json
from pathlib import Path
import statistics
import sys

root = Path(sys.argv[1])
manifest = json.loads((root / "manifest.json").read_text())
rows = [json.loads(line) for line in (root / "bench-audit.jsonl").read_text().splitlines()]
labels = (root / "bench-labels.log").read_text().splitlines()
actions = ["evLinhaALinha", "evBufferComReserva"]
assert manifest["actions"] == actions and manifest["rounds"] == 9
assert manifest["reference"] == "evBufferInteiro"
assert len(rows) == manifest["fixtures"] * 2
projected = []
counts = {a: {"good": 0, "bad": 0, "uncertain": 0} for a in actions}
last_ts = -1
for i in range(manifest["fixtures"]):
    pair = rows[2*i:2*i+2]
    assert [r["action"] for r in pair] == actions
    assert pair[0]["fixture"] == pair[1]["fixture"] == i
    assert pair[0]["inputs"] == pair[1]["inputs"]
    assert pair[0]["reference_ns"] == pair[1]["reference_ns"]
    assert pair[0]["ts"] == pair[1]["ts"] > last_ts
    last_ts = pair[0]["ts"]
    for r in pair:
        assert r["schema"] == 1 and r["oracle_pass"]
        assert r["seed"] == manifest["seed"]
        assert r["reference"] == manifest["reference"]
        assert len(r["inputs"]) == 5 and all(0<=x<=1 for x in r["inputs"])
        assert len(r["ratios"]) == len(r["action_ns"]) == len(r["reference_ns"]) == 9
        assert all(a>0 and b>0 for a,b in zip(r["action_ns"],r["reference_ns"]))
        ratios = [a/b for a,b in zip(r["action_ns"],r["reference_ns"])]
        assert all(abs(a-b)<1e-12*max(1,a) for a,b in zip(ratios,r["ratios"]))
        assert abs(statistics.median(ratios)-r["median_ratio"])<1e-12
        wins = sum(x<=1.1 for x in ratios)
        outcome = "good" if wins>=7 else "bad" if wins<=2 else "uncertain"
        assert r["outcome"] == outcome
        counts[r["action"]][outcome] += 1
        if outcome!="uncertain":
            projected.append(
                f'ts={r["ts"]} entradas=' + ",".join(f"{x:.9f}" for x in r["inputs"])
                + f' ajuste={r["action"]} resultado=' + ("bom" if outcome=="good" else "ruim")
                + " pesos=7979")
assert projected == labels
for a,index in zip(actions,(0,2)):
    for outcome in ("good","bad","uncertain"):
        assert counts[a][outcome] == manifest[outcome][index]
print(json.dumps({"fixtures":manifest["fixtures"],"verified_labels":len(labels),"coverage":counts},indent=2))
