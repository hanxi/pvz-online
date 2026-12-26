"""构建后按黏土角色清单和实际卡面检查关卡覆盖率。"""
import json
from pathlib import Path

CLAY = Path(__file__).resolve().parents[1] / "build/clay"


def manifest():
    path = CLAY / "manifest.json"
    if not path.is_file():
        raise SystemExit("缺少黏土角色清单，请先运行 make assets")
    return json.loads(path.read_text(encoding="utf-8"))


def card_entries():
    return [(path.stem, path) for path in sorted((CLAY / "cards").glob("*.png"))]
