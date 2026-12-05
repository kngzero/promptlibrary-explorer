# PromptLibrary Explorer v2: views and screens

Every screen in the v2 beta, grouped by how it appears. Source paths are relative to `PromptLibraryExplorer/Views/`.

**How screens appear**
- **Windows** are separate macOS windows.
- **Pages** replace the content and details columns of the main window. The sidebar stays, and the browser keeps running underneath, so it comes back exactly as it was.
- **Overlays** cover the whole main window.
- **Sheets** slide down over the main window.

## 1. Windows

| Screen | What it is | Source |
|---|---|---|
| **Main window** | Three columns: the sidebar, the content browser and the details panel, under a context title bar. | `MainWindow/MainContentView.swift` |
| **Settings** (⌘,) | A fixed sidebar of pages in three groups, with the selected page on the right. Section 7 lists the pages. | `Settings/SettingsView.swift` |
| **Sign in to Art Official** | Laid out like the website's login: the mark, "Log in", Google, then email and password, with a password-reset form. Closes itself once you're signed in. | `OnlineLibrary/ArtOfficialSignInView.swift` |
| **Slideshow** | Borderless and full screen, with the Dock and menu bar hidden. Plays the listing as slides; videos play inline and move on when they end. Has captions and controls that hide automatically. Keys: ← →, Space, Esc. | `Viewing/SlideshowWindow.swift`, `SlideshowModel.swift` |
| **Full-screen video** | Borderless and full screen. Plays the lightbox's video from the same moment, with the transport bar at the bottom. The bar and pointer hide after a few seconds of no mouse movement. Keys: Space, ← → (5 s), J K L, `,` `.`, F or Esc to leave. | `Shared/VideoFullScreen.swift` |

## 2. Main window parts

| Part | What it is | Source |
|---|---|---|
| **Title bar** | The app icon and name in the centre, and tools on the right that change with the task. Browsing shows Open Folder, New Folder and Undo/Redo. With files selected (rating) it shows stars, Pick, Reject and a label menu. Editing shows the editor's tools. Pages that have their own header show nothing. | `MainWindow/TitlebarIdentityView.swift`, `TitlebarContextTools.swift` |
| **Sidebar** | Sections: Favorites, Art Official (Online Library and its sources), Recent, Smart Folders, Collections, Tags, Folders (the file tree, with a filter field), and the Inbox (once a watched folder exists). The account card sits at the bottom. | `Sidebar/FileTreeView.swift` and the other files in `Sidebar/` |
| **Account card** | Initials, name, plan with its colour dot, and credits. Its menu has Refresh, Plans and Credits on the Web, Settings, Appearance and Sign Out. When signed out it offers Sign in. | `Sidebar/OnlineLibrarySidebarSection.swift` |
| **Section bar** | Sits on top of the browser. Row 1: back and forward, the folder title (click it for the enclosing folders, or drop files on it), a chip for the current collection, smart folder or listing, and search with its Search Mode menu. Row 2: All / Images / Videos / Audio, Filters and Sort. | `Content/BrowserHeaderView.swift`, `BrowserMenus.swift`, `BrowserSearchField.swift` |
| **Content browser** | The listing as a grid or a list. It shows group headers, version stacks, and badges for rating, flag, label, cloud, edited and video length. Hovering a video tile scrubs through it. Drag and drop work, and there is an empty state. | `Content/ContentBrowserView.swift`, `FileListView.swift`, `ContentBrowserSupport.swift` |
| **Status bar** | Item counts, the indexing status (which opens a popover), the Grid / List switch and the thumbnail size slider. | `Content/ContentBrowserView.swift` (`ContentStatusBarView`), `Shared/VisualIndexStatusItem.swift` |
| **Details panel** | For the selected file: a preview (with player for video and audio), file name and facts, then cards. The cards are Tools, Rating & Tags, Generation Info, Prompt, Dominant Colours, Histogram, Stack, Recognised Text, Suggested Tags and File Info. Mood and Story files get a document card instead. Selecting several files shows the batch view. | `Detail/MetadataPanelView.swift`, `ToolsDetailCard.swift`, `GenerationInfoGrid.swift`, `ArtOfficialDocumentDetailView.swift`, `Stacks/ImageAnalysisDetailsSection.swift` |
| **Context menu** | Right-click on a tile or row: open, cull (flag, label, rating), tags, collections, prompt tools, stacks, edit, video tools, export and cloud items. | `Content/ContentItemContextMenu.swift` and the menu-item views it includes |
| **First run** | Shown when no folder is open: Open Folder, the welcome tour, three suggested starting actions, recent folders, and a drop target for a folder. | `Features/FirstRunView.swift` |

