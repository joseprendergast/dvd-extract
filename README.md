# DVD to Online Video

Extract videos, chapters/songs, and screenshots from old DVD discs for uploading to YouTube and other platforms.

## Why?

Old DVDs (especially custom/personalized ones like family videos, local events, music performances) contain precious content trapped in a format that's increasingly hard to play. This tool extracts everything into modern, high-quality MP4 files ready for YouTube upload.

## Requirements

- **macOS** (tested) or **Linux**
- **ffmpeg** - video processing
- **python3** - DVD chapter parsing

### Install on macOS

```bash
# Install Homebrew if needed
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"

# Install ffmpeg
brew install ffmpeg
```

### Install on Linux

```bash
sudo apt install ffmpeg python3  # Debian/Ubuntu
# or
sudo dnf install ffmpeg python3  # Fedora
```

## Quick Start

```bash
# Make the script executable
chmod +x dvd-extract.sh

# Extract a DVD
./dvd-extract.sh /path/to/DVD_FOLDER

# Or specify an output folder
./dvd-extract.sh /path/to/DVD_FOLDER /path/to/output
```

## What It Does

Given a DVD folder containing a `VIDEO_TS` directory, the script will:

1. **Detect the DVD format** (PAL 576i or NTSC 480i)
2. **Create a full combined video** (intro/menu + all content) as a single high-quality MP4
3. **Parse chapter markers** from the DVD's IFO metadata files
4. **Split into individual chapter/song files** if chapters are found
5. **Extract screenshots** (one per minute by default)

## Output Structure

```
DVD_Name_Extracted/
  DVD_Name_FULL.mp4          # Complete video (intro + all content)
  Songs/
    Chapter_01.mp4            # Individual chapter/song files
    Chapter_02.mp4
    ...
  Screenshots/
    screenshot_001.jpg        # One screenshot per minute
    screenshot_002.jpg
    ...
```

## Quality Settings

The default settings prioritize quality for archival and YouTube upload:

| Setting | Default | Description |
|---------|---------|-------------|
| CRF | 18 | Near-lossless quality (0=lossless, 23=default, 28=low) |
| Preset | slow | Better compression, slower encoding |
| Audio | 192k AAC | High-quality stereo audio |
| Deinterlacing | yadif | Removes interlacing artifacts from old DVDs |
| faststart | enabled | Optimizes MP4 for web streaming/YouTube |

You can adjust these by editing the configuration section at the top of `dvd-extract.sh`.

## How DVD Structure Works

A standard DVD-Video disc has this structure:

```
DVD_FOLDER/
  AUDIO_TS/          # Usually empty (used for DVD-Audio discs)
  VIDEO_TS/
    VIDEO_TS.IFO     # Disc-level info (menus, navigation)
    VIDEO_TS.VOB     # Disc menu video (usually tiny)
    VTS_01_0.IFO     # Title set 1 metadata (chapters, audio tracks, etc.)
    VTS_01_0.VOB     # Title set 1 menu/intro
    VTS_01_1.VOB     # Title set 1 video (part 1, up to ~1GB)
    VTS_01_2.VOB     # Title set 1 video (part 2)
    ...
    VTS_01_0.BUP     # Backup of IFO file
```

### Key Files

- **`.IFO`** files contain metadata: chapter timestamps, audio track info, subtitle info
- **`.VOB`** files contain the actual MPEG-2 video and audio multiplexed together
- **`.BUP`** files are backup copies of `.IFO` files
- VOB files are split at ~1GB boundaries (FAT32/UDF limitation)
- `VTS_XX_0.VOB` is typically the menu/intro for that title set
- `VTS_XX_1.VOB` through `VTS_XX_9.VOB` contain the main content

### Chapter Information

Chapter/program markers are stored in the IFO files as **PGC** (Program Chain) data. Each PGC contains:
- Number of **programs** (chapters)
- Number of **cells** (smallest playback units)
- A **program map** linking chapters to cells
- **Cell playback info** with BCD-encoded timestamps

The script parses this binary data to extract precise chapter start times and durations.

## Technical Details

### Video Processing Pipeline

```
DVD VOB (MPEG-2, interlaced)
  -> Concatenate all VOB parts
  -> Deinterlace (yadif)
  -> Scale with Lanczos filter
  -> Set correct aspect ratio (4:3 with SAR)
  -> Encode H.264 (CRF 18, slow preset)
  -> AAC audio (192kbps)
  -> MP4 container with faststart
  -> YouTube-ready file
```

### Chapter Splitting

Chapters are split using **stream copy** (`-c copy`) from the already-encoded MP4, which means:
- No re-encoding = no quality loss
- Extremely fast (seconds, not minutes)
- Exact same quality as the full file

## Examples

### Example: Music DVD (Mistica 1 2005)

```bash
./dvd-extract.sh "./DVD Mistica 1 2005"
```

Output:
- 1 full video (61 min, 2.1GB)
- 15 individual song chapters
- 60 screenshots

### Example: Custom quality settings

Edit the top of `dvd-extract.sh`:

```bash
CRF=23              # Smaller file size, still good quality
PRESET="medium"      # Faster encoding
AUDIO_BITRATE="128k" # Adequate for most content
```

### Example: Using a different ffmpeg path

```bash
FFMPEG=/usr/local/bin/ffmpeg ./dvd-extract.sh /path/to/dvd
```

## Troubleshooting

### "ffmpeg not found"
Install ffmpeg using the instructions above for your OS.

### "No VTS IFO files found"
Make sure you're pointing to the DVD root folder (the one containing `VIDEO_TS/`), not `VIDEO_TS/` itself.

### "Could not parse chapters"
Some DVDs don't have chapter markers. The full video will still be extracted, but individual song files won't be created.

### Large output files
DVD content at CRF 18 produces high-quality but large files. For smaller files, increase the CRF value (e.g., CRF 23) in the script configuration.

### Interlacing artifacts (combing)
The script applies deinterlacing by default using `yadif`. If you still see artifacts, the source may have unusual interlacing patterns.

## YouTube Upload Tips

1. **Title**: Use descriptive titles for each chapter/song
2. **Thumbnail**: Use one of the extracted screenshots
3. **Playlist**: Create a playlist for all chapters from the same DVD
4. **Description**: Include chapter timestamps if uploading the full video:
   ```
   0:00 Intro
   0:30 Chapter 1 - Song Name
   2:32 Chapter 2 - Song Name
   ...
   ```
5. **Quality**: YouTube re-encodes everything, so uploading at CRF 18 gives YouTube the best source to work with

## License

MIT - Use freely for personal and commercial purposes.
