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
| Show Preset | A reusable configuration bundle: source language, subtitle OCR language, zones, exclusion masks, style samples, glossary, and timing rules | profile, template, config preset |
| Subtitle OCR Language | Optional script and language hint on a Show Preset for Stage 1 Apple Vision OCR on burned-in subtitles and untagged bitmap tracks. Defaults to **Auto** (`English / Latin`) so spoken Japanese audio does not bias English subtitles | OCR locale, script override |
| Foreign Reference Sub | An optional foreign-language `.ass`, `.ssa`, `.srt`, or `.vtt` file attached before Stage 1 (with an optional constant **Time Offset** in `ms`) to guide hardsub OCR (**Windowed Scan** or **Exact Timing Overlay**), transfer speakers, `\i1` italics, and `\an8` top alignment onto hardsub or bitmap cues, import positioned signs, harvest Romaji `\k` karaoke, and hint repeated Latin proper nouns for that run | guide sub, reference track, timing donor |
| Auto-Estimate Offset | Check a foreign reference against visible hardsubs within ±15 seconds of **Time Offset**. In the sync warning, review the suggestion and choose **Adjust Offset** to save it. The compact **Auto-Estimate** button in Capture & Queue saves a clear match directly. | Auto-Sync, Fix Drift |
| All changes saved / Unsaved changes | Whether every edit of the open Show Preset is stored on this Mac. A field with a new value is unsaved until Return, a click elsewhere or **Save Preset** | Synced, Dirty, Draft |
| Show Glossary | A per-show list of canonical character names, places, and terms used by OCR, translation, and cleanup | dictionary, wordlist, names list |
| Audio Track | One audio stream inside a video file (language, codec, channels) selected for speech-to-text | audio stream, channel, track ID |
| Stage | One discrete step in the extraction pipeline (Stage 1, 1.5, 2, 2.5, 3, 3.5) with its own cached output | phase, step, pass, job stage |
| Stage Cache | Saved per-stage artifacts for a job so later stages can re-run without repeating earlier work | temp dir, cache folder, checkpoint |
| Engine | A pluggable provider assigned to a pipeline stage (e.g., Apple Vision, mlx-whisper, Gemini API) | backend, driver, plugin, provider |
| Pipeline Preset | A one-click bundle of stage engines (`Max Accuracy`, `100% Local Offline`, `Fast Draft`) | mode, profile, engine bundle |
| Transcript | Time-aligned spoken audio text produced by Stage 1.5 speech-to-text (STT) | audio text, captions, STT raw |
| Romanization | Phonetic Latin-script rendering of a non-Latin transcript (e.g., Romaji, Pinyin) | phonetic text, transliteration |
| Deterministic Local | The Romanizer that reads by dictionary on this Mac, with the readings of the Show Glossary for known names. **LLM Context-Aware** asks a model instead and takes longer | offline romaji, fast mode |
| Lines Without an Answer | Transcript lines that Stage 2.5 finished without, because the model left them out or garbled them in every try. **Ask Again** asks for these lines only | failed lines, errors, skipped cues |
| STT Translation | Context-aware English translation of the spoken audio transcript shown beside a cue | audio English, back-translation |
| Flag | A verification reason badge marking a cue for review (`OCR Mismatch`, `Missed-Line Probe`, `Dual Speaker`, `Source Hardsub / Noise`, `Unknown Term`, `STT Meaning Divergence`, and for OCR text `Possible Misspelling`, `Period Instead of Comma`, `Comma Instead of Period` and `Stray Punctuation`) | warning, issue, error tag |
| Near-Duplicate | One of two or more consecutive cues whose text is almost the same, so they may be one subtitle | repeat, duplicate cue, copy |
| Missing-Line Probe | A frame automatically sampled where speech occurred with no overlapping Stage 1 OCR cue | gap frame, audio probe, orphan |
| Release Notes | Optional `<filename>_release_notes.md` summary logging approved translation revisions | changelog, diff report, QA log |
| Honorifics Track | The English track that keeps honorifics such as `-san` and `-senpai`, titled `English (Honorifics)` and tagged with the language code `enm` so players list it separately from `eng` | honorific subs, second English, weeb track |
| Verified Master | An exported MKV whose staged copy passed the streams, duration, subtitle, font, chapter, timing and rendered subtitle checks before replacing any earlier master | final MKV, checked file |
| Mastering Fingerprint | The SHA-256 digest of every input that affects a master (`MasteringFingerprint` in code). A change marks the existing master `Outdated` and never invalidates a Stage Cache | export hash, checksum |
| Cue Lock | A per-cue lock on text, start or end (`CueLockFlags` in code) that batch edits, cleanup and re-runs must respect | freeze, pin, protect flag |
| Translator Note | A note attached to a cue. It exports as a top-aligned `TLNote` style line in `.ass`, goes to Release Notes, or stays internal | TL comment, annotation |
| Project File | A `.stts` file for all episodes in the workspace, the Show Presets they use and the active Sub Compare session. **Untitled Project** means no file has been chosen. **Edited** means changes need saving | database, session folder |
| Project Episodes | The toolbar menu for switching episodes in queue order and adding videos, folders, subtitles or another project | job picker |
| Project Archive | A portable single-episode `.stts` backup with a SHA-256 manifest. It leaves out source media, caches, models and credentials | backup zip, export bundle |
| PGS (`.sup`) | The Blu-ray bitmap subtitle format, read as a source and written from styled `.ass` on export | image subs, SUP rip |
| Spectral Vocal Focus | Built-in local vocal isolation that lowers background music before Stage 1.5, with no model download | denoise, vocal remover |
| Onion-Skin Verify | A translucent overlay of a reference frame or subtitle band on the video player for checking placement | ghost, overlay compare |
| Bands | The layout of Theater QC and **Frame & Subtitle** that shrinks the video slightly and shows subtitles in dark bands above and below it, clear of burned-in text | letterbox mode, black bars |
| Overlay | The layout of Theater QC and **Frame & Subtitle** that draws subtitles on the full-frame video as players do | normal mode, burned view |
| Media Offline | Shown in place of a frame when the source video of an episode is not where it was. The line can still be edited | missing file, broken link |
| Sub Review | The tab (`⌘4`) that compares every line with its audio transcripts and edits it. STT Compare until `18q`, and still `STTCompare…` in the code | STT Compare |
| Display | The menu above the lines of Sub Review: which transcripts show, **Show Speech on Signs**, **Subtitle on Video**, **Sort by Time** and **Restore … Dismissed** | View Options, Layers |
| Show Speech on Signs | A shared setting in **Display** and the View menu, on by default. Turn it off to hide Original STT, Romanized and English STT on signs. Turn it back on to see the selected transcripts again | Hide Sign STT, Sign Transcripts |
| Spectrogram | The picture of the frequencies in the sound, below the waveform of Sub Review. **Show Spectrogram** in the View menu (`⌥⌘G`) | Sonogram, Frequency View, FFT |
| Scene cut | The first frame of another shot, shown as one line through the waveform and the spectrogram | Keyframe, Shot change |
| Karaoke Style | The font, colors, outline and glow of sung text. **Save Style** keeps it for other lines and episodes | Theme |
| Lyrics, Style, Lines | The three sections below the Karaoke stage. Enter words in **Lyrics**, choose effects and edit Song Blocks in **Style**, and adjust timing in **Lines** | Pages, Modes |
| Design Preview | The loop beside the video that shows the selected line with its current effects and colors. It stays in sight as you scroll or change sections | Live Preview, Demo |
| Custom Studio | The tab in **Customize** where you can design karaoke effects from scratch or from a template and watch them in **Design Preview** | Effect builder |
| Custom Effect Recipe | One text transform, up to three particle emitters or both, for each sung syllable or a whole line. Share a recipe as JSON or save up to four together in a karaoke preset | Script |
| Customize This Preset | Opens **Customize** in **Style** with every setting of the chosen preset: colors, fill, guide, effects, transitions and scene. **Edit Effects** does it for a saved preset | Edit Preset, Fork |
| Song Track | The opening, ending or insert song being edited. Each keeps its own lyrics, timing and style. Preview and export include all timed songs | Song Block, Lane |
| Add Song | Create an **Opening**, **Ending** or **Insert Song**. Use **Song Track Actions** to rename, duplicate or delete the selected song | New Lane |
| Import from OP/ED Karaoke Cues | Take the lyrics, translation and time of an opening or ending from the lines of the episode. The badge says whether they are **Japanese**, **Romaji** or **Primary Text**, the text of the subtitle | Pull Lyrics, Sync from Cues |
| Write Timings to Cues | Give the lines that the lyrics came from their `\k` times, in one `⌘Z` step. Locked lines stay as they are | Export to Cues, Push Timing |
| Karaoke Animation | How a line of karaoke comes in and goes out, and what each syllable does while it is sung. **Edit Animation…** tries it on the video of the line, and **Apply** changes the lines in one `⌘Z` step | Effects, FX, Template |
| Entrance, Exit, Fill, Beat, Particles | Some of the parts of a Karaoke Animation under **Customize**: the start of the line, its end, how a syllable takes its color, what it does while it is sung, and the small shapes around it. Entrances, exits and beats have sliders for **Intensity** and **Speed**, particles for **Density** and **Size** | Intro, Outro, Highlight, Sparks, Emitter |
| Whole Line, Choreography | How a whole line of karaoke comes in and leaves: two effects, each with **Direction**, **Pace**, **Moves As** and **Order**. **Leave the Same Way** uses one for both. A Song Block can have one for all of its lines | Macro FX, Staging |
| Lead-In, Lead-Out | The time in which a line of karaoke can be seen before and after its own times. It is shorter when the next line is close | Preline, Postline, Preroll |
| Browse Transitions… | Choose **Enters With** or **Leaves With**, then browse by genre or search all 16 groups by name, keyword or number (`T1`–`T101`). **Transitions Pack** and **Stylized Transitions** contain 20 presets each that pair an entry with an exit | |
| Line Entry, Exit & Handoff | 127 ways for a line to come in and leave, including **Hyper Energy Beam Sweep**, **Balloon Float & Pop**, **Velvet Curtain & Spotlights** and **Serif Title Card**, and the **Handoff** to the next line. They take the place of the effects under **Whole Line** | Macro Transition, Stage FX |
| Handoff, Knock Off, Slash into Pieces | What the next line does to this one when both have a handoff and little time lies between them: **Classic** (**Knock Off** in eight directions or **Slash into Pieces**), 12 **Motion & Physics** handoffs (such as **Baton Pass**, **Shared Letters**, **Zipper** and **Orbit Swap**), or 10 **Stylized & Dramatic** handoffs (such as **Clap Swap**, **Equal Trade**, **Worldline Shift** and **Purifying Arrow**). **Longest Gap** says how close they have to be | Collision, Kill Transition |
| Paired Track Counter-FX | What Romaji and Japanese that are sung together do against each other: **Swap the Colors**, and **Counter-Pan** to different sides. A track that is alone stands still | Mirror Mode, Dual Track |
| Lines Take Turns | Every other line of a song comes from the other side, or has a row of its own | Alternating, Odd/Even, Dual-Row |
| Translations Follow | The translation of a sung line comes and goes with it, in the same way or softly | Paired Sync, Mirror |
| Chorus Line | A line of a Song Block with the star. It has the choreography under **Chorus** and not the one under **Song** | Override, Highlight Line |
| Gradient | Two to five colors across the sung letters, their outline, both, or the letters that come next, in one of six directions. **Flip Direction** turns it around, **Flowing Colors** lets the colors run through the letters, and **Follow Movement** keeps them on letters that move. Twelve palettes start it, and **Ultra** makes the one from top to bottom smoother | Color Ramp, Blend |
| Pop & Return | What a syllable does as it is sung before it goes back to its place: a pop, a spring, a tilt or a squash. A Karaoke Animation has one of the seven, next to its beats | Bounce Mode, Impact |
| Glow Outline | Sung syllables lose their inside and keep glowing edges until the line ends. There are five kinds | Hollow Mode, Neon Stroke |
| Transition Details | Choose a beam color, emitter and sweep, a blade color, **Mirror-Seam Flip** or **Cockpit Horizon**. Balloons have **Pop Together** and **Balloon Strings**, cards have **Tarot** or **Playing Cards**, and the stage has a **Show** and **Encore Confetti**. Settings apply to entry and exit when both use the same transition | Transition parameters |
| Signature Kinetics | 45 effects for lines and syllables in **3D & Camera**, **Ghosts**, **Outline & Impact**, **Particles & Emblems**, **Mecha, Cyber & Anime** and **Elements, Balloons & Creative**. A Karaoke Animation can have several. Their presets are under **Signature FX** and **Elements & Stage** in the Library | Advanced FX, Pro Effects |
| Elemental Force, Element, Style | A signature effect with eight elements, and four styles for each of them: fire, water, lightning, wind, ice, earth, nature, and light and void. Another **Element** starts with its first **Style** | Magic, Power, Skill |
| Balloon Inflate & Pop | Each syllable swells into a balloon and bursts in one of three ways. With **Pop & Vanish** nothing of it stays, and with **Inflate, Pop & Color Reveal** the word is there in its sung color | Bubble, Explode |
| Pop-Off & Fall | Sung letters come off the line and move away. Choose **What Leaves** (**Letters Leave** by default, or **Copy Leaves** to keep the line below) and **How It Moves** (**Arc Drop**, **Straight Down**, **Wind**, **Shrink & Tumble**, **3D Flip** or **Float Up**). **Pieces** says what leaves together | Detach, Gravity, Shatter |
| Backdrop (Karaoke) | A shape or a light behind each sung syllable, below all text. It has sliders for **Size**, **Opacity** and **Speed** | Background, Slot 5, Layer 0 |
| Icon (Karaoke) | A picture in up to 12 colors, in place of the bouncing ball, the particles or the shape behind a syllable. **Choose Icon…** has those of the app and your own, and **Import…** takes a PNG, WebP, JPEG or SVG file | Sprite, Asset |
| My Icons | The icons that you imported. They stay on this Mac, and a preset that uses one has a copy of it | Library, Assets |
| Smooth Shapes, Pixel Sprite | How **Import Custom Icon** draws a picture: with smooth outlines, or with every pixel as a sharp square | Vectorize, Trace, 8-Bit Mode |
| Push Syllables Down | The guide of **Bouncing Ball** presses each syllable down as it lands, and the syllable springs back. **Squash & Stretch**, **Spin**, **Impact Flash** and **Catch Wobble** are next to it | Interactive Mode, Physics |
| Optical Hitbox | The guide of **Bouncing Ball** lands on what is drawn of each letter, so it goes further down to an “a” than to an “h”. **Contact Offset** leaves a gap of up to 8 pixels, or lets it sink in by up to 4 | Collision, Bounding Box |
| Part (Icon) | A named piece of a guide, such as its outline, with a color of its own. **Reset Colors** gives all of them the colors that the icon came with | Layer Tint, Sublayer |
| Guide Icon | **None**, **Classic Ball**, or a picture in place of the bouncing ball. Independent of **Syllable Fill**. Clicking **None** or clicking the active guide tile again turns the bouncing guide off completely | Ball Sprite, Guide Picker |
| Guide Movement | How the ball or icon travels between syllables. Choose **Classic Hop**, one of 16 paths in **General Motion** or one of 16 in **Action & Stylized**. **Staircase** follows the voice pitch when available and uses a repeating tune otherwise. | Motion Style, Path Mode |
| Line Scene | One picture behind a whole line of karaoke that follows its syllables, such as **City Skyline Dusk** or **Cockpit Indicator Lamps**. There are six **Stage Backdrops** and six **Living Scenes**, with **Intensity** and **Density** | Background, Set, Scenery |
| Foreground Accents | Small lights of a **Living Scene** near the edges of the picture. They are above the text and never cover it | Overlay, Foreground Layer |
| Guide Track | One of 95 optional vector tracks or trails behind the moving guide across 10 categories (browsable via the grouped menu or **Browse Trails…** search popover), with **Track Width**, **Track Opacity**, and **Track Color** | Bounce Path, Ribbon Mode |
| Bounce Impact | What jumps out of the point where the guide of **Bouncing Ball** touches a syllable, one of 25 in the groups **Explosions & Action**, **Flowers & Nature**, **Cute, Romance & Idol** and **Fantasy & Ink**. **Trigger** says on which landings: **Every Syllable**, **Held Syllables Only** or **Audio Beat Peaks**. **Intensity** and **Colors** are next to it | Hit Effect, Collision FX |
| Butterfly Flutter-Drop | The guide flies from syllable to syllable like a butterfly and beats its wings. In a **Three-Butterfly Swarm** two smaller ones follow, and with **Scatter Sung Syllables & Pollen** the letters come off once they were sung | Swarm Mode, Wing Flap |
| 360° Rotate-Down | A syllable, or all of a line, turns once around while it falls and is gone. **Cartwheel**, **Somersault** and **Spiral Drift** are its ways, and with **After the Line** all syllables wait for the last one | Spin Out, Drop Exit |
| Food & Animal FX | 13 themed impact effects (6 **Food FX** and 7 **Animal FX**) with deterministic varied silhouettes, **Intensity**, **Density**, and customizable primary/accent colors | Culinary FX, Critter FX |
| Themed Pack FX | 16 thematic karaoke effects across **Music & Instruments FX**, **Festival & Matsuri FX**, **Space, Sky & Weather FX**, and **Gaming & Tabletop FX**, with deterministic varied silhouettes, **Intensity**, **Density**, and customizable primary/accent colors | Theme FX, Pack Effects |
| Sung Effects, Browse Sung FX… | 128 karaoke effects in eleven genres (**Battle**, **Mecha & Cyber**, **Magical & Shoujo**, **Comedy**, **Horror & Supernatural**, **Old Japan**, **Stage, Game & Everyday**, **Shonen & Action**, **Mecha & Sci-Fi**, **Magic & Fantasy**, and **Mood, Drama & Comedy**). Most play around each syllable while it is sung. The ones marked **Whole Line** are drawn once behind all texts of a line, together with its **Line Scene**. Search by name or by number from `e1` through `e128`. The **Sung FX Pack** and **Stylized Sung FX** shelves each have 20 presets | Syllable VFX, Batch 1 Effects |
| Search Presets, Search Effects, Search All Icons | Press ⌘F and enter a name, mood or description. **Customize** groups matches by what they change. Searching icons looks in every category, including **My Icons** | Keyword Lookup |
| Themed Packs, Iconic VFX | Compact filter menus in the Karaoke **Library** grouping the 4 Music/Matsuri/Space/Gaming categories (**Themed Packs**) and the 4 Mecha/Aura/Sweep/Cut categories (**Iconic VFX**) | Theme Filters, Iconic Menu |
| Guide Packs | Six thematic bounce-guide icon packs (**Warriors**, **Mecha**, **Magical**, **Yokai & Gothic**, **School & Summer**, and **Sports & Travel**) in **Choose Icon…** and the matching **Guide Packs** shelf of showcase presets in the Karaoke **Library** | Icon Packs, Batch 1 Guides |
| Stylized Guides | Expanded Music/Tabletop, Food Treats, Aquatic & Wildlife, and 56 stylized bounce-guide icons (`G91`–`G186`) grouped in **Choose Icon…** (including **Stylized Gear & Masks**, **Stylized Keepsakes & Gadgets**, and **Stylized Vehicles & Curios**) with the matching **Stylized Guides** shelf of 16 showcase presets in the Karaoke **Library** | Batch 2 Guides, Iconic Props |
| Varied, Uniform | Whether the shapes of an effect take turns between several drawings, or are the same on every syllable. **Shuffle Seed** deals them in another order, which every export then has | Random, Noise |
| Preset (Karaoke) | A finished look in the **Library** of a Karaoke Animation: effects and colors under one name, such as **Crystal Halo**. **Theme** groups the categories and **Mood** narrows the results. **Custom** has your own | Effect Pack, Theme |
| Pack | Some of your own presets with one name for all of them. A pack has a shelf of its own under **Custom** and goes into one file | Collection, Bundle |
| Manage Packs… | In **Presets**, turn bundled or user packs on or off, review a file before installing it or delete a user pack. Existing lines keep their effects. | Pack store |
| `.mlspack` file | Bounce guides, guide movements, trails and Custom Studio recipes you can share. **Export Pack…** uses the filename as the pack name. | Preset archive |
| Pack Guides… | In the Guide Icon row, browse thumbnails from enabled packs. Choose an icon to turn on the bouncing guide, then change the color of each named part. | External icons |
| Pack Movements…, Pack Trails…, Add from Pack… | Find effects in enabled packs by name, code or theme. **Add from Pack…** adds an editable recipe in **Custom Studio**. | External effects |
| `.gatx` file | One karaoke preset or a pack for other people, from **Export as .gatx…**. **Import .gatx…** shows what is in it before anything is kept | Preset JSON, Theme File |
| Favorites, Recently Applied | **Favorites** shows presets you starred. **Recently Applied** filters to the last twelve presets applied to lines or songs, also listed under **Recently Used** | Pinned, History |
| Combination | Several effects under one name, such as **Pop & Hop**. **Save** keeps your own for every episode, and **Duplicate** and **Delete** manage them. It is under **Custom** in the Library | Macro |
| Light, Medium, Heavy FX | The badge of a preset: how much a player has to draw for a usual line. Light is one or two events, Heavy FX more than 80 | Low, High, Performance |
| Heavy styling may stutter in video players | The banner in the Customizer for a line of more than 1,500 events, with their rough number. **Dismiss** hides it until the app quits. It never blocks an effect, the preview or Export | Too many effects, Limit reached, Performance warning |
| Own Colors | The lines keep the colors of their Karaoke Style. A palette or a color of your own replaces them with **Apply** | Default, Reset Colors |
| Song Block | A whole song with its lyrics and its effect in one entry on the Karaoke page. Sub Review shows it as one badge: name, lyric lines, `fx` rows and layers. **Import Karaoke .ass…** and **Make Song Block** add one | Karaoke Group, Track |
| Template | A Lua script that draws a song as Aegisub does, imported or built in: **Sparkle Trail**, **Hearts and Petals**, **Starburst Pop**, **Character Spin-In**. It belongs to a Song Block, never to a single line | Macro, Script, Preset |
| Vocalist | One voice of a Song Block with a font, colors and effects or a template of its own: a character of the Character Sheet or a slot such as **Vocalist A**, **Backing** or **Chorus** | Singer Profile, Actor, Track |
| Together | What a lyric looks like that several vocalists sing: **Colors of All** or **Style of the Chorus** | Unison Mode, Blend |
| Signs | `♦ ♥ ♠ ♣ ●` in front of what each vocalist sings, so nobody has to tell the colors apart | Symbols, Markers |
| Rows for Duets | Lyrics that are sung at the same time get a row each | Lanes, Tracks |
| Draw Song / Draw Again | Write the `fx` rows of a song in the looks of its vocalists. Until then the video shows the old ones | Render, Generate |
| Check Contrast on This Frame | Compare the brightness of each vocalist with the video behind the lyrics, without color | Accessibility Check |
| Place on Video | A frame around the lyrics on the preview. Drag it to move the whole song, and the handle beside it for the space between its rows | Position Mode, Transform |
| fx rows | The lines that a template drew. They are counted and never listed | Generated Lines, Effects |
| Re-Apply Template | Draw the `fx` rows of this song again after a change of its lyrics or colors. **Re-Apply Needed** says when. Nothing starts it but you | Refresh, Regenerate |
| Reconstruct Editable Lyrics | Read the lyrics and syllables of a song back that came with finished `fx` rows only | Recover, Extract |
| Carry to Other Episodes… | Copy a Song Block to where the same lyrics are in other episodes of the Show Preset, with an offset for each | Sync, Propagate |
| Syllable Fill | How a syllable takes its color: at once (`\k`), as a sweep (`\kf`), with its outline (`\ko`), as a vertical gradient, with a second glow, or lit up and fading back. Independent of **Bouncing Guide**. The first three are **Tag Style** on the Karaoke page. A line always has one, so removing it goes back to **Instant** | Karaoke Mode |
| Click again to remove it | Help and VoiceOver hint for a selected karaoke effect, icon, preset or search result. A second click turns it off | Deselect, Toggle Off |
| Click again to reset to … | Help and VoiceOver hint for a selected setting. Names the default, such as **Instant** for Syllable Fill or **Arc Drop** for **How It Moves** in Pop-Off | Remove effect |
| Subtitle on Video | Draws the styled subtitle or karaoke of the line over the live video of Sub Review, and the song over the one of the Karaoke page. Turn it off for a source with burned-in text | Overlay, Caption Preview |
| Reset | Shown on the video of Sub Review only while it is zoomed or moved: back to the whole picture. Pinch or scroll to zoom, drag to move | Fit, 100%, Zoom Out |
| Detailed | The Sub Review view with every cue as a card of four layers | 4-Layer Cards, card view, List |
| Compact | The Sub Review view with every cue as a table row of two lines | Compact Split Table, split view, List |
| Gallery | The Sub Review view with the video at one line, its text to edit and a filmstrip of every cue | carousel, slideshow, viewer |
| Classic | The Sub Review view with the video, the waveform and the editor of one line above a dense list of every cue. Both dividers can be dragged, and `Return` or a click on the text edits it in its row | Aegisub mode, workspace, 3-pane view |
| Time / Frames | The two ways Sub Review shows and edits when a line is on screen, chosen once for all of its views | Timecode mode, SMPTE |
| F 2001 → 2064 · 64f | The first and the last frame that show a line, and how many frames that is. Frames count from 0 | end frame excluded, duration in ms |
| 23.976 CFR / 23.976 VFR | The frame rate of the video: the same for every frame, or an average because it varies | fps mode |
| Frame & Subtitle | The sheet behind the picture of a line in Sub Review: its video, paused at the line, and its text to edit. **Overlay** or **Bands** says where the subtitle shows | lightbox, preview, full frame |
| Sign | On-screen text, found by the extraction or tagged with **Mark as Sign** | caption, typeset line |
| Season OP / ED | An opening or ending range marked in one episode and saved with its Show Preset, with its lyric lines, for the rest of the season | song cluster, intro marker |
| Songs | The section in **Presets & Glossary** that holds every opening and ending of a show (`OP1`, `ED2`, etc.): title, episode range, Japanese/Romaji/English lyrics, timed lines, saved karaoke timing and effects, Song Blocks, audio signatures, and chapter `.ass` templates | themes library, OP/ED vault |
| Series | A season saved with its Show Preset: the show, its openings and endings, its episode files and the decisions about its names. Optional, and never needed for a single video | season wizard, collection, folder |
| OP1 / ED2 | The numbered opening or ending of an episode, from MyAnimeList’s episode ranges or chosen by hand. With only one it is **OP** or **ED** | theme slot, song index |
| Source: eng / Source: enm | Which English track is true to burned-in or bitmap subtitles: `enm` when the source keeps honorifics, `eng` when it has none | honorifics match, accuracy |
| Light Scan / Deep Scan | Auto-Detect Zones on one frame every 10 s, or on every frame. **Default Scan** reads one frame per second | quick scan, full scan |
| `mls-cli` | The command-line tool inside the app bundle for offline QC, export, archive checks and the CC0 sample. It never calls AI | CLI app, terminal mode |
| Dependency | An external binary, Python environment, or local model managed under Settings > Dependencies | requirement, tool, runtime |
| Vision + Text | A local model that reads subtitle pictures and also works as a Local LLM. It is listed once, with this badge | Multimodal, VLM |
| (Not Installed) | A saved local model that is no longer on this Mac. The choice stays until another model is picked | Missing, Invalid |
| GPU Wired Cap | How much memory macOS lets the GPU keep in use (`iogpu.wired_limit_mb`, 0 is the macOS default). Experimental Mode raises it only while a job needs it | VRAM limit, Metal hack |
| Rooftop Signal | The bundled, 100% original CC0 offline sample episode with bilingual MOSS `[S01]`/`[S02]` cues, Character Sheet profiles, flagged QC lines, and a timed Romaji + Japanese Karaoke Song Block | tutorial video, demo file |
| MLS Field Guide | The searchable 6-chapter in-app guide (**Help ▸ MLS Field Guide**) with workspace quick-jumps and live keyboard shortcuts synced with `KeyboardShortcutsCatalog` | help docs, wiki, manual |