## 3. Pages over the browser

| Page | What it is | Source |
|---|---|---|
| **Online Library** | Your generations from app.artofficial.world for the source picked in the sidebar (all, Favorites, Unsorted, Hidden or a web folder). A thumbnail grid plus a details column with a preview and cards. Read-only: you can select and download. | `OnlineLibrary/OnlineLibraryPageView.swift` |
| **Similar Images** | Groups of near-identical images on the left; the selected group large and side by side on the right. For looking only: nothing is marked as best, and nothing can be deleted. | `SimilarImages/SimilarImagesPageView.swift`, `SimilarComparisonView.swift` |
| **Compare Images** | 2–4 panes with zoom and pan kept in sync, or an A/B wipe between two. Double-click switches between Fit and 100 %. For looking only. | `Compare/ComparePageView.swift`, `CompareCanvasView.swift` |
| **Edit Image** | Crop & Rotate, and Adjust, with a canvas and an inspector on the right. The tools sit in the title bar. Done saves an editing recipe; the file on disk never changes. Cancel or Esc throws the changes away. | `Editor/EditorPageView.swift`, `EditorCanvasView.swift`, `EditorInspectorView.swift` |
| **Trim Video / Audio** | The player fills the page, with in and out handles over a frame strip (or a waveform for audio). Exports MP4, GIF or M4A. Keys: I and O set the in and out points. | `Media/MediaTrimPage.swift` |
| **Timeline** | Files by year, month and day, newest first. Section headers stay pinned while you scroll, and a month-density scrubber runs down the right edge. Double-click opens the lightbox. | `Timeline/MapTimelinePageView.swift`, `TimelineContentView.swift` |
| **Map** | Geotagged files as clusters, each badge showing the newest thumbnail and a count. A side strip lists a cluster's files, and Show in Browser lists them in the browser. | `Map/MapPageContentView.swift` |

## 4. Overlays

| Overlay | What it is | Source |
|---|---|---|
| **Lightbox** | The file large on black with ‹ › arrows, and a details sidebar of cards with actions. What floats over the media depends on the file. Images get the zoom bar (zoom and hand tool), the loupe and multi-image thumbnails. Video gets the transport bar. Mood and Story files get a step bar. Culling mode adds a HUD. | `Lightbox/LightboxView.swift`, `Viewing/LightboxViewingOverlays.swift` |
| **Video transport bar** (in both lightboxes and full screen) | A rounded bar with: go to start, play reverse, stop, play, go to end, loop. Pressing ▶ or ◀ again doubles the speed; ⌥-click halves it. Then the time, scrubber and length, volume (click for its slider and mute button), Picture in Picture and full screen. | `Shared/VideoTransportBar.swift` |
| **Online Library lightbox** | The same layout for an online item, read-only. | `OnlineLibrary/OnlineLibraryLightbox.swift` |
| **Command palette** (⌘K) | Quick filtering, navigation, actions, file results and Help topics. | `Shared/CommandPaletteView.swift` |
| **Tips** | Small contextual cards with "Got it", an optional action and "Don't Show Tips". | `Onboarding/OnboardingTipViews.swift` |
| **Toast** | Brief confirmation messages. | `Shared/ToastView.swift` |
| **Send to Mood / Story progress** | A floating capsule shown while the file is being built. | `Detail/ArtOfficialDocumentDetailView.swift` |

## 5. Sheets

