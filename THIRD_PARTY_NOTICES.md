# Third-Party Notices

Multi Lock-on System (MLS) is licensed under the GNU Affero General Public License v3.0. See [LICENSE](./LICENSE).

MLS builds on the open-source projects below. Each project keeps its own copyright and license. The license names here are a summary. The license text distributed with each project is authoritative.

How each project is used:

- **Embedded**: linked into the app bundle.
- **Worker package**: installed by `uv` into the local Python worker environment (`worker/`), often through an optional extra chosen in Settings > Dependencies. MLS does not redistribute these packages inside the app.
- **External tool**: a separate program found on the user's system or installed through Settings > Dependencies. MLS runs it as a subprocess.
- **Downloaded model**: weights the user downloads on demand into the local model cache.
- **Architectural reference**: MLS follows documented behavior or rules from the project. No code from it is copied or shipped, and it is not a runtime dependency.

## Embedded

| Project | License | Use in MLS |
| --- | --- | --- |
| PsychoFrame | GPL-3.0 (`PsychoFrameDeps-gpl.xcframework`) | Sole embedded playback engine for video, audio, waveform and libass subtitle preview. The GPL-3.0 dependency flavor is compatible with AGPL-3.0 under Section 13 for FOSS releases. Proprietary builds require the LGPL PsychoFrame flavor. |

## Worker Packages

| Project | License | Use in MLS |
| --- | --- | --- |
| [FontCollector](https://github.com/moi15moi/FontCollector) | MIT | `mastering` extra. Export font collection, glyph coverage checks and variable-font collections for MKV attachments (`font_mastering.py`). |
| [VideoTimestamps](https://github.com/moi15moi/VideoTimestamps) | MIT | `mastering` extra. Exact per-frame timestamps for frame-boundary timing snap, including variable frame rate video (`frame_timing.py`). |
| [cutlet](https://github.com/polm/cutlet) | MIT | `romanize` extra. Japanese romanization in ASCII Modified Hepburn without macrons (`use_foreign_spelling=False`). |
| [fugashi](https://github.com/polm/fugashi) | MIT | `romanize` extra. MeCab tokenizer wrapper used by cutlet. |
| [unidic-lite](https://github.com/polm/unidic-lite) | MIT (package). Bundled UniDic data: BSD-3-Clause, GPL-2.0 or LGPL-2.1 at the recipient's choice | `romanize` extra. Japanese dictionary for fugashi and cutlet. |
| [pysubs2](https://github.com/tkarabela/pysubs2) | MIT | Core worker. Reading and writing subtitle files. |
| [google-genai](https://github.com/googleapis/python-genai) | Apache-2.0 | Core worker. Opt-in Gemini requests when the user saves a Gemini API key. |
| [mlx-whisper](https://github.com/ml-explore/mlx-examples) | MIT | `audio` extra. Local Apple Silicon speech-to-text for Stage 1.5. |
| [mlx-vlm](https://github.com/Blaizzy/mlx-vlm) | MIT | `mlx-vlm` extra. Local Apple Silicon vision and language models for Stage 2 and Stage 2.5. |

## External Tools

| Project | License | Use in MLS |
| --- | --- | --- |
| [FFmpeg](https://ffmpeg.org) | LGPL-2.1-or-later, or GPL-2.0-or-later for builds with GPL components | `ffmpeg` and `ffprobe` for probing, audio extraction, frame capture and the MKV mux fallback. Not bundled. |
| [MKVToolNix](https://mkvtoolnix.download) (`mkvmerge`) | GPL-2.0 | Preferred non-destructive MKV muxing with subtitle tracks, fonts and chapters. Not bundled. |
| [uv](https://github.com/astral-sh/uv) | MIT or Apache-2.0 | Creates and syncs the Python worker environment and runs the worker. Not bundled. |

## Downloaded Models

| Project | License | Use in MLS |
| --- | --- | --- |
| [microsoft/wavlm-base-plus-sv](https://huggingface.co/microsoft/wavlm-base-plus-sv) | As stated on the upstream model card | `diarization` extra. Speaker embeddings for matching speakers across audio chunks. Downloaded by the user on demand and not redistributed. |

## Architectural References

| Project | License | What MLS follows |
| --- | --- | --- |
| [muxtools](https://github.com/Jaded-Encoding-Thaumaturgy/muxtools) | MPL-2.0 | ASS merge and hygiene rules: style namespacing, PlayRes, LayoutRes and ScaledBorderAndShadow parity checks, out-of-bounds shift handling and streaming-rip cleanup. Not a runtime dependency. |
| [Aegisub](https://github.com/TypesettingTools/Aegisub) | BSD-3-Clause (core) | Peak and RMS waveform display and centisecond frame-boundary rounding used by frame-boundary timing snap. Not a runtime dependency. |

Corrections are welcome. Please open an issue if an attribution or license summary is wrong.
