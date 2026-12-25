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
| [PsychoFrame](https://github.com/MobiusGT/Psycho-Frame) v0.4.2 | GPL-3.0 (`PsychoFrameDeps-gpl.xcframework`, release `deps-0.4.0`) | Sole embedded playback engine for video, audio, waveform and libass subtitle preview, disc and PGS reading, rendered subtitle checks and color sampling. The GPL-3.0 dependency flavor is compatible with AGPL-3.0 under Section 13 for FOSS releases. Proprietary builds require the LGPL PsychoFrame flavor. |
| [Lua](https://www.lua.org) 5.1.5 | MIT | Runs karaoke templates in a sandbox (`Sources/CLua51/`). The core, `base`, `table`, `string` and `math` only: `os`, `io`, `debug`, `package` and precompiled chunks are left out. `Sources/CLua51/README.md` lists the files and changes. |
| [Aegisub](https://github.com/TypesettingTools/Aegisub) `karaskel`, `kara-templater`, `utils` and `unicode` | BSD-3-Clause (`karaskel`, `kara-templater`, `utils`) and ISC (`util`, `unicode`) | `KaraokeLuaScripts.swift` holds a shorter version, adapted for MLS, so that Aegisub karaoke templates work on imported and new songs. |

### Lua 5.1.5

```text
Copyright (C) 1994-2012 Lua.org, PUC-Rio.

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in
all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.  IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
THE SOFTWARE.
```

### Aegisub karaoke scripts

`karaskel`, `kara-templater` and `utils` (`utils`: Copyright (c) 2005-2010, by the same authors):

```text
Copyright (c) 2007, 2010, Niels Martin Hansen, Rodrigo Braz Monteiro
All rights reserved.

Redistribution and use in source and binary forms, with or without modification, are permitted provided that the
following conditions are met:

  * Redistributions of source code must retain the above copyright notice, this list of conditions and the following
    disclaimer.
  * Redistributions in binary form must reproduce the above copyright notice, this list of conditions and the following
    disclaimer in the documentation and/or other materials provided with the distribution.
  * Neither the name of the Aegisub Group nor the names of its contributors may be used to endorse or promote products
    derived from this software without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES,
INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR
SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY,
WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF
THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
```

`util` and `unicode` (`unicode`: Copyright (c) 2013, Thomas Goyne):

```text
Copyright (c) 2005-2010, Niels Martin Hansen, Rodrigo Braz Monteiro
Copyright (c) 2013, Thomas Goyne <plorkyeran@aegisub.org>

Permission to use, copy, modify, and distribute this software for any purpose with or without fee is hereby granted,
provided that the above copyright notice and this permission notice appear in all copies.

THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES WITH REGARD TO THIS SOFTWARE INCLUDING ALL
IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR ANY SPECIAL, DIRECT,
INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN
ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF OR IN CONNECTION WITH THE USE OR PERFORMANCE OF
THIS SOFTWARE.
```

### Static libraries inside `deps-0.4.0` (GPL flavor)

| Project | Version | License |
| --- | --- | --- |
| [FFmpeg](https://ffmpeg.org) (libavformat, libavcodec, libavfilter, libavutil, libswscale, libswresample) | 9.1 | GPL-3.0-or-later as configured |
| [zimg](https://github.com/sekrit-twc/zimg) (libzimg) | v3.0.6 | WTFPL v2 |
| [libass](https://github.com/libass/libass) | 0.17.5 | ISC |
| [dav1d](https://code.videolan.org/videolan/dav1d) | 1.5.4 | BSD-2-Clause |
| [FreeType](https://freetype.org) | 2.15.0 | FreeType Project License |
| [FriBidi](https://github.com/fribidi/fribidi) | 1.0.17 | LGPL-2.1-or-later |
| [HarfBuzz](https://github.com/harfbuzz/harfbuzz) | 15.0.0 | Old MIT |
| [libdvdread](https://code.videolan.org/videolan/libdvdread) | 7.1.1 | GPL-2.0-or-later |
| [libdvdnav](https://code.videolan.org/videolan/libdvdnav) | 7.0.0 | GPL-2.0-or-later |

Portions of this software are copyright © 2026 The FreeType Project (https://freetype.org). All rights reserved.

PsychoFrame's [THIRD_PARTY_LICENSES.md](https://github.com/MobiusGT/Psycho-Frame/blob/v0.4.2/THIRD_PARTY_LICENSES.md) lists the source archives, checksums, patches and build scripts. MLS contains no AACS, BD+ or CSS decryption code and reads only decrypted Blu-ray folders. libdvdread may load a libdvdcss library that the user has installed separately.

## Sample Content

*MLS Sample — Rooftop Signal (CC0)* is 100% original work written for this project and dedicated to the public domain under [CC0 1.0 Universal](https://creativecommons.org/publicdomain/zero/1.0/). It contains text only. It includes no third-party media, artwork, audio or font files, and its styles name the macOS system font Helvetica Neue without embedding it.

## Worker Packages

| Project | License | Use in MLS |
| --- | --- | --- |
| [FontCollector](https://github.com/moi15moi/FontCollector) | MIT | `mastering` extra. Export font collection, glyph coverage checks and variable-font collections for MKV attachments (`font_mastering.py`). |
| [VideoTimestamps](https://github.com/moi15moi/VideoTimestamps) | MIT | `mastering` extra. Exact per-frame timestamps for frame-boundary timing snap, including variable frame rate video (`frame_timing.py`). |
| [NumPy](https://numpy.org) | BSD-3-Clause | Core worker. Image and audio math, including the built-in `spectral_vocal_focus` vocal isolation (NumPy and Python's `wave` module, no model). |
| [Pillow](https://python-pillow.org) | MIT-CMU | Core worker. Cue images and contact sheets. |
| [HTTPX](https://github.com/encode/httpx) | BSD-3-Clause | Core worker. Requests to providers and servers the user configures. |
| [openai-python](https://github.com/openai/openai-python) | Apache-2.0 | Core worker. Opt-in requests to OpenAI-compatible endpoints the user configures. |
| [cutlet](https://github.com/polm/cutlet) | MIT | `romanize` extra. Japanese romanization in ASCII Modified Hepburn without macrons (`use_foreign_spelling=False`). |
| [fugashi](https://github.com/polm/fugashi) | MIT and BSD-3-Clause | `romanize` extra. MeCab tokenizer wrapper used by cutlet. |
| [unidic-lite](https://github.com/polm/unidic-lite) | MIT (package). Bundled UniDic data: BSD-3-Clause, GPL-2.0 or LGPL-2.1 at the recipient's choice | `romanize` extra. Japanese dictionary for fugashi and cutlet. |
| [pykakasi](https://codeberg.org/miurahr/pykakasi) | GPL-3.0-or-later | `romanize` extra. Fallback Japanese readings. |
| [pypinyin](https://github.com/mozillazg/python-pinyin) | MIT | `romanize` extra. Chinese romanization. |
| [korean-romanizer](https://github.com/osori/korean-romanizer) | GPL-3.0 | `romanize` extra. Korean romanization. |
| [pysubs2](https://github.com/tkarabela/pysubs2) | MIT | Core worker. Reading and writing subtitle files. |
| [google-genai](https://github.com/googleapis/python-genai) | Apache-2.0 | Core worker. Opt-in Gemini requests when the user saves a Gemini API key. |
| [mlx-whisper](https://github.com/ml-explore/mlx-examples) | MIT | `audio` extra. Local Apple Silicon speech-to-text for Stage 1.5. |
| [mlx-vlm](https://github.com/Blaizzy/mlx-vlm) | MIT | `mlx-vlm` extra. Local Apple Silicon vision models for Stage 2. |
| [mlx-lm](https://github.com/ml-explore/mlx-lm) | MIT | `mlx-lm` extra. Local Apple Silicon language models for Stage 2.5 and Stage 3.5. |
| [haas-mlx](https://github.com/matsuurajun/haas-mlx) | See the upstream repository | `audio-haas` extra. Runs the Haas-ja speech model. |
| [Transformers](https://github.com/huggingface/transformers) and [Accelerate](https://github.com/huggingface/accelerate) | Apache-2.0 | `audio-hf` and `diarization` extras. Local speech and speaker models. |
| [PyTorch](https://pytorch.org) | BSD-3-Clause | `audio-hf` and `diarization` extras. |
| [RapidOCR](https://github.com/RapidAI/RapidOCR) | Apache-2.0 | `paddle` extra. Local OCR through ONNX Runtime. |
| [ONNX Runtime](https://github.com/microsoft/onnxruntime) | MIT | `paddle` extra. |

## External Tools

| Project | License | Use in MLS |
| --- | --- | --- |
| [FFmpeg](https://ffmpeg.org) | LGPL-2.1-or-later, or GPL-2.0-or-later for builds with GPL components | `ffmpeg` and `ffprobe` for probing, audio extraction, frame capture and the MKV mux fallback. Not bundled. |
| [MKVToolNix](https://mkvtoolnix.download) (`mkvmerge`) | GPL-2.0 | Preferred non-destructive MKV muxing with subtitle tracks, fonts and chapters. Not bundled. |
| [uv](https://github.com/astral-sh/uv) | MIT or Apache-2.0 | Creates and syncs the Python worker environment and runs the worker. Not bundled. |
| [Demucs](https://github.com/adefossez/demucs) | MIT | Optional. Used for vocal isolation only when the user has already installed `demucs`. MLS does not install or bundle it, and the tool manages its own model files. |
| [audio-separator](https://github.com/nomadkaraoke/python-audio-separator) | MIT | Optional. Used for vocal isolation only when the user has already installed `audio-separator`. MLS does not install or bundle it, and the tool manages its own model files. |

## Downloaded Models

MLS ships no model weights. Each license is the one stated on the upstream model card, so check the card before use. Models enter the local cache only when the user downloads them, and custom model IDs are the user's choice.

| Project | License | Use in MLS |
| --- | --- | --- |
| [kotoba-tech/kotoba-whisper-v2.2](https://huggingface.co/kotoba-tech/kotoba-whisper-v2.2), [mlx-community/whisper-large-v3-turbo](https://huggingface.co/mlx-community/whisper-large-v3-turbo), [litagin/anime-whisper](https://huggingface.co/litagin/anime-whisper), [jaykwok/Qwen3-ASR-1.7B-JA-Anime-Galgame-hf](https://huggingface.co/jaykwok/Qwen3-ASR-1.7B-JA-Anime-Galgame-hf), [mrjnzzz/Haas-ja-v1.0-mlx](https://huggingface.co/mrjnzzz/Haas-ja-v1.0-mlx) | As stated on each upstream model card | Optional Stage 1.5 speech-to-text. |
| [mobiusNT/Qwen3-ASR-1.7B-JA-Anime-Galgame-MLX-bf16](https://huggingface.co/mobiusNT/Qwen3-ASR-1.7B-JA-Anime-Galgame-MLX-bf16) | As stated by the upstream repository | Optional Stage 1.5 Japanese speech recognition with mlx-audio. |
| [jaykwok/MOSS-Transcribe-Diarize-JA-Anime](https://huggingface.co/jaykwok/MOSS-Transcribe-Diarize-JA-Anime) | As stated on the upstream model card | Optional Stage 1.5 transcription and speaker labels. |
| [mlx-community](https://huggingface.co/mlx-community) PaddleOCR-VL 1.8, Gemma 4 (E4B, 12B, 26B-A4B, 31B) and Qwen 3.8 27B builds | As stated on each upstream model card | Optional local Vision OCR and language models. |
| [mobiusNT/Qwen3.8-27B-Ultra-Uncensored-Heretic-Japanese-to-English-Translator-MLX-4bit](https://huggingface.co/mobiusNT/Qwen3.8-27B-Ultra-Uncensored-Heretic-Japanese-to-English-Translator-MLX-4bit), [mobiusNT/Qwen3.8-27B-Ultra-Uncensored-Heretic-Japanese-to-English-Translator-MLX-5bit](https://huggingface.co/mobiusNT/Qwen3.8-27B-Ultra-Uncensored-Heretic-Japanese-to-English-Translator-MLX-5bit), [mobiusNT/Qwen3.8-27B-Ultra-Uncensored-Heretic-Japanese-to-English-Translator-MLX-6bit](https://huggingface.co/mobiusNT/Qwen3.8-27B-Ultra-Uncensored-Heretic-Japanese-to-English-Translator-MLX-6bit), [mobiusNT/gemma-4-31B-it-uncensored-heretic-Japanese-to-English-Translator-MLX-4bit](https://huggingface.co/mobiusNT/gemma-4-31B-it-uncensored-heretic-Japanese-to-English-Translator-MLX-4bit), [mobiusNT/gemma-4-31B-it-uncensored-heretic-Japanese-to-English-Translator-MLX-5bit](https://huggingface.co/mobiusNT/gemma-4-31B-it-uncensored-heretic-Japanese-to-English-Translator-MLX-5bit) and [mobiusNT/gemma-4-31B-it-uncensored-heretic-Japanese-to-English-Translator-MLX-6bit](https://huggingface.co/mobiusNT/gemma-4-31B-it-uncensored-heretic-Japanese-to-English-Translator-MLX-6bit) | Apache-2.0 | Optional local JP→EN translation and Japanese sign OCR. MLX conversions of the fine-tunes [llmfan46/Qwen3.8-27B-Ultra-Uncensored-Heretic-Japanese-to-English-Translator](https://huggingface.co/llmfan46/Qwen3.8-27B-Ultra-Uncensored-Heretic-Japanese-to-English-Translator) and [llmfan46/gemma-4-31B-it-uncensored-heretic-Japanese-to-English-Translator](https://huggingface.co/llmfan46/gemma-4-31B-it-uncensored-heretic-Japanese-to-English-Translator), based on [Qwen/Qwen3.8-27B](https://huggingface.co/Qwen/Qwen3.8-27B) and [google/gemma-4-31B-it](https://huggingface.co/google/gemma-4-31B-it). |
| [microsoft/wavlm-base-plus-sv](https://huggingface.co/microsoft/wavlm-base-plus-sv) | As stated on the upstream model card | `diarization` extra. Speaker embeddings for matching speakers across audio chunks. Downloaded by the user on demand and not redistributed. |
| [mlx-community/mel-roformer-kim-vocal-2-mlx](https://huggingface.co/mlx-community/mel-roformer-kim-vocal-2-mlx) (MLX conversion of [KimberleyJSN/melbandroformer](https://huggingface.co/KimberleyJSN/melbandroformer), Copyright © 2025–2026 Kimberley Jensen; conversion © 2026 Xocialize) | MIT (relicensed from GPL-3.0 on 2026-04-22) | Optional Karaoke Pipeline default vocal separator (all voices, 44.1 kHz stereo) via `mlx-audio`. |
| [mobiusNT/karaoke-bs-roformer-mlx](https://huggingface.co/mobiusNT/karaoke-bs-roformer-mlx) (MLX conversion of [anvuew/karaoke_bs_roformer](https://huggingface.co/anvuew/karaoke_bs_roformer)) and [mobiusNT/dereverb-bs-roformer-mlx](https://huggingface.co/mobiusNT/dereverb-bs-roformer-mlx) (MLX conversion of [anvuew/dereverb_bs_roformer](https://huggingface.co/anvuew/dereverb_bs_roformer)) | GPL-3.0 | Optional Karaoke Pipeline lead/backing vocal separation and vocal de-reverb (44.1 kHz stereo). |
| [mobiusNT/bs-roformer-karaoke-mlx](https://huggingface.co/mobiusNT/bs-roformer-karaoke-mlx) (MLX conversion of [becruily/bs-roformer-karaoke](https://huggingface.co/becruily/bs-roformer-karaoke)) and [mobiusNT/bs-roformer-viperx-ep317-mlx-fp32](https://huggingface.co/mobiusNT/bs-roformer-viperx-ep317-mlx-fp32) (MLX conversion of `model_bs_roformer_ep_317_sdr_12.9755.ckpt` from `TRvlvr/model_repo`, config from [ZFTurbo/Music-Source-Separation-Training](https://github.com/ZFTurbo/Music-Source-Separation-Training), MIT) | As stated by each upstream model card (unspecified upstream license; no additional rights granted) | Optional Karaoke Pipeline lead/backing and idol/duet vocal separation (44.1 kHz stereo). Downloaded on demand by the user and not redistributed. |
| [mobiusNT/mms-300m-ForcedAligner-karaoke-ja-Latn-MLX-fp32](https://huggingface.co/mobiusNT/mms-300m-ForcedAligner-karaoke-ja-Latn-MLX-fp32) (MLX conversion of [NextFire/mms-300m-ForcedAligner-karaoke-ja-Latn](https://huggingface.co/NextFire/mms-300m-ForcedAligner-karaoke-ja-Latn), fine-tuned from [facebook/mms-300m](https://huggingface.co/facebook/mms-300m) on [NextFire/karaoke-mugen-timings](https://huggingface.co/datasets/NextFire/karaoke-mugen-timings)) | CC-BY-NC-SA-4.0 (fine-tune) and CC-BY-NC-4.0 (base `facebook/mms-300m`; non-commercial use only) | Optional Karaoke Pipeline default Japanese romaji syllable forced aligner (16 kHz mono, raw-mix default). Downloaded on demand by the user and not redistributed. |
| [mlx-community/Qwen3-ForcedAligner-0.6B-bf16](https://huggingface.co/mlx-community/Qwen3-ForcedAligner-0.6B-bf16) (MLX conversion of [Qwen/Qwen3-ForcedAligner-0.6B](https://huggingface.co/Qwen/Qwen3-ForcedAligner-0.6B)) | Apache-2.0 | Optional Karaoke Pipeline multilingual forced aligner (11 languages, 16 kHz mono) via `mlx-audio`. |
| [archimickey/SubRoformer](https://huggingface.co/archimickey/SubRoformer) (Copyright © 2026 ArchiMickey, [ArchiMickey/SubRoformer](https://github.com/ArchiMickey/SubRoformer), [arXiv:2611.08130](https://arxiv.org/abs/2611.08130)) | MIT (weights & Core ML artifacts). **Dataset notice:** upstream training used [MUSDB18-HQ](https://sigsep.github.io/datasets/musdb.html) (academic/non-commercial dataset terms and track-level licenses) plus internal tracks; users should review dataset terms separately for their intended use. | Optional Karaoke Pipeline 48 kHz 4-stem separator (`vocals`, `bass`, `drums`, `other`) via native Core ML (`mask.mlmodelc` + `dsp.safetensors`). |

Apple Vision, SpeechAnalyzer, Foundation Models, Translation, SoundAnalysis and Natural Language are macOS system frameworks. Their models are supplied by macOS and are not redistributed.

## Architectural References

| Project | License | What MLS follows |
| --- | --- | --- |
| [muxtools](https://github.com/Jaded-Encoding-Thaumaturgy/muxtools) | MPL-2.0 | ASS merge and hygiene rules: style namespacing, PlayRes, LayoutRes and ScaledBorderAndShadow parity checks, out-of-bounds shift handling and streaming-rip cleanup. Not a runtime dependency. |
| [Aegisub](https://github.com/TypesettingTools/Aegisub) | BSD-3-Clause (core) | Peak and RMS waveform display and centisecond frame-boundary rounding used by frame-boundary timing snap. Not a runtime dependency. Its karaoke scripts are under [Embedded](#embedded). |
| [LuaJIT](https://luajit.org) | MIT | The random number generator behind `math.random` in Aegisub, so that karaoke templates get the same numbers. Not a runtime dependency. |
| [lucidrains/BS-RoFormer](https://github.com/lucidrains/BS-RoFormer) and [ssmall256/mlx-audio-separator](https://github.com/ssmall256/mlx-audio-separator) | MIT | Reference BS-RoFormer layer structure and converted `.safetensors` key schema for the pure-MLX `bs_roformer.py` inference module. Not a runtime dependency. |

Corrections are welcome. Please open an issue if an attribution or license summary is wrong.
