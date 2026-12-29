import CoreGraphics

/// Standard layout metrics on the 4 pt grid for windows, columns, sheets, and cards.
enum LayoutMetric {
    static let sidebarMin: CGFloat = 200
    static let sidebarIdeal: CGFloat = 220
    static let sidebarMax: CGFloat = 240

    static let inspectorMin: CGFloat = 240
    static let inspectorIdeal: CGFloat = 280
    static let inspectorMax: CGFloat = 340

    static let settingsWidth: CGFloat = 520
    static let settingsMaxHeight: CGFloat = 640

    nonisolated static let activityBarHeight: CGFloat = 32
    static let windowMinWidth: CGFloat = 880
    static let windowMinHeight: CGFloat = 560
    static let windowDefaultWidth: CGFloat = 1160
    static let windowDefaultHeight: CGFloat = 760

    /// Pages narrower than this wrap their control rows. The smallest window leaves a page about 640 pt.
    nonisolated static let compactPageWidth: CGFloat = 880
    /// Width the compact Sub Compare player keeps for the controls beside its video.
    static let compactPlayerControlsWidth: CGFloat = 420
    static let reviewListMinWidth: CGFloat = 260

    static let sheetCompact: CGFloat = 360
    static let sheetRegular: CGFloat = 480
    static let sheetWide: CGFloat = 640
    /// The New Series sheet: the show beside its episodes. It fits the smallest window.
    static let sheetSeries: CGFloat = 832
    static let sheetSeriesShowWidth: CGFloat = 336
    /// 19g: a preset of the karaoke library, at least. Two fit beside the video of its sheet.
    static let karaokeCardWidth: CGFloat = 168
    /// Room for transport, the section picker and the first gallery rows below the stage picture.
    static let karaokeStageReserve: CGFloat = 240
    static let karaokeCompactStageHeight: CGFloat = 600
    /// Leave the first row's labels and bottom border above the Activity Bar at 880 × 560.
    static let karaokeStripHeight: CGFloat = 92
    /// Bounded card lists in popovers and sheets.
    static let karaokeCardsHeight: CGFloat = 320
    /// The dark backdrop that shows a preset where there is no video.
    static let karaokeStage = CGSize(width: 384, height: 216)
    /// 20n-QA2: the video at the top of the Karaoke page, the row while there is none, and the least that the tools beside it keep.
    static let karaokeLiveVideoHeight: CGFloat = 288
    static let karaokeEmptyStageHeight: CGFloat = 240
    static let karaokeStageToolsWidth: CGFloat = 272
    /// 20n-QA2: the picture of an effect beside its name. It has the shape of the card pictures.
    nonisolated static let karaokeOptionPicture = CGSize(width: 128, height: 36)
    static let karaokeGroupPictureWidth: CGFloat = 96
    /// 19l: of a picture and of its icon, next to each other.
    static let iconPreviewHeight: CGFloat = 168
    static let sheetSeriesContentHeight: CGFloat = 288

    /// Click target of an icon-only button in a row.
    static let rowActionSize: CGFloat = 32
    /// As tall as the row of filters that the bar for several selected lines covers.
    static let selectionBarHeight: CGFloat = 32
    /// A dragged row scrolls the list while the pointer is this close to its top or bottom edge.
    static let dragScrollEdge: CGFloat = 48

    /// 18h: a typical card and table row of STT Compare. A line that was never in sight counts with it, until its height is known.
    static let compareCardHeight: CGFloat = 272
    static let compareRowHeight: CGFloat = 64
    /// 18i: the columns of the table: the number, time and sound of a line in two rows, the text with all its buttons in one row
    /// below it, and the least that the transcripts keep of the room. A narrower table has the buttons in two rows.
    nonisolated static let comparePlaceWidth: CGFloat = 196
    nonisolated static let compareEditorWidth: CGFloat = 452
    nonisolated static let compareTranscriptsWidth: CGFloat = 180
    /// The mini **Copy** button beside the translation.
    nonisolated static let compareCopyWidth: CGFloat = 39 // grid: ok width of the native button
    nonisolated static let compareNarrowPlaceWidth: CGFloat = 156
    nonisolated static let compareNarrowEditorWidth: CGFloat = 236

    /// 18o: from here on, **Time | Frames** has the frame rate of the episode beside it.
    static let sttHeaderRoomyWidth: CGFloat = 800
    /// 18o: from here on, the controls below a video have room for `F 2001 / 34512`.
    static let frameCountWidth: CGFloat = 312

