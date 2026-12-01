"""Regenerate the host's hardware cues with ElevenLabs and macOS audio tools."""

from __future__ import annotations

import argparse
from array import array
from dataclasses import dataclass
import fcntl
from hashlib import sha256
from http.client import HTTPSConnection, HTTPException
import json
import math
import os
from pathlib import Path
import re
import subprocess
import sys
from tempfile import TemporaryDirectory
import wave


FFMPEG = "/opt/homebrew/bin/ffmpeg"
AFCONVERT = "/usr/bin/afconvert"
SAMPLE_RATE = 48_000
API_PATH = "/v1/sound-generation?output_format=mp3_44100_128"
OUTPUT = Path(__file__).resolve().parents[1] / "NTSWidgetHost" / "SFX"


@dataclass(frozen=True)
class Cue:
    name: str
    prompt: str
    generation_seconds: float
    prompt_influence: float
    mastered_seconds: float
    fade_ms: int = 16
    target_rms_dbfs: float = -22.0
    peak_limit_ms: float | None = 22.0
    loop: bool = False
    mastering_bounds: tuple[tuple[float, float], tuple[float, float]] | None = None


CUES = (
    Cue(
        "channel_press",
        "One crisp click-thock from depressing a concave matte-plastic mechanical "
        "pushbutton on a vintage tabletop radio. Close mic, a sharp snap backed by "
        "a short solid low-mid plastic thud. Immediate attack, dry, no release click, "
        "no voices, no music, no ambience.",
        0.5, 0.73, 0.14,
    ),
    Cue(
        "dial_detent",
        "One small, crisp machined-metal rotary encoder detent tick on a premium "
        "hi-fi dial, close mic. Very fast defined attack, tight and dry, a tiny metal "
        "snap with no ringing. One step only. No other movement, music or ambience.",
        0.5, 0.73, 0.12,
    ),
    Cue(
        "cap_play",
        "Single close-miked brushed-aluminum mechanical power switch clicking on. "
        "Bright positive snap with a tiny solid metallic body, then silence. One "
        "engaging click, dry and up front, no electronic beep, music or ambience.",
        0.55, 0.72, 0.16,
    ),
    Cue(
        "cap_pause",
        "Single close-miked brushed-aluminum mechanical power switch disengaging. "
        "A soft damped, rounded toggle click with a short dry mechanical clack. "
        "One switch release only, no electronic beep, music or ambience.",
        0.55, 0.72, 0.16, target_rms_dbfs=-24.0,
    ),
    Cue(
        "airplay_click",
        "One delicate precision microswitch tap recessed in anodized aluminum. "
        "A tiny focused, crisp fingertip tick, close mic, dry and short. No double "
        "click, beep, voices, room noise or music.",
        0.5, 0.70, 0.12, target_rms_dbfs=-25.0, peak_limit_ms=20.0,
    ),
    Cue(
        "tuner_lock",
        "A single dry close-miked electromechanical relay snapping into lock on "
        "a vintage FM tuner. Immediate crisp metal tick with a short, solid "
        "low-mid clack and quick damped decay. No repeat, static, beep, "
        "voices, music or ambience.",
        0.5, 0.75, 0.22, fade_ms=15, target_rms_dbfs=-19.0, peak_limit_ms=24,
        mastering_bounds=((-4.5, -1.5), (-22.0, -16.0)),
    ),
    Cue(
        "tuner_loop",
        "Warm vintage analog FM radio dial tuning static bed with a subtle drifting "
        "frequency sweep between stations. Cozy, smooth lo-fi hi-fi texture at an even "
        "level, with no voices, music, harsh screeching, or sudden clicks.",
        3.8, 0.65, 2.4, target_rms_dbfs=-26.0, peak_limit_ms=None, loop=True,
    ),
)


def api_key() -> str:
    key = os.environ.get("ELEVENLABS_API_KEY", "").strip().strip("\"'")
    if key:
        return key

    dotenv = Path.home() / ".env"
    if dotenv.is_file():
        pattern = r"^[ \t]*(?:export[ \t]+)?ELEVENLABS_API_KEY[ \t]*=[ \t]*(\S+)"
        for match in re.finditer(pattern, dotenv.read_text(), re.MULTILINE):
            key = match[1].strip("\"'")
            if key:
                return key
    return ""


