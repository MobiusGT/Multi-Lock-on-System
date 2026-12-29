# File Map: Worker

`worker/src/multi_lock_on_system_worker/`: Python, managed with `uv`. Back to the [index](../FILE-MAP.md). ⚠ marks a file of 1,000 lines or more: read it by symbol or line range, never whole.

| Area | Files |
| --- | --- |
| Requests and safety | `main.py` ⚠ (`handle_request()`), `protocol.py` (`CueBatchTimer`, monotonic progress), `credentials.py`, `provider_http.py`, `safety.py` (`confined_directory()` and `trusted_roots()` for every output folder, `private_copy()`), `diagnostics.py` (logging), `rate_limit.py`, `telemetry.py`, `run_manifest.py` (`checkpointed()` checks the output folder of a stage), `prompts.py` |
| Models and memory | `mlx_vlm_session.py`, `mlx_lm_session.py` (chat templates, `reply_text`, `log_invalid_answer`), `memory.py` (`configure_mlx_memory_policy()`, `mlx_to_numpy_float32()`), `model_download.py` (revision, allowed files and SHA-256), `gemini.py` (cached Gemini clients) |
| Speech | `stage15_stt.py` ⚠, `stt_reconcile.py`, `speaker_stitcher.py` ⚠, `vocal_isolation.py` ⚠, `bs_roformer.py`, `selective_reextract.py` |
| Pictures and bitmaps | `stage2_ocr.py` ⚠, `raw_sign_ocr.py` ⚠, `contact_sheet.py`, `dvd_bitmap.py` ⚠, `pgs_bitmap.py` |
| Karaoke fine timing | `kugiri_refiner.py` (`load_kugiri_checkpoint`, `compute_log_mel_24k`, `syllable_tokens`, `JointModel`, `predict_as_set`, `window_median`, `least_error`, `decode_line`), `karaoke.py` ⚠ (`_project_ssl`, `_KugiriStage` with `cue_cut` and `finish_cues` for batches, `_run_syllable_job`). Local [Kugiri reference](../reference/kugiri_mlx_refiner.md) |
| Text and AI commands | `stage25_enrich.py` (`parse_enrichment`, partial retries), `stage35_qa.py`, `line_polish.py`, `ai_draft.py`, `subtitle_translator.py`, `glossary_extractor.py`, `chapter_generator.py`, `conflict_judge.py`, `hepburn.py` (`glossary_readings`, `segment_syllables` preserves punctuation and Latin joiners), `honorifics.py`, `karaoke.py` ⚠ (line and whole-song alignment, overlapping MMS windows in `_run_mms_encoder_log_probs`, cue boundary evidence in `ctc_forced_align_syllables`, short MMS cue retry in `_align_line`, lanes of a song in `_align_whole_song_mms`, local refinement of each lane in `_align_song_lane_mms`, `detect_held_note_release`, weak lines on isolated vocals in `_isolate_weak_lines`) |
| Mastering | `font_mastering.py`, `frame_timing.py`, `ass_hygiene.py` |

## Tests: `worker/tests/`

`test_x.py` checks file `x.py`. These have another name: `test_asr_guardrails`, `test_gemma4_ocr`, `test_milestone21q_whole_song_mms`, `test_milestone21v_confinement_and_safety` (folders, private copies, AI Draft answers, memory after errors), `test_milestone22c_karaoke_alignment` (frame grid, single-pass parity and padded spans), `test_milestone22d_karaoke_wave2` (local refinement, held notes, weak-line retry), `test_milestone22i_kugiri_mlx` (synthetic checkpoints, fractional decoding, shared MMS passes, full-cut cues, lanes and fallback), `test_milestone22e_duet_lanes` (lanes of whole songs, checks of the request), `test_milestone22b_safety` (the output folder of each command, copies that fail), `test_mlx_memory_policy`, `test_mlx_speech_models`, `test_token_optimizations`, `test_v130_mlx_audio_pipeline`, `test_vocal_isolation_and_reextract`, `test_worker_package`, `test_worker_reliability`.