## Actions

| Term | Means | Not |
| --- | --- | --- |
| New Project / Open Project… | Start fresh (`⌘N`) or replace the workspace from a verified `.stts` file (`⌥⌘O`) | Clear Queue, Add Video |
| Save Project / Save Project As… | Save the whole workspace (`⌘S`) or choose another project file (`⇧⌘S`) | Export, Save Preset |
| Keep Current Show Presets / Replace With Project’s Show Presets | The choice of Open Project when a Show Preset on this Mac differs from the one in the file. Nothing changes before it | Merge, Overwrite, Sync |
| Import Project… | Add independent copies of all episodes in a `.stts` file (`⇧⌘I`) | Open Project, Replace |
| Previous Episode / Next Episode | Switch episodes on the current tab (`⌃⌘[` / `⌃⌘]`) | Previous Cue, Next Cue |
| Import Subtitles as Episode… | Add a subtitle file as a new episode without replacing any lines | Replace Lines |
| Add Video… | Choose one or more video files to add to the Queue | Import, Load, Open Video |
| Extract | Run the extraction pipeline for the selected job (reusing valid cached stages) | Run, Start, Process, OCR |
| Re-run from Stage… | Invalidate one stage and downstream caches, then re-run from that stage | Retry Stage, Rebuild Cache |
| Ready | The bottom bar when there are no jobs or failures to review | Idle |
| Stop | Cancel the indicated job or remove a waiting episode from this run. Other jobs continue | Abort, Kill, Halt |
| Details | Read the full message for a failed job in the bottom bar | Dump, Trace |
| Dismiss | Clear a failure from the bottom bar after reviewing it | Clear All |
| Pause After Stage | Finish the active extraction stage and pause before the next stage begins so you can inspect results or **Resume** later | Soft Stop, Breakpoint |
| Clean Orphans | Remove abandoned temporary files, stale completed checkpoints, and orphaned job folders under `Cache/` without touching `Projects/` or source media | Purge Cache, Wipe Temp |
| MOSS [Sxx] Speaker Mapping | Link canonical `[S01]`, `[S02]`, … diarization tags to Character Sheet entries or custom names across unlocked cues and Song Block vocalists in one `⌘Z` step while preserving raw `[Sxx]` tags for re-mapping | Speaker Rename, Tag Replace |
| Pre-Export & Karaoke QC Gate | Unified export check for Karaoke events per line (a warning above 1,500, an error above 5,000), `\blur <= 10`, zero animated vector `\clip(m …)` in `\t(…)`, strict font attachments (`allowSystemFontFallback: false`), single-row overlaps, empty/zero-duration cues, unresolved `[Sxx]` tags, and out-of-order timestamps | Export Linter, Sanity Check |
| Vocal Separation Shootout… | Benchmark selected vocal separation models (including native Core ML **SubRoformer** and MLX RoFormer models) on a 30-second clip with instant A/B audition | Stem Benchmark, Vocal Compare |
| New Preset… / Rename… | Name a new Show Preset, or give one a new name. The name field above the editor renames it too. One that is still called **New Show Preset** takes the title of its anime with the first import | Add Profile, Edit Title |
| Save Preset | Store every open edit of the Show Preset at once (`⌥⌘S`). The button reads **Saved** when nothing is open | Apply, Commit |
| Install Models… / Open Dependencies… | Go to Settings > Dependencies, to the models for this role | Get Models, Download |
| Copy Details / Open Log | On an error banner: copy the error with its stage, model and last log lines, or open its log | Report Bug, Debug Info |
| Open Logs Folder / Copy Diagnostic Report | In Help and Settings: show `app.log` and `worker.log`, or copy the app version, chosen engines and the end of both logs, without API keys | Export Logs, Support Bundle |
| Welcome to Multi-Lock-on System… / Reset Onboarding Tips | In Help and the Command Palette: replay the first-launch Welcome Sheet, or reset Welcome state and contextual `TipKit` hints so they can appear again | Restart Tutorial, Clear Tips |
| Copy Command | Copy the Terminal command that sets the GPU Wired Cap by hand | Run in Terminal |
| Reset to Default (0) | Give the GPU Wired Cap back to macOS. Asks for an administrator | Undo, Turn Off |
| Capture Style Sample | Save the current cropped subtitle frame as a Target Style Sample on the active Show Preset | Snapshot Style, Grab Ref |
| Verify | Mark a cue reviewed and accepted (`Return` in Flagged Review, `⌘Return` in Sub Review) | Approve, Accept, Check, Confirm |
| Mark as Noise | Exclude a false detection or baked-in source sign from exported subtitles. With a linked Show Preset, also from new episodes | Ignore, Suppress, Trash |
| Show Noise | The texts of a Show Preset, such as a channel logo, that new episodes auto-ignore | Blocklist, Noise Memory, Filter Rules |
| Split Cue | Divide one cue into two sequential cues at the midpoint | Break, Cut Cue |
| Combine with Next | Keep the selected cue's text, extend its end time through the next cue in its zone, and remove that next cue. In Sub Review the next cue is the row below. In Sub Compare it joins the text of both Master rows | Join, Merge |
| Move Up / Move Down | Change a line's place in the Sub Review list, like dragging its handle. Times never change. **Sort by Time** puts every line back | Reorder, Shift |
| Mark as Sign | Tag a cue as on-screen text with a **Sign Comment**. It shows a magenta **Sign** badge and exports with a plain `sign` style in `.ass`. **Top** only says where a line sits, and its help adds `\an8` | Typeset Tag, Label |
| OP / ED / Karaoke | Tag a line of Sub Review as part of the opening or ending, and as sung text. The badge reads **Opening Karaoke**, **Opening Translation**, **Ending Karaoke**, **Ending Translation** or **Karaoke**. OP is indigo, ED pink and Karaoke teal everywhere. Outside of **Detailed** it is **OP** or **ED** and a microphone. The lines join the Signs & Songs track | Song Line, Lyrics Tag |
| Fix / Fix Formatting | Correct punctuation and spacing in one line, or in every line with an open warning. Words never change, and locked text stays | Auto-Fix Hygiene, Clean Up, Normalize |
| Dismiss warning | Hide a punctuation warning in Sub Review and Pre-Export Subtitle QC. **Restore … Dismissed** shows it again | Ignore, Mute |
| Add “…” to Glossary | Save an underlined word in the Show Glossary of the active Show Preset, so it is never underlined again | Learn Spelling, Ignore Word |
| Replace with “…” | Write a listed name instead of a word that comes close to it, in this cue only. It is a suggestion in Flagged Review, and nothing changes without a click | Did You Mean, Auto-Correct |
| Replace All “…” (N lines) | Correct one misspelling in every unlocked line of the episode in one `⌘Z` step, except in karaoke. Shown when it occurs more than once | Fix Everywhere |
| Next Mismatch | Jump to the next line whose speech means something else (`⌥⌘↓`) | Next Conflict, Next Error |
| Combine Selected Lines | Join every cue picked with `⇧`-click or `⌘`-click. In Sub Review the button above the list or the Gallery is **Combine Selected**. It keeps the first line's text, lasts to the end of the last one, and leaves the lines between alone | Join Lines, Merge Cues |
| Delete Selected Lines | The red trash button beside **Combine Selected**. Locked lines stay, and one `⌘Z` restores the others | Remove All, Bulk Delete |
| Combine Near-Duplicates | Combine every group of Near-Duplicates in one `⌘Z` step | Deduplicate, Clean Up |
| Mark Selected as OP / ED | Save the selected cues' range and text as the season's opening or ending | Tag Intro, Set Song |
| Apply Season OP / ED | Put the season's marked opening or ending into another episode: its chapter and lyrics, never a locked cue | Sync Song, Copy Intro |
| New Series… / Edit Series… | Open the one sheet that finds a show, imports its cast, openings and endings, and lists its episode files. **Save Series** queues nothing, **Save & Queue** adds the checked episodes | Season Wizard, Setup Assistant |
| Apply Season OP/ED… | In Sub Review, put the clean lines of another episode’s tagged opening or ending into this one, and move its start. **Auto-Apply Season OP/ED** does it after an extraction when the song is clearly there | Copy Lyrics, Sync Song |
| Save to Songs… | On the Karaoke page or in Sub Review, save this episode’s opening or ending (lyrics, lines, cue tags, automatic audio signature when episode audio is available, and optional karaoke timing, effects, and Song Block) into the show’s **Songs** library. Shows a diff preview before overwriting an occupied slot | Store Theme, Push Song |
| Add Audio | Inline action on a song in **Presets & Glossary → Songs** without an audio signature to capture coarse + fine (`<= 10 ms`) audio recognition data from the active episode or a chosen media/audio file | Capture Fingerprint, Record Signature |
| Apply Automatically | Per-song karaoke switch in **Songs** (off by default). When on alongside **Auto-Apply Season OP/ED**, high-confidence **Exact** audio matches automatically apply the song’s saved karaoke bundle; when off, the confirmation banner offers **Add Karaoke** instead | Auto Karaoke, Auto FX |
| Fix OP/ED… | In Sub Review or **Songs**, match a show song by audio first (`Exact` <= 10 ms or `Approximate`), then lyrics, then chapter; preview matched lines, omitted sections on shortened versions, and untouched lines, adjust start offset, optionally include saved karaoke (**With Karaoke**, off by default), and apply in one `⌘Z` step | Repair Theme, Sync OP/ED |
| Use “…” / Keep Both | Decide once per series how a name is spelled when the subtitles and the cast differ. It changes the Glossary, the Character Sheet and every unlocked line, or nothing | Resolve Conflict, Ignore |
| Find & Replace… | Open the sheet that corrects a word in `eng`, `enm` or both across the episode or season. **Replace All** never changes a locked cue | Search and Replace, Bulk Edit |
| Also save to Season OCR Memory | Keep a replacement as a rule marked **Automatic**, which corrects the same misreading in later episodes | Learn, Remember Fix |
| Import from AniList / MAL… | Add an anime's characters to the Character Sheet and Show Glossary from a link or title | Scrape, Sync Cast |
| Set Start / Set End | Start the line at the frame that the video shows, or end it with that frame. `[` and `]` | Mark In, Mark Out |
| Timing Tools | The menu with the tools below, beside the editor of Sub Review, above a selection and in the Cue menu | Utilities, Actions |
| Find Scene Cuts | Read the video once with FFmpeg and keep its scene cuts | Detect Keyframes |
| Snap to Cut | Trim one line to the scene cuts shown by its amber scissors badge. **Start +2f** means the line starts two frames before a cut. **End +3f** means it runs three frames past a cut. The badge shows crossings of one to five frames. | Snap to Scene Cuts (batch action), Fix Keyframe |
| Snap to Scene Cuts | Move the start and end of the lines to a scene cut close by, in one `⌘Z` step. Lines with locked timing stay and are counted | Magnet, Align to Keyframes |
| Split Cue at Playhead | Start a new cue at the frame that the video shows | Cut Here |
| Shift Times… | Move the selected lines by milliseconds or by frames of the video | Offset, Nudge All |
| Auto-Time Syllables | Find when each syllable is sung, with a model on this Mac. Nothing starts it but you | Auto-Karaoke, Sync, Align |
| Align from Playhead | In the **Auto-Time Syllables** menu, time unlocked lines that end after the playhead, including the current line | Resume Alignment |
| Align from Here | In **Retry Timing**, time this Karaoke line and all unlocked lines after it | Restart at Line |
| Expand Bounds & Retry | When singing falls outside a cue, use up to 350 ms of free space on each side and time the line again in one `⌘Z` step | Grow Cue |
| Sung Reading | How a syllable is pronounced for forced alignment. The waveform button edits it without changing the displayed lyrics, Romaji, ruby or ASS text | Phonetic Override |
| Retry Timing | Compact per-line menu on Karaoke lines and Sub Review cues: **Retry Line**, **Retry with MMS 300M Karaoke** / **Retry with Qwen3 ForcedAligner**, and **Retry on Isolated Vocals** / **Retry on Raw Mix** without changing saved global Karaoke Pipeline settings | Re-Align, Override Timing |
| Retry Failed Lines | One-click action on the Karaoke timing warning banner that re-runs syllable alignment only for lines that failed or were flagged suspect in the last run | Retry All Errors |
| Suspect Lines | Compact jump bar (**Previous**, **Next Suspect**, **Mark Reviewed**) in Karaoke **Lines** and Sub Review for line-level **Overlap** and **Suspect** flags (failed alignment, low confidence, collapsed syllables, or a single low-confidence outlier word) | Bad Lines, Confidence Highlights |
| Space Syllables Evenly | Give every syllable of the line the same time | Distribute |
| Tap Timing | Play a karaoke line and hold Space while each syllable is sung. A short tap lasts until the next one. **Finish Take** keeps all of it in one `⌘Z` step, and **Cancel** leaves the line as it was | Live Record, Recording Mode |
| Take | What was tapped in one go, for one line | Recording, Pass |
| Beats | Thin lines over the sound of a song at its tempo. **Detect Tempo** listens for it, **Tap Tempo** takes your clicks, and **Snap Taps to Beats** pulls a tapped syllable to a line close by | Metronome, BPM Grid |
| Pitch | The notes of the voice as a curve over the spectrogram | F0, Melody Line |
| Follow the Sound | Effects of a Karaoke Animation that are stronger on loud syllables (**Voice Loudness**) or on hits of the music (**Beat Accents**), with **Sensitivity**, **Floor** and **Ceiling** | Audio-Reactive, Modulation |
| Kanji Timer | Links the syllables of a timed lyric to its kanji, with their readings above them. **Link Suggestions** links all that is left | Furigana Editor, Ruby Mode |
| Split Syllable / Merge with Next / Merge with Previous | In the menu of a syllable below the waveform. The line keeps its length. A click plays the syllable, and dragging its divider moves where the next one starts | Cut, Join |
| Split Line Here / Split Line Before / Merge with Next Karaoke Line | Make two karaoke lines of one before a syllable, or one of two. Every syllable stays at its time | Cut Line, Join Lines |
| Add Lead-Ins | Start karaoke lines a little earlier with an empty `\k`, as far as there is room. The syllables stay at their times | Pad, Preroll |
| Convert Frame Rate… | Move karaoke to a video with another speed, such as 25 to 23.976 fps: lines, syllables and the times in tags together | Resync, Stretch, FPS Fix |
| Import Lyrics (.lrc)… / Export LRC… / Export Enhanced LRC… | Lyrics with a time for each line, or for each word too | Lyrics Sync |
| Karaoke Pipeline | The steps in **Engines & Pipeline** that prepare the sound of songs for **Auto-Time Syllables**. Each one can be off | Song Mode, 2nd Pipeline |
| Refine Timing with Kugiri (Stage B) | Optional switch in **Karaoke Pipeline**. Refines MMS-300M syllable starts and held note endings on the raw mix with a ~20 MB MLX model. Off by default and unavailable for Qwen3 | Auto-Refine, Kugiri Aligner |
| Step 4 — Fine-Timing Refinement | **Karaoke Models** group for the optional Kugiri model. Its weights are for non-commercial use only. When unavailable, syllables keep their MMS-300M timings | Required Step, Vocal Cleanup |
| Detect Held Note Endings | Switch in **Karaoke Pipeline**, off by default. Follows the last note of each line in the sound until it ends, for up to 1.2 seconds and never past the cue or into the next line | Sustain Mode, Tail Detection |
| Retry Weak Lines on Isolated Vocals | Switch in **Karaoke Pipeline**, off by default. Aligns on the raw mix, then tries only weak lines again on their isolated voice and keeps the better result. Needs a vocal separator other than SubRoformer | Hybrid Mode, Blend |
| Lane | Who sings a line of karaoke: **Single Lane**, **Vocalist A**, **Vocalist B** or **Harmony**, picked in the header of the line. Lines in two different lanes may overlap: each lane is aligned on its own and gets its own row on the video | Voice Track, Part, Channel |
| Raw mix / Dry vocals | The sound of a song as it is, and its voice alone without instruments and echo | Original, Stem, Acapella |
| Remove Karaoke Timing | Show the line without karaoke again. Its text stays | Clear Tags |
| Snap to Frames | Move the start and the end of a line inward to whole frames, so it never shows on a neighboring one. With several lines selected it is one `⌘Z` step | Quantize, Align |
| Delete this line | The red trash button in Theater QC's open line editor, the Gallery and **Frame & Subtitle**, which go on with the next line. One click, `⌘Z` restores it, and locked lines stay | Remove Cue, Hide Line |
| Copy to Editor | Replace the cue's editable OCR text with the STT Translation (logging rationale if QA tracking is on) | Use Translation, Apply STT |
| Insert Below | Append the STT Translation below the current OCR text | Append Translation |
| Test Engine | Run a 1-second connectivity/load sanity check on one stage engine | Ping, Probe, Validate |
| Install / Update | Install or upgrade a dependency (`uv`, `ffmpeg`, worker `.venv`, or local model) | Setup, Download Tool, Fetch |
| Locate… | Choose a custom binary path for `uv` or `ffmpeg` | Browse, Pick Binary |
| Clear … | Empty one workspace after a confirmation: **Clear Queue**, **Clear Bitmap Session**, **Clear Cues**, **Clear STT Results**, **Clear Drafts**, **Clear Comparison**, **Clear Timing Queue**, **Clear Karaoke**, **Clear Custom Entries**, **Clear QC Notes**. The button always names what it clears. **Clear All** in Sub Review offers two: the entire workspace for a new project, or the STT audio results only. It says how many lines go, how many of them are locked, and how many belong to episodes that are no longer in the Queue | Reset, Wipe, Empty |
| Clean Copy | Leave hidden review comments out of an `.ass` export. Each Show Preset remembers this choice. Existing quality, sign and Romaji notes stay | Strip All Comments |
| Import Subtitles… | Open an existing `.ass`, `.ssa`, `.srt`, or `.vtt` file in Sub Review as a new episode without requiring a video, replace the open episode's lines in one `⌘Z` step, or compare it in Sub Compare | Load Subs, Round-Trip Sync |
| Fill from Foreign Sub | One-click single-line action in Sub Review on cues with an attached foreign reference line (including empty or truncated OCR reads) that translates the foreign line via `S-081` in one `⌘Z` step while respecting text locks | Rescue Line, Auto-Translate Cue |
| Export… | Write `.srt`, styled `.ass`, and optional `_release_notes.md` beside the source video or chosen folder | Save As, Generate Subs |
| Delete | Permanently remove a cue, preset, or cached model (undoable for cues/presets; confirmed for cached files) | Erase, Clear, Remove |