def generate(cue: Cue, key: str) -> bytes:
    body = json.dumps({
        "text": cue.prompt,
        "duration_seconds": cue.generation_seconds,
        "prompt_influence": cue.prompt_influence,
        "loop": cue.loop,
    }).encode()
    connection = HTTPSConnection("api.elevenlabs.io", timeout=90)
    try:
        connection.request("POST", API_PATH, body, {
            "xi-api-key": key,
            "Content-Type": "application/json",
            "Accept": "audio/mpeg",
        })
        response = connection.getresponse()
        if response.status != 200:
            raise RuntimeError(f"ElevenLabs returned HTTP {response.status}")
        if response.headers.get_content_maintype() != "audio":
            raise RuntimeError("ElevenLabs returned a response without audio")
        return response.read()
    except (HTTPException, OSError, ValueError) as error:
        # Header validation errors can contain the offending input.
        raise RuntimeError(f"ElevenLabs request failed ({type(error).__name__})") from None
    finally:
        connection.close()


def decode(source: Path, *filters: str) -> array:
    decoded = subprocess.run(
        [FFMPEG, "-nostdin", "-v", "error", "-i", str(source), *filters,
         "-ac", "1", "-ar", str(SAMPLE_RATE), "-f", "f32le", "-"],
        check=True, stdout=subprocess.PIPE,
    ).stdout
    samples = array("f")
    samples.frombytes(decoded)
    if sys.byteorder != "little":
        samples.byteswap()
    return samples


def onset_sample(samples: array) -> int:
    # Measure the first 1 ms RMS window within 16 dB of the strongest
    # window. A quiet lead-in can precede the actual mechanical transient.
    window = SAMPLE_RATE // 1000
    energy = [
        sum(sample * sample for sample in samples[start:start + window])
        for start in range(0, len(samples), window)
    ]
    strongest = max(energy, default=0)
    if strongest < window * 1e-6:
        raise ValueError("audio is silent")
    threshold = strongest * 10 ** (-16 / 10)
    return next(index * window for index, value in enumerate(energy) if value >= threshold)


def levels(samples: array) -> tuple[float, float]:
    peak = max(map(abs, samples))
    rms = math.sqrt(sum(sample * sample for sample in samples) / len(samples))
    return 20 * math.log10(peak), 20 * math.log10(rms)


def soften_transient(samples: array, crest_target: float) -> array:
    # Preserve the relay's attack while bringing its quieter body into range.
    peak = max(map(abs, samples))
    original = samples
    drive = 1.0
    while drive <= 32:
        peak_db, rms_db = levels(samples)
        if peak_db - rms_db <= crest_target:
            break
        samples = array("f", (math.tanh(drive * sample / peak) for sample in original))
        drive *= 1.5
    return samples


