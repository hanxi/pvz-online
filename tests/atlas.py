"""确保图集直接使用内容尺寸和像素。"""

import json
import re
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
from unittest import TestCase, main
from unittest.mock import patch

from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from atlas_plan import apply_size, write_group
import check_assets


class SourceArt(TestCase):
    def test_only_clay_sources_and_shared_resources_are_kept(self):
        with TemporaryDirectory() as temp:
            root = Path(temp)
            art = root / "assets/art"
            assets = root / "assets"
            keep = ["assets/art/characters/unit.png", "assets/audio/bgm/menu.ogg", "assets/SOURCE.json"]
            extra = ["art/clay/old.png", "assets/art/preview.jpg", "assets/fx/old.png", "assets/portraits/wiki/old.png"]
            for name in keep + extra:
                path = root / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(b"x")
            manifest = root / "manifest.json"
            manifest.write_text(json.dumps({"sources": ["characters/unit.png"]}))
            with patch.multiple(check_assets, ROOT=root, ART=art, ASSETS=assets, MANIFEST=manifest):
                self.assertEqual(check_assets.prune_candidates(), [(name, 1) for name in extra])
                before = check_assets.snapshot()
                (art / "characters/unit.png").write_bytes(b"y")
                self.assertNotEqual(before, check_assets.snapshot())


class AtlasBundle(TestCase):
    def test_bundle_preserves_color_and_content_coordinates(self):
        for name, alpha in (("fx_probe", 128), ("bg_probe", 255)):
            with self.subTest(name=name), TemporaryDirectory() as temp:
                root = Path(temp)
                color = (248, 160, 72)
                source = Image.new("RGBA", (3, 3), color + (alpha,))
                if name == "fx_probe":
                    source.putpixel((1, 1), (0, 0, 0, 0))
                path = root / "source.png"
                source.save(path)
                item = apply_size({"name": name, "src": path})
                item.update(x=4, y=6)
                write_group("probe", [{"items": [item]}], root)
                fields = dict(line.split(" : ", 1) for line in
                              (root / "probe.dl").read_text().splitlines() if " : " in line)
                self.assertNotIn("x", fields)
                self.assertNotIn("y", fields)
                self.assertNotIn("solid", fields)
                x, y, w, h = (int(fields[key]) for key in ("cx", "cy", "cw", "ch"))
                with Image.open(root / fields["filename"]) as page:
                    sprite = page.crop((x, y, x + w, y + h))
                self.assertEqual(sprite.size, source.size)
                self.assertEqual(sprite.tobytes(), source.tobytes())


class FacingArt(TestCase):
    """竖版方向美术门禁：映射里的精灵必须真的打进战斗图集包，默认清单里的实体都要有方向图。

    缺一张图就意味着竖版静默退回侧视骨架占位（Actors.facing_placeholder），所以这里按
    「映射 -> 源图 -> 图集条目」整条链查，而不是只看 src/data/facing.lua 写没写。
    """

    ROOT = Path(__file__).resolve().parents[1]
    PREFIX = "fx_facing_"

    @classmethod
    def mappings(cls):
        text = (cls.ROOT / "src/data/facing.lua").read_text(encoding="utf-8")
        result = {}
        for kind, body in re.findall(r"(\w+)\s*=\s*\{([^{}]*)\}", text):
            dirs = dict(re.findall(r'(up|down)\s*=\s*"([^"]+)"', body))
            if dirs:
                result[kind] = dirs
        return result

    @classmethod
    def atlas(cls):
        entries = {}
        text = (cls.ROOT / "gen/data/atlas.lua").read_text(encoding="utf-8")
        for line in text.splitlines():
            m = re.match(r'\s*\["([^"]+)"\]\s*=\s*\{(.*)\},?\s*$', line)
            if not m:
                continue
            body = m.group(2)
            bundle = re.search(r'bundle\s*=\s*"([^"]+)"', body)
            w = re.search(r"\bw\s*=\s*(\d+)", body)
            h = re.search(r"\bh\s*=\s*(\d+)", body)
            entries[m.group(1)] = (bundle.group(1) if bundle else "",
                                   int(w.group(1)) if w else 0,
                                   int(h.group(1)) if h else 0)
        return entries

    def test_mapped_sprites_are_packed_into_battle_bundles(self):
        atlas = self.atlas()
        mappings = self.mappings()
        self.assertTrue(mappings, "src/data/facing.lua 没有解析出任何映射")
        for kind, dirs in mappings.items():
            for facing, sprite in dirs.items():
                with self.subTest(kind=kind, facing=facing, sprite=sprite):
                    self.assertTrue(sprite.startswith(self.PREFIX), sprite)
                    self.assertIn(sprite, atlas, "精灵没进 gen/data/atlas.lua")
                    bundle, w, h = atlas[sprite]
                    self.assertTrue(bundle.startswith("battle"), bundle)
                    self.assertGreater(w, 0)
                    self.assertGreater(h, 0)
                    src = self.ROOT / "build/clay/fx/facing" / (sprite[len(self.PREFIX):] + ".png")
                    self.assertTrue(src.exists(), src)

    def test_default_manifest_entities_all_have_facing_art(self):
        manifest = json.loads((self.ROOT / "tools/manifest/rig_entities.json").read_text(encoding="utf-8"))
        mappings = self.mappings()
        for group, facing in (("plants", "up"), ("zombies", "down")):
            for alias, truth in (manifest.get(group) or {}).items():
                for kind in {alias, truth}:
                    with self.subTest(group=group, kind=kind):
                        self.assertIn(kind, mappings, "默认清单实体没有方向图")
                        self.assertIn(facing, mappings[kind])


if __name__ == "__main__":
    main()
