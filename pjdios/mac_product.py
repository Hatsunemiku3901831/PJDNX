"""Prepare the one signed Simplified Chinese overlay for a specified Apple target."""

import argparse
import hashlib
from copy import deepcopy
from dataclasses import dataclass
from pathlib import Path

from . import cn_art, cn_font, cover, eden_preset, features
from .common import LANGUAGE, MAC_PIN, PRIVATE, canonical, digest, read, require, save, stage
from .fixed import BUILD, LONG_LYRIC, fingerprint, validate_output
from .mac_inputs import clone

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

    @property
    def wide(self):
        return cover.wide_sprites(len(self.additions) + self.previews, from_jp=self.from_jp)


def prepare(variant):
    parent = eden_preset.prepare() if variant == "ensemble" else BUILD / variant / "MOD"
    _, count, pinned = PRODUCTS[variant]
    source = validate_output(parent, pinned)
    require(len(source["packs"]) == count, "fixed selection changed")
    if not count:
        return parent
    rules, doc = localized(variant, source, read(parent / "rules/active.json"))
    live = OUT / variant / "MOD"
    if (live / "manifest.json").is_file() and read(live / "manifest.json") == doc:
        # A running Mac host may still be reading this exact overlay.
        validate_output(live, hashlib.sha256(canonical(doc) + b"\n").hexdigest())
        return live
    with stage(OUT / variant) as out:
        mod = out / "MOD"
        clone(parent, mod)
        require(cn_art.apply(mod) == cn_art.CN_FILES, "wrong Simplified Chinese overlay")
        require(cn_font.apply(mod) == {str(cn_font.FONTMAP)}, "wrong font overlay")
        save(mod / "rules/active.json", rules)
        save(mod / "manifest.json", doc)
        manifest = digest(mod / "manifest.json")
        require(validate_output(mod, manifest) == doc, "different published product")
        save(out / "report.json", dict(parent=pinned, manifest=manifest, upstream=MAC_PIN,
                                       language=LANGUAGE, extra=count, files=len(doc["files"]),
                                       rules=doc["rules"], charts=sum(len(row["charts"]) for row
                                           in read(mod / "catalog/songs.json"))))
    return live


def localized(variant, source, active, *, expanded=None):
    """Derive every permitted byte change from the approved parent before staging."""
    require(active["mode"] == "standard" and active["judgment"] == "unchanged" and
            active["autoplay"] is False and active["scoreHook"] is False,
            "parent is not the fixed standard-mode test")
    rules = dict(active, language=LANGUAGE)
    if variant == "ensemble":
        from_jp = source.get("extension", {}).get("base") == "jp"
        require((from_jp or LONG_LYRIC in active["requires"]) and active["offlineTestOnly"] is True,
                "wrong extension parent")
        rules.update(features.HOOKS)
    doc = deepcopy(source)
    parent = digest(expanded / "manifest.json") if expanded else PRODUCTS[variant][2]
    doc["apple"] = dict(parent=parent, language=LANGUAGE)
    doc["rules"] = fingerprint(rules)
    raw = canonical(rules) + b"\n"
    doc["files"]["rules/active.json"] = {"bytes": len(raw), "sha256": hashlib.sha256(raw).hexdigest()}
    for path in cn_art.CN_FILES:
        doc["files"][path] = source["files"][path.replace("/rom_switch_cn/", "/rom_switch/")]
    source_mod = expanded or (eden_preset.OUTPUT if variant == "ensemble" else BUILD / variant / "MOD")
    for path, payload in cn_font.files(source_mod).items():
        doc["files"][path] = {"bytes": len(payload), "sha256": hashlib.sha256(payload).hexdigest()}
    return rules, doc


def expected(variant):
    """Recompute the deployment digest without trusting a staged manifest or its report."""
    _, count, pinned = PRODUCTS[variant]
    if not count:
        return pinned
    parent = eden_preset.prepare() if variant == "ensemble" else BUILD / variant / "MOD"
    require(digest(parent / "manifest.json") == pinned, "unexpected parent manifest")
    source = read(parent / "manifest.json")
    active = read(parent / "rules/active.json")
    require(fingerprint(active) == source["rules"], "parent rules changed")
    _, doc = localized(variant, source, active)
    return hashlib.sha256(canonical(doc) + b"\n").hexdigest()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("variant", choices=PRODUCTS)
    name = parser.parse_args().variant
    product = prepare(name)
    print(product, digest(product / "manifest.json"))