| Sheet | What it is | Source |
|---|---|---|
| **Welcome tour** | Short, paged and skippable. Opens on first launch and from Help ▸ Welcome Tour. | `Onboarding/WelcomeTourView.swift` |
| **Help** | A searchable reference to every feature. "Show Me" runs the command it describes. | `Help/HelpView.swift` |
| **Export** | Pick or edit a preset, preview the output, then run it with progress and cancel. | `Features/ExportSheetView.swift`, `ExportPresetEditorView.swift` |
| **Contact sheet** | Lays out the selection or a collection as a multi-page PDF, with a preview of the first page. | `Features/ContactSheetView.swift` |
| **Batch rename** | Renames the selection (or the whole listing) from a template. | `Features/BatchRenameView.swift` |
| **Library search** | Searches prompts across the whole library. | `Features/LibrarySearchView.swift` |
| **Similar prompts** | Clusters of near-identical prompts in the listing. | `Features/SimilarPromptsView.swift` |
| **Snippets** | Reusable prompt fragments. | `Features/SnippetsView.swift` |
| **Prompt builder** | Builds a prompt from text, snippets and library phrases, with weights, a negative prompt and parameters. Copy it, save it as a snippet, or send it to a generator. | `Prompts/PromptBuilderView.swift` |
| **Prompt lineage** | Related files as a chain, oldest first, each step's prompt diffed against the one before. | `Prompts/PromptLineageView.swift` |
| **Prompt statistics** | Top words and phrases, model use over time, sampler, steps and CFG, rating by model, and files per day. | `Prompts/PromptStatisticsView.swift` |
| **Send to generator** | Re-run in ComfyUI, or send to A1111/Forge, with options, progress and the result. | `Prompts/GeneratorSendView.swift` |
| **Prompt diff** | Two files' prompts side by side, with changed words highlighted. | `Comparison/PromptDiffView.swift` |
| **.aoe comparison** | Two .aoe files side by side, with changed words highlighted. | `Comparison/AoeComparisonView.swift` |
| **Metadata editor** | Edits the metadata embedded in one file. | `Detail/MetadataEditorView.swift` |
| **Batch metadata editor** | Writes metadata into several selected images at once. | `Detail/BatchMetadataEditorView.swift` |
| **Smart folder editor** | Rules for a smart folder: tags, rating, colour, type and so on. | `SmartFolder/SmartFolderEditorView.swift` |
| **Folder statistics** | What the current folder contains. | `Settings/FolderStatisticsView.swift` |
| **Apply suggested tags** | Each selected image with its suggested tags and a checkbox per tag. Nothing is applied until you confirm. | `Stacks/ApplySuggestedTagsSheet.swift` |
| **Ingest log** | The last 200 ingest events. | `Ingest/IngestLogView.swift` |
| **Ingest source editor** | Opened from Settings ▸ Ingest: which new files count, and what happens to them. | `Ingest/IngestSourceEditorView.swift` |

## 6. Popovers and menus

| Item | What it is | Source |
|---|---|---|
| **Filters** | Clear All Filters, minimum rating, flag, colour, label and hidden file types. | `Content/BrowserMenus.swift` |
| **Sort** | Common sort choices, plus Group By and More Sort Options. | `Content/BrowserHeaderView.swift`, `BrowserMenus.swift` |
| **Colour filter** | 1–3 colours (swatches, hex or the system colour picker) and a tolerance. | `Shared/ColorSearchViews.swift` |
| **Tag creator** | Makes a new tag. | `Shared/TagViews.swift` |
| **Indexing popover** | Progress for the visual index and the text index, with Pause, Resume and Stop, plus the Inbox line. | `Shared/VisualIndexStatusItem.swift` |

## 7. Settings pages

| Group | Page | What it holds |
|---|---|---|
| General | **Appearance** | System, dark or light theme. |
| General | **Art Official** | Sign-in, plan and credits, the online library's backup folder and cache, and Beta ▸ import curation from v1. |
| General | **Integrations** | Spotlight, Shortcuts and the URL scheme, and cloud placeholders. |
| Library | **Filters** | Visible file types and the minimum rating. |
| Library | **File Operations** | Asking before the Trash, name collisions, dragging out to other apps. |
| Library | **Export** | Managing export presets. |
| Library | **Search Index** | The library search index, the visual index, text recognition and tag suggestions. |
| Library | **Ingest** | Live folder updates, watched folders and their rules, and recent activity. |
| Library | **Generators** | Where Re-run in ComfyUI and Send to A1111/Forge go. |
| Maintenance | **Organize** | Sort the current folder into dated folders, or unsort and flatten it. |
| Maintenance | **Data** | Backups, export and import, the library data file, Finder tags and XMP sidecars. |
| Maintenance | **Storage** | Cache size, recalculating it and clearing it. |
