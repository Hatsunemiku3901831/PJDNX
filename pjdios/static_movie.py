"""Render a song's own static cover for offline test builds."""

from pathlib import Path

from PIL import Image

from .common import PRIVATE, digest, require, save, stage
from .media import FFMPEG, _audio, _frames, _run, verify


def _cover(path):
    from .art_variants import decode_sprite, inspect_farc

    archive = path.read_bytes()
    sprites = inspect_farc(archive)["sprites"]
    names = [entry["name"] for entry in sprites if entry["name"].startswith("SONG_JK")]
    require(len(names) == 1, "expected one jacket sprite")
    width, height, pixels = decode_sprite(archive, names[0])
    image = Image.frombytes("RGBA", (width, height), pixels)
    require(image.getchannel("A").getbbox() is not None, "transparent cover")
    return image, names[0]


def prepare(cover: Path, ogg: Path, end_ticks: int, dest: Path, *, repeat_still=False) -> dict:
    dest = Path(dest)
    require(
        dest.resolve().is_relative_to((PRIVATE / "media").resolve()), "destination outside private/media"
    )
    image, name = _cover(cover)
    duration = _audio(ogg)
    count = _frames(duration, end_ticks)
    image.thumbnail((1280, 720), Image.Resampling.LANCZOS)
    canvas = Image.new("RGB", (1280, 720), (0, 0, 0))
    canvas.paste(image, ((1280 - image.width) // 2, (720 - image.height) // 2), image.getchannel("A"))
    with stage(dest) as out:
        png = out / "preview.png"
        movie = out / "movie.mp4"
        canvas.save(png)
        # A still can reuse a complete closed GOP. Disable B-frames for exact
        # stream-copy cuts and use the verified 30 fps timeline throughout.
        clip = out / "clip.mp4" if repeat_still else movie
        _run(
            FFMPEG,
            [
                "-v",
                "error",
                "-xerror",
                "-nostdin",
                "-loop",
                "1",
                "-framerate",
                "30",
                "-i",
                png,
                "-frames:v",
                str(min(count, 300) if repeat_still else count),
                "-an",
                "-c:v",
                "libx264",
                "-threads",
                "4",
                "-preset",
                "veryfast",
                "-crf",
                "18",
                "-pix_fmt",
                "yuv420p",
                "-r",
                "30",
                "-video_track_timescale",
                "30000",
                *(["-bf", "0", "-g", "300"] if repeat_still else []),
                clip,
            ],
        )
        if repeat_still:
            _run(FFMPEG, ["-v", "error", "-xerror", "-nostdin", "-stream_loop", "-1", "-i", clip,
                          "-frames:v", str(count), "-an", "-c:v", "copy", "-video_track_timescale",
                          "30000", movie])
            clip.unlink()
        result = verify(movie, ogg, end_ticks)
        result.update(
            cover_sha256=digest(Path(cover)),
            sprite=name,
            preview_sha256=digest(png),
            purpose="static cover test; original video not converted",
        )
        save(out / "report.json", result)
    return result
