"""Generate score identities and observer tables for the current fixed roster."""

from . import modkit, score_hooks
from .common import VERSION, hook_rows


def score_policy(active, *, deployed=False):
    return modkit.call("binding-score-policy", dict(active=active, deployed=deployed))["policy"]


def catalog_header(manifest, obj, policy, songs, *, chart_masks=None):
    """A data-only C catalog independent of the synthetic replay machinery."""
    body = [
        f"/* Private JP {VERSION} fixed roster. Do not distribute. */",
        "#ifndef PJD_EDEN_CATALOG_H",
        "#define PJD_EDEN_CATALOG_H",
        '#include "extension.h"',
        f'#define PJD_EDEN_MAIN_BUILD "{score_hooks.BUILD}"',
        f'#define PJD_EDEN_RECORD_TABLE {hook_rows("data", "song-limit")[0][0]:#x}',
        f'#define PJD_EDEN_MANIFEST_SHA256 "{manifest}"',
        f'#define PJD_EDEN_OBJECT_SHA256 "{obj}"',
        f'#define PJD_EDEN_SCORE_RULES "{policy}"',
        "static const pjd_ext_song pjd_eden_extra[] = {",
    ]
    for slot, key, revision in songs:
        body.append(f'  {{ {slot}, "{key}", "{revision}" }},')
    body.append("};")
    if chart_masks is not None:
        extra, native = chart_masks
        body.append("#define PJD_CHART_MASKS 1")
        body.append("static const uint8_t pjd_extra_masks[] = {" +
                    ", ".join(str(extra[key]) for _, key, _ in songs) + "};")
        body.append("static const uint8_t pjd_native_masks[] = {" +
                    ", ".join(f"[{pv}]={mask}" for pv, mask in sorted(native.items())) + "};")
    body.append("#endif")
    return "\n".join(body) + "\n"