def trim(cue: Cue, raw: Path) -> array:
    source = decode(raw, "-af", "highpass=f=30")
    start = max(0, onset_sample(source) - SAMPLE_RATE * 2 // 1000)
    length = round(cue.mastered_seconds * SAMPLE_RATE)
    samples = source[start:start + length]
    if len(samples) != length:
        raise ValueError("generated cue ends before the requested mastered duration")

    dc_offset = sum(samples) / len(samples)
    attack = round(SAMPLE_RATE * 0.0006)
    tail = SAMPLE_RATE * cue.fade_ms // 1000
    for index, sample in enumerate(samples):
        envelope = 1.0
        if index < attack:
            envelope = 0.5 - 0.5 * math.cos(math.pi * index / attack)
        elif index >= length - tail:
            envelope = 0.5 - 0.5 * math.cos(math.pi * (length - 1 - index) / tail)
        samples[index] = (sample - dc_offset) * envelope
    return samples


def crossfade_loop(cue: Cue, raw: Path) -> array:
    source = decode(raw, "-af", "highpass=f=120,lowpass=f=6500")
    length = round(cue.mastered_seconds * SAMPLE_RATE)
    overlap = SAMPLE_RATE // 4
    start = (len(source) - length - overlap) // 2
    if start < 0:
        raise ValueError("generated cue is too short for the loop crossfade")

    samples = source[start + overlap:start + length]
    for index in range(overlap):
        phase = math.pi / 2 * index / (overlap - 1)
        tail = source[start + length + index]
        head = source[start + index]
        samples.append(tail * math.cos(phase) + head * math.sin(phase))
    # The loop now ends immediately before its first sample in the source.
    dc_offset = sum(samples) / length
    return array("f", (sample - dc_offset for sample in samples))


def encode(samples: array, gain_db: float, wav_path: Path, caf_path: Path) -> None:
    gain = 10 ** (gain_db / 20)
    pcm = array("h", (round(sample * gain * 32767) for sample in samples))
    if sys.byteorder != "little":
        pcm.byteswap()
    with wave.open(str(wav_path), "wb") as source:
        source.setparams((1, 2, SAMPLE_RATE, len(pcm), "NONE", "not compressed"))
        source.writeframes(pcm.tobytes())
    subprocess.run(
        [AFCONVERT, "-f", "caff", "-d", "ima4", str(wav_path), str(caf_path)],
        check=True,
    )


def decode_master(caf_path: Path, scratch: Path) -> array:
    # Use the CoreAudio decoder for the exact valid frame range in IMA4 CAF.
    wav_path = scratch / "decoded.wav"
    subprocess.run(
        [AFCONVERT, "-f", "WAVE", "-d", "LEF32", str(caf_path), str(wav_path)],
        check=True,
    )
    return decode(wav_path)


def master(cue: Cue, raw: Path, scratch: Path) -> dict:
    samples = crossfade_loop(cue, raw) if cue.loop else trim(cue, raw)
    if cue.mastering_bounds is not None:
        samples = soften_transient(samples, crest_target=16.5)
    peak_db, rms_db = levels(samples)
    peak_target = -6.5 if cue.loop else -2.5
    peak_limit = -6.0 if cue.loop else -1.5
    gain_db = min(peak_target - peak_db, cue.target_rms_dbfs - rms_db)
    wav_path = scratch / "master.wav"
    caf_path = scratch / f"{cue.name}.caf"

    encode(samples, gain_db, wav_path, caf_path)
    decoded = decode_master(caf_path, scratch)
    peak_db, rms_db = levels(decoded)
    if peak_db > peak_limit:
        # Measure the shipped ADPCM, allowing room for codec overshoot.
        encode(samples, gain_db - (peak_db - peak_target), wav_path, caf_path)
        decoded = decode_master(caf_path, scratch)
        peak_db, rms_db = levels(decoded)

    onset_ms = onset_sample(decoded) * 1000 / SAMPLE_RATE
    peak_sample = max(range(len(decoded)), key=lambda index: abs(decoded[index]))
    peak_ms = peak_sample * 1000 / SAMPLE_RATE
    duration = len(decoded) / SAMPLE_RATE
    outside_bounds = False
    if cue.mastering_bounds is not None:
        (peak_min, peak_max), (rms_min, rms_max) = cue.mastering_bounds
        outside_bounds = not (peak_min <= peak_db <= peak_max and rms_min <= rms_db <= rms_max)
    if ((not cue.loop and onset_ms >= 10) or peak_db > peak_limit or rms_db < -35
            or outside_bounds
            or abs(duration - cue.mastered_seconds) > 0.002
            or (cue.peak_limit_ms is not None and peak_ms >= cue.peak_limit_ms)):
        raise ValueError(
            f"master outside limits: duration={duration:.4f} s, "
            f"onset={onset_ms:.1f} ms, peak={peak_db:.2f} dBFS at {peak_ms:.2f} ms, "
            f"RMS={rms_db:.2f} dBFS"
        )

    data = caf_path.read_bytes()
    clip = {
        "file": caf_path.name,
        "prompt": cue.prompt,
        "generation_duration_seconds": cue.generation_seconds,
        "prompt_influence": cue.prompt_influence,
        "mastered_duration_seconds": round(duration, 6),
        "onset_ms": round(onset_ms, 2),
        "peak_dbfs": round(peak_db, 2),
        "peak_ms": round(peak_ms, 3),
        "rms_dbfs": round(rms_db, 2),
        "bytes": len(data),
        "sha256": sha256(data).hexdigest(),
    }
    if cue.loop:
        seam_delta = abs(decoded[0] - decoded[-1])
        window = SAMPLE_RATE // 20
        adjacent_deltas = sorted(
            abs(neighbor - sample)
            for side in (decoded[:window], decoded[-window:])
            for sample, neighbor in zip(side, side[1:])
        )
        if seam_delta > adjacent_deltas[round(0.95 * (len(adjacent_deltas) - 1))]:
            raise ValueError(f"decoded loop seam delta {seam_delta:.6f} exceeds nearby 95th percentile")
        clip.update(loop=True, crossfade_ms=250, seam_delta=round(seam_delta, 6))
    return clip


def regenerate(key: str, only: str | None) -> int:
    source = "elevenlabs-api"
    manifest = {"source": source, "clips": []}
    expected = {f"{cue.name}.caf" for cue in CUES}
    existing = {}
    if only is not None:
        selected = f"{only}.caf"
        try:
            manifest = json.loads((OUTPUT / "manifest.json").read_text())
            existing = {clip["file"]: clip for clip in manifest["clips"]}
            if (manifest["source"] != source or len(existing) != len(manifest["clips"])
                    or set(existing) not in (expected, expected - {selected})):
                raise ValueError("unexpected manifest source or cue list")
        except (OSError, TypeError, KeyError, ValueError):
            print("--only requires an ElevenLabs manifest with every other cue.", file=sys.stderr)
            return 1

    cues = [cue for cue in CUES if only is None or cue.name == only]
    # Finish and verify all selected cues before replacing any bundled file.
    with TemporaryDirectory(prefix=".sfx-", dir=OUTPUT.parent) as directory:
        scratch = Path(directory)
        raw = scratch / "source.mp3"
        clips = {}
        for cue in cues:
            try:
                raw.write_bytes(generate(cue, key))
                clip = master(cue, raw, scratch)
            except (RuntimeError, ValueError, OSError, subprocess.CalledProcessError) as error:
                print(f"{cue.name}: {error}", file=sys.stderr)
                return 1
            clips[clip["file"]] = clip
            print(
                f"{clip['file']}: {clip['mastered_duration_seconds']:.4f} s, "
                f"onset {clip['onset_ms']:.1f} ms, peak {clip['peak_dbfs']:.2f} dBFS "
                f"at {clip['peak_ms']:.2f} ms, "
                f"RMS {clip['rms_dbfs']:.2f} dBFS, {clip['bytes']} bytes",
                flush=True,
            )

        existing.update(clips)
        manifest["clips"] = [existing[f"{cue.name}.caf"] for cue in CUES]
        staged_manifest = scratch / "manifest.json"
        staged_manifest.write_text(json.dumps(manifest, indent=2) + "\n")
        OUTPUT.mkdir(exist_ok=True)
        for name in clips:
            (scratch / name).replace(OUTPUT / name)
        staged_manifest.replace(OUTPUT / staged_manifest.name)
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--only", choices=[cue.name for cue in CUES],
                        help="Replace one cue in the existing pack.")
    args = parser.parse_args()

    key = api_key()
    if not key:
        print("Set ELEVENLABS_API_KEY in the environment or ~/.env.", file=sys.stderr)
        return 1
    for tool in (FFMPEG, AFCONVERT):
        if not os.access(tool, os.X_OK):
            print(f"Required audio tool is unavailable: {tool}", file=sys.stderr)
            return 1

    # Serialize manifest updates without adding a file to the resource folder.
    directory_fd = os.open(OUTPUT.parent, os.O_RDONLY)
    try:
        fcntl.flock(directory_fd, fcntl.LOCK_EX)
        return regenerate(key, args.only)
    finally:
        os.close(directory_fd)


if __name__ == "__main__":
    sys.exit(main())
