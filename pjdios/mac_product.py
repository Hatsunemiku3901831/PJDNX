"""Prepare the one signed Simplified Chinese overlay for a specified Apple target."""

import argparse
from dataclasses import dataclass
from pathlib import Path

from . import cn_font, cover, eden_preset, modkit
from .common import PRIVATE, digest, stage
from .fixed import BUILD, LONG_LYRIC, merge_inputs, record

OUT = PRIVATE / "mac/products"
# Each parent was read back against the JP base, independently of the current work tree.
PRODUCTS = {
    "baseline": ("初音未来 原版", 0, "d131b39e8245e661f5265079b0eb4c69347de9bb0ecd59e967330d7fe22f8898"),
    "selected": ("初音未来 双曲", 2, "aa265225d219629eac2cdcd301fec05bed1ba91ce1accaeee7d9e093171fd420"),
    "ensemble": ("初音未来 EDAN", 144, eden_preset.MANIFEST),
}


@dataclass(frozen=True)
class EdanExpansion:
    """An in-process build result, never accepted from an external manifest."""
    mod: Path
    manifest: str
    additions: tuple[tuple[int, str, str], ...]
    from_jp: bool
    previews: int = 0
    device: bool = False
    base: Path | None = None

    @property
    def wide(self):
        return self.device or cover.wide_sprites(len(self.additions) + self.previews, from_jp=self.from_jp)


def prepare(variant):
    parent = eden_preset.prepare() if variant == "ensemble" else BUILD / variant / "MOD"
    live = OUT / variant / "MOD"
    request = dict(inputs=merge_inputs(), variant=variant, parent=str(parent), live=str(live))
    result = modkit.call("mac-product-prepare", request)
    if "mod" in result:
        return Path(result["mod"])
    with stage(OUT / variant) as out:
        modkit.call("mac-product-prepare", dict(request, out=str(out), **result))
    return live


def localized(variant, source, active, *, expanded=None):
    request = dict(variant=variant, source=source, active=active, parent=PRODUCTS[variant][2])
    if expanded:
        request["expanded"] = str(expanded)
    result = modkit.call("mac-product-localized", request)
    source_mod = expanded or (eden_preset.OUTPUT if variant == "ensemble" else BUILD / variant / "MOD")
    with modkit.scratch() as tmp:
        for name, data in cn_font.files(source_mod).items():
            path = tmp / "font"
            path.write_bytes(data)
            result["doc"]["files"][name] = record(path)
    return result["rules"], result["doc"]


def expected(variant):
    parent = eden_preset.prepare() if variant == "ensemble" else BUILD / variant / "MOD"
    return modkit.call("mac-product-expected", dict(
        inputs=merge_inputs(), variant=variant, parent=str(parent)))["manifest"]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("variant", choices=PRODUCTS)
    name = parser.parse_args().variant
    product = prepare(name)
    print(product, digest(product / "manifest.json"))
