"""确保图集直接使用内容尺寸和像素。"""

from pathlib import Path
import sys
from tempfile import TemporaryDirectory
from unittest import TestCase, main

from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from atlas_plan import apply_size, write_group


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


if __name__ == "__main__":
    main()
