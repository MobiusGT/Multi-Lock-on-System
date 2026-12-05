# Glossary

Every term shown on screen in **Multi Lock-on System** has one canonical name. Use only these words in labels, buttons, menus, tooltips, settings, and error messages.

## Voice

**Calm, precise, direct.**

- Address people as "you", never "the user".
- Say "click", never "tap".
- Explain errors plainly with the next action, without blame or exclamation marks.
- Never leak code words (`entity`, `payload`, `null`, `exit code 1`, `stderr`) into visible UI copy (keep raw logs in the collapsible command log).

## Nouns

| Term | Means | Not |
| --- | --- | --- |
| Job | One video file queued for extraction, along with its audio track, preset, stage cache, and cues | task, project, item, entry |
| Queue | The ordered list of jobs waiting to run or finished in the current workspace | batch list, playlist, stack |
| Cue | One timed subtitle event with start/end milliseconds, crop image, OCR text, flags, and review state | line, entry, subtitle item, block |
| Zone | A normalized rectangular crop area where subtitles appear (`Bottom` or `Top`) | ROI, box, bounding area, crop rect |
| Exclusion Mask | A red hatched region blacked out before OCR so clocks, logos, or watermarks are ignored | ignore box, mask rect, blackout |
| Style Sample | A captured reference frame of target fansub styling used by Stage 2 to reject source hardsubs or signs | style ref, template shot, swatch |
| Show Preset | A reusable configuration bundle: source language, zones, exclusion masks, style samples, glossary, and timing rules | profile, template, config preset |
| Show Glossary | A per-show list of canonical character names, places, and terms used by OCR, translation, and cleanup | dictionary, wordlist, names list |
| Audio Track | One audio stream inside a video file (language, codec, channels) selected for speech-to-text | audio stream, channel, track ID |
| Stage | One discrete step in the extraction pipeline (Stage 1, 1.5, 2, 2.5, 3, 3.5) with its own cached output | phase, step, pass, job stage |
| Stage Cache | Saved per-stage artifacts for a job so later stages can re-run without repeating earlier work | temp dir, cache folder, checkpoint |
| Engine | A pluggable provider assigned to a pipeline stage (e.g., Apple Vision, mlx-whisper, Gemini API) | backend, driver, plugin, provider |
| Pipeline Preset | A one-click bundle of stage engines (`Max Accuracy`, `100% Local Offline`, `Fast Draft`) | mode, profile, engine bundle |
| Transcript | Time-aligned spoken audio text produced by Stage 1.5 speech-to-text (STT) | audio text, captions, STT raw |
| Romanization | Phonetic Latin-script rendering of a non-Latin transcript (e.g., Romaji, Pinyin) | phonetic text, transliteration |
| STT Translation | Context-aware English translation of the spoken audio transcript shown beside a cue | audio English, back-translation |
| Flag | A verification reason badge marking a cue for review (`OCR Mismatch`, `Missed-Line Probe`, `Dual Speaker`, `Source Hardsub / Noise`, `Unknown Term`, `STT Meaning Divergence`) | warning, issue, error tag |
| Missing-Line Probe | A frame automatically sampled where speech occurred with no overlapping Stage 1 OCR cue | gap frame, audio probe, orphan |
| Release Notes | Optional `<filename>_release_notes.md` summary logging approved translation revisions | changelog, diff report, QA log |
| Dependency | An external binary, Python environment, or local model managed under Settings > Dependencies | requirement, tool, runtime |

## Actions

| Term | Means | Not |
| --- | --- | --- |
| Add Video… | Choose one or more video files to add to the Queue | Import, Load, Open Video |
| Extract | Run the extraction pipeline for the selected job (reusing valid cached stages) | Run, Start, Process, OCR |
| Re-run from Stage… | Invalidate one stage and downstream caches, then re-run from that stage | Retry Stage, Rebuild Cache |
| Stop | Cancel the active extraction stage cleanly | Abort, Kill, Halt |
| Capture Style Sample | Save the current cropped subtitle frame as a Target Style Sample on the active Show Preset | Snapshot Style, Grab Ref |
| Verify | Mark a cue reviewed and accepted (`Return` in Flagged Review, `⌘Return` in STT Compare) | Approve, Accept, Check, Confirm |
| Mark as Noise | Exclude a false detection or baked-in source sign from exported subtitles | Ignore, Suppress, Trash |
| Split Cue | Divide one cue into two sequential cues at the midpoint | Break, Cut Cue |
| Merge with Next | Combine the selected cue with the following cue | Join, Combine |
| Copy to Editor | Replace the cue's editable OCR text with the STT Translation (logging rationale if QA tracking is on) | Use Translation, Apply STT |
| Insert Below | Append the STT Translation below the current OCR text | Append Translation |
| Test Engine | Run a 1-second connectivity/load sanity check on one stage engine | Ping, Probe, Validate |
| Install / Update | Install or upgrade a dependency (`uv`, `ffmpeg`, worker `.venv`, or local model) | Setup, Download Tool, Fetch |
| Locate… | Choose a custom binary path for `uv` or `ffmpeg` | Browse, Pick Binary |
| Export… | Write `.srt`, styled `.ass`, and optional `_release_notes.md` beside the source video or chosen folder | Save As, Generate Subs |
| Delete | Permanently remove a cue, preset, or cached model (undoable for cues/presets; confirmed for cached files) | Erase, Clear, Remove |