    /// 18p: what a line is, as symbols: a `LineMarkPill`, and the larger `LineMarkToggle` that can be clicked.
    static let markWidth: CGFloat = 20
    static let markHeight: CGFloat = 16
    static let markToggleWidth: CGFloat = 28
    static let markToggleHeight: CGFloat = 20
    /// Between the scores and approvals in a row of **Compact**, which are as tall as their small text.
    static let markToggleRowHeight: CGFloat = 17

    /// 18m: one line in the list of **Classic**, and its columns.
    static let classicRowHeight: CGFloat = 28
    static let classicNumberWidth: CGFloat = 36
    static let classicTimeWidth: CGFloat = 80
    static let classicTagsWidth: CGFloat = 132
    /// An editor pane lower than this has smaller buttons and text, so all of its parts stay in sight.
    static let classicRoomyEditorHeight: CGFloat = 284
    static let classicTimeFieldWidth: CGFloat = 72
    /// 19d: the spectrogram below the filters of Sub Review. In **Classic** it shares the pane of the waveform.
    static let spectrogramHeight: CGFloat = 80
    /// 18o: six digits, enough for a film at 60 frames per second.
    static let frameFieldWidth: CGFloat = 52

    /// STT Compare's gallery and frame sheet: the editor beside or below the frame, and the pictures of the filmstrip.
    static let stageEditorMinWidth: CGFloat = 264
    static let stageEditorMaxWidth: CGFloat = 400
    static let stageEditorHeight: CGFloat = 272
    /// 18k: what a notice about the episode adds to the editor when the line has everything it can have, and the width that the
    /// editor then has in a low page. There, a 4:3 video also leaves room for the number and times below it.
    static let stageNoticeHeight: CGFloat = 52
    static let stageNoticeEditorWidth: CGFloat = 312
    /// 18h: with less than this, the parts of the editor move closer together. A full line needs that much with the usual spaces.
    static let stageEditorRoomyHeight: CGFloat = 328
    /// 18h: the editor in the frame sheet for a line with everything it can have, beside the frame and as a strip below it.
    /// Lines that need less keep this much, so the frame has the same size from one line to the next.
    nonisolated static let frameEditorHeight: CGFloat = 272
    nonisolated static let frameStripHeight: CGFloat = 140
    static let filmstripPictureHeight: CGFloat = 56
    /// The pictures with the numbers below them.
    static let filmstripHeight: CGFloat = 80
    /// The pictures grow this much when the video leaves room below it. That is the least height of the transcripts with the space
    /// above them, so either of the two always fills the room.
    static let filmstripMaxGrowth: CGFloat = 84
    /// The controls under the gallery's video with the space above them.
    static let galleryTransportHeight: CGFloat = Space.sm + Space.xxl
    /// The number and times of the line under the video with the space above them.
    static let galleryCaptionHeight: CGFloat = Space.sm + Space.xxl

    static let previewWellHeight: CGFloat = 152
    static let previewSidebarWidth: CGFloat = 128
    /// Theater QC letterbox bands hold two lines at the minimum window size.
    nonisolated static let theaterBandMinHeight: CGFloat = 52
    nonisolated static let theaterBandMaxHeight: CGFloat = 96
    /// First row of the Theater QC top bar when the window has no buttons to line up with.
    static let theaterTitleRowHeight: CGFloat = 32
    static let theaterBarButtonHeight: CGFloat = 28
    static let videoCanvasMaxHeight: CGFloat = 312
    /// Sub Compare keeps this much height for its rows, enough for one full row of track candidates.
    static let subCompareRowsMinHeight: CGFloat = 200
    /// Least height of the player and timeline region, which scrolls when it cannot show everything.
    static let subCompareMediaMinHeight: CGFloat = 96
    /// Video heights for the compact player, where the video sits beside its controls.
    static let compactVideoMinHeight: CGFloat = 96
    static let compactVideoMaxHeight: CGFloat = 224
    /// Everything in the compact Sub Compare media region except the video itself.
    static let subCompareCompactChromeHeight: CGFloat = 248
    /// Sub Compare media region heights with the full-width player.
    static let subCompareStackedPlayerHeight: CGFloat = 404
    static let subCompareWaveformHeight: CGFloat = 120
    static let subCompareTimelineHeight: CGFloat = 88
    static let styleSampleThumbWidth: CGFloat = 200
    static let styleSampleThumbHeight: CGFloat = 44
    static let styleSamplePopoverWidth: CGFloat = 420
    static let presetListWidth: CGFloat = 256
    static let glossaryCategoryWidth: CGFloat = 120
    static let logViewerHeight: CGFloat = 160
    static let iconPreviewSize: CGFloat = 64
}
