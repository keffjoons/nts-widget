"""Regenerate the host's hardware cues with ElevenLabs and macOS audio tools."""

from array import array
from dataclasses import dataclass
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
        0.5, 0.70, 0.12, target_rms_dbfs=-25.0,
    ),
    Cue(
        "tuner_lock",
        "A charming miniature vintage FM analog radio tuning cue in under a third "
        "of a second: immediate soft filtered micro-swoosh, then a tiny clean warm "
        "lock-in blip and quick soft decay. Gentle, smooth, no harsh static, "
        "no clicking, voices, music or room ambience.",
        0.7, 0.68, 0.30, fade_ms=20, target_rms_dbfs=-25.0,
    ),
)


def api_key() -> str:
    key = os.environ.get("ELEVENLABS_API_KEY", "").strip().strip("\"'")
    if key:
        return key

    dotenv = Path.home() / ".env"
    if dotenv.is_file():
        match = re.search(
            r"ELEVENLABS[A-Z_]*\s*[:=]\s*([^\s\n\r]+)", dotenv.read_text()
        )
        if match:
            return match[1].strip("\"'")
    return ""


def generate(cue: Cue, key: str) -> bytes:
    body = json.dumps({
        "text": cue.prompt,
        "duration_seconds": cue.generation_seconds,
        "prompt_influence": cue.prompt_influence,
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
    # Measure the first 1 ms RMS window within 28 dB of the strongest
    # window. This ignores low-level MP3 pre-echo and background noise.
    window = SAMPLE_RATE // 1000
    energy = [
        sum(sample * sample for sample in samples[start:start + window])
        for start in range(0, len(samples), window)
    ]
    strongest = max(energy, default=0)
    if strongest < window * 1e-6:
        raise ValueError("audio is silent")
    threshold = strongest * 10 ** (-28 / 10)
    return next(index * window for index, value in enumerate(energy) if value >= threshold)


def levels(samples: array) -> tuple[float, float]:
    peak = max(map(abs, samples))
    rms = math.sqrt(sum(sample * sample for sample in samples) / len(samples))
    return 20 * math.log10(peak), 20 * math.log10(rms)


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
    samples = trim(cue, raw)
    peak_db, rms_db = levels(samples)
    gain_db = min(-2.5 - peak_db, cue.target_rms_dbfs - rms_db)
    wav_path = scratch / "master.wav"
    caf_path = scratch / f"{cue.name}.caf"

    encode(samples, gain_db, wav_path, caf_path)
    decoded = decode_master(caf_path, scratch)
    peak_db, rms_db = levels(decoded)
    if peak_db > -1.5:
        # Measure the shipped ADPCM, allowing room for codec overshoot.
        encode(samples, gain_db - (peak_db + 2.5), wav_path, caf_path)
        decoded = decode_master(caf_path, scratch)
        peak_db, rms_db = levels(decoded)

    onset_ms = onset_sample(decoded) * 1000 / SAMPLE_RATE
    duration = len(decoded) / SAMPLE_RATE
    if (onset_ms >= 10 or peak_db > -1.5 or rms_db < -35
            or abs(duration - cue.mastered_seconds) > 0.002):
        raise ValueError(
            f"master outside limits: duration={duration:.4f} s, "
            f"onset={onset_ms:.1f} ms, peak={peak_db:.2f} dBFS, RMS={rms_db:.2f} dBFS"
        )

    data = caf_path.read_bytes()
    return {
        "file": caf_path.name,
        "prompt": cue.prompt,
        "generation_duration_seconds": cue.generation_seconds,
        "prompt_influence": cue.prompt_influence,
        "mastered_duration_seconds": round(duration, 6),
        "onset_ms": round(onset_ms, 2),
        "peak_dbfs": round(peak_db, 2),
        "rms_dbfs": round(rms_db, 2),
        "bytes": len(data),
        "sha256": sha256(data).hexdigest(),
    }


def main() -> int:
    key = api_key()
    if not key:
        print("Set ELEVENLABS_API_KEY in the environment or ~/.env.", file=sys.stderr)
        return 1
    for tool in (FFMPEG, AFCONVERT):
        if not os.access(tool, os.X_OK):
            print(f"Required audio tool is unavailable: {tool}", file=sys.stderr)
            return 1

    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    # Stage the full pack on the same volume before replacing any bundled file.
    with TemporaryDirectory(prefix=".sfx-", dir=OUTPUT.parent) as directory:
        scratch = Path(directory)
        raw = scratch / "source.mp3"
        clips = []
        for cue in CUES:
            try:
                raw.write_bytes(generate(cue, key))
                clip = master(cue, raw, scratch)
            except (RuntimeError, ValueError, OSError, subprocess.CalledProcessError) as error:
                print(f"{cue.name}: {error}", file=sys.stderr)
                return 1
            clips.append(clip)
            print(
                f"{clip['file']}: {clip['mastered_duration_seconds']:.4f} s, "
                f"onset {clip['onset_ms']:.1f} ms, peak {clip['peak_dbfs']:.2f} dBFS, "
                f"RMS {clip['rms_dbfs']:.2f} dBFS, {clip['bytes']} bytes",
                flush=True,
            )

        manifest = scratch / "manifest.json"
        manifest.write_text(json.dumps({"source": "elevenlabs-api", "clips": clips}, indent=2) + "\n")
        OUTPUT.mkdir(exist_ok=True)
        for clip in clips:
            name = clip["file"]
            (scratch / name).replace(OUTPUT / name)
        manifest.replace(OUTPUT / manifest.name)
    return 0


if __name__ == "__main__":
    sys.exit(main())
