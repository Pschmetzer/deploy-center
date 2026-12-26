# Video editor

Deploy Center has a small editor for video cuts made with OpenMontage. It reads an `edit_decisions.json` (the clips
with source, in, out and speed; narration; music; subtitles), plays the cut and writes your changes back into the
same file.

![The video editor: preview, buttons, the timeline with clips, subtitles, narration and music, and the list of clips](images/video-editor-dark.webp)

## Open it

- **Video Editor …** in the menu bar menu or the app's menus (⌃⌘V), or **Windows → Video editor** in the main window.
- The start page: **New cut from videos …**, **From a template** (Reel 9:16, product video 16:9, explainer 16:9),
  **Open …**, the recent cuts, and folders to look in for cuts.
- A link: `deploycenter://video?path=/Users/me/film/edit_decisions.json` (URL-encode the path).
- The terminal: `deploys video open film/edit_decisions.json`. `deploys video list --dir <folder>`,
  `show <file>` and `check <file>` read cuts without opening the app ([CLI](CLI.md)).

Opening a cut changes nothing. The file is written when you save.

A clip's source is a path (absolute, beside the cut, or up to two folders up) or an asset id from
`asset_manifest*.json` beside the cut or one folder up. A file that is not found is shown black; **Files → Find
missing files …** links it again.

**From data → A merged pull request** (start page) makes a video of one: a title card, the bullets of its description,
and a picture before and after if you choose them. The list comes from the GitHub CLI.

## Timeline

A ruler with a playhead to drag, the clips as strips of pictures, narration and music below. Drag a clip to move it,
drag its edges to trim it, pinch or use the zoom slider. A right click on a clip offers duplicate, copy, replace,
source preview, sound, picture, set aside, show over the video (and back to the main track) and delete. Markers and
the clips set aside have their own menus. A new video clip is as long as its file, a picture 3 seconds.

While many files are added, a bar says how far it is; **Cancel** there adds nothing.

## Keys

| Key | What it does |
| --- | --- |
| Space | Play or pause |
| ← / → | One picture back or on |
| Home / End | To the start or the end |
| J / K / L | Play backwards, stop, play forwards |
| I / O | Start and end of the range |
| M | Marker at the playhead |
| ⌘B | Split at the playhead |
| ⌘[ / ⌘] | Start the cut here, or end it here |
| ⌘C / ⌘X / ⌘V | Copy, cut or paste the selected clip |
| ⌘D | Duplicate the selected clip |
| ⌫ | Delete the selected clip |
| ⌘Z / ⇧⌘Z | Undo and redo |
| ⌘S | Save |

## Sound

- Per clip: volume, mute, fade in and fade out.
- Music: choose or remove it, set its volume, move cuts onto the beat.
- Narration: record it from the playhead, or have a system voice read a text.
- Ducking: the music gets quieter while narration or a clip's sound is heard.
- One loudness for the speech of all clips.

**Remove background noise** (a clip's sound settings, or for all clips under Speech → Tidy up) keeps the voice and
takes away what is behind it, music included, in the preview and the export. The video file is not changed.

## Picture

- Format: like the first clip, portrait 9:16, landscape 16:9 or square 1:1.
- Per clip: fill or fit, zoom and position (also by dragging in the preview), slow zoom, follow the face,
  brightness, contrast, saturation and warmth.
- A colour or a picture behind the people in a clip.
- Transitions: cross-fade, fade through black, slide.
- Clips over the video, with their own time and place.
- Split at scene changes.
- Safe areas of Reels, TikTok and Shorts, shown on the preview only.
- **Compare** shows the newest rendered video next to the cut.

**Colours like …** in the clip's picture settings gives a clip the brightness, contrast, warmth and saturation of
another clip, measured on a few pictures of each; it is one step to undo and the sliders show what was set.

## Subtitles

**Subtitles** are made from what is said in the cut with Apple's speech recognition. If this Mac cannot recognise the
language itself, the editor asks before it sends the sound to Apple. You can change the text and the times, pick a
style (outlined, on a box, word by word), a position (bottom, above the app overlays, middle) and a size, show them
in the video or not, and save an `.srt` file. In an upright 9:16 video they stand above the app overlays unless you
choose otherwise. **Line at the playhead** adds a
line of two seconds for words the recognition missed.

The subtitles also have a row on the timeline: click a line to go there and to it in the panel, drag it to move it, or
drag its ends to change when it starts and ends.

With the words as a transcript you can cut the selected text out of the video. **Tidy up** finds silences, and with
subtitles also fillers and repeats; you tick what to cut.

## Export

The editor exports by itself, without OpenMontage:

- MP4 in H.264 (plays everywhere), HEVC (smaller) or 720p (to send), at 24, 25, 30, 50 or 60 pictures a second
- the sound only (M4A), one picture (PNG), or a GIF of at most 15 seconds
- several formats in one go, only the range (I and O), and subtitles as an `.srt` beside it
- later: tonight or tomorrow at 22:00, or at a time you choose. Deploy Center has to be open then and the Mac awake. Scheduling saves
  the cut first.
- from the iPhone, into iCloud Drive: [Videos from the Mac](REMOTE.md#videos-from-the-mac)

**Files → Export FCPXML …** writes the cut for Final Cut Pro and DaVinci Resolve.

## Versions

- The first save keeps the file as it was as `edit_decisions.json.bak`. It is not overwritten later.
- Every save keeps the state before it in the hidden folder `.edit_decisions.json.versions` beside the cut, at most
  50. **Files → Earlier versions …** shows one; ⌘Z undoes that, Save keeps it.
- Changes you did not save are offered again if the editor ended before you saved.
- If something else changed the file in the meantime, Save asks before it replaces it.

## What is saved

Save writes the same file. Fields the editor does not know stay.

| In the file | What |
| --- | --- |
| `cuts` | The clips: source, in, out, speed, layer, transitions, `transform` |
| `audio` or `music`, `audio.narration` | Music and narration |
| `metadata.subtitles` | The subtitle lines, their style and whether they are in the picture |
| `metadata.resolution`, `metadata.fps` | Format and frame rate |
| `metadata.look` | Per clip id what OpenMontage's schema has no field for: volume, fades, colour, background, face following, end of a slow zoom, noise removal |
| `metadata.voice_level_db` | The level clip sound is brought to |
| `metadata.markers` | Markers |
| `metadata.clips_set_aside` | Clips set aside; they are not in `cuts`, so no renderer plays them |

## What OpenMontage does not render

To get OpenMontage's render of your changes, save and ask Claude to render the cut again. The editor's own export
plays everything; OpenMontage differs:

- Its ffmpeg renderer (`render_runtime: "ffmpeg"`) leaves narration and music out. The editor says so.
- It does not draw a colour or picture behind the people.
- What lies in `metadata.look` has no field in its schema.
- Background noise removal is only in this editor’s preview and export: OpenMontage and Final Cut get the original sound.
