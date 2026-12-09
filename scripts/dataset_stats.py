"""Count images and box instances per class for each split of datasets/lumos-nav."""
import json
import sys
from collections import Counter
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / "datasets" / "lumos-nav"


def main() -> None:
    names = yaml.safe_load((DATA / "lumos-nav.yaml").read_text())["names"]
    out = {}
    for split in ("train", "val", "test"):
        inst, imgs = Counter(), Counter()
        files = list((DATA / "labels" / split).glob("*.txt"))
        for f in files:
            seen = set()
            for line in f.read_text().splitlines():
                if line.strip():
                    c = int(line.split()[0])
                    inst[c] += 1
                    seen.add(c)
            for c in seen:
                imgs[c] += 1
        out[split] = {
            "images": len(files),
            "instances": {names[c]: inst[c] for c in sorted(names)},
            "images_with_class": {names[c]: imgs[c] for c in sorted(names)},
        }
    dest = ROOT / "results" / "dataset_stats.json"
    dest.parent.mkdir(exist_ok=True)
    dest.write_text(json.dumps(out, indent=2))
    print(f"{'class':<14}" + "".join(f"{s:>10}" for s in out))
    for c in sorted(names):
        print(f"{names[c]:<14}" + "".join(f"{out[s]['instances'][names[c]]:>10}" for s in out))
    print(f"{'images':<14}" + "".join(f"{out[s]['images']:>10}" for s in out))


if __name__ == "__main__":
    sys.exit(main())
