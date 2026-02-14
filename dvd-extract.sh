#!/bin/bash
#
# DVD to Online Video Extractor
# Extracts videos, chapters/songs, and screenshots from DVD VIDEO_TS folders
# Optimized for YouTube upload (H.264 + AAC, faststart)
#
# Usage:
#   ./dvd-extract.sh /path/to/DVD_FOLDER [output_folder]
#
# Requirements: ffmpeg, python3
#
# The DVD_FOLDER should contain a VIDEO_TS directory with .VOB, .IFO files.
# If no output folder is specified, creates one next to the DVD folder.

set -euo pipefail

# ──────────────────────────────────────────────────────────────────────
# Configuration - adjust these for your needs
# ──────────────────────────────────────────────────────────────────────
CRF=18                    # Quality: 0=lossless, 18=near-lossless, 23=default, 28=low
PRESET="slow"             # Encoding speed: ultrafast, fast, medium, slow, veryslow
AUDIO_BITRATE="192k"      # Audio quality: 128k, 192k, 256k, 320k
SCREENSHOT_INTERVAL=60    # Seconds between screenshots
FFMPEG="${FFMPEG:-ffmpeg}" # Path to ffmpeg (auto-detected if in PATH)
FFPROBE="${FFPROBE:-ffprobe}"

# ──────────────────────────────────────────────────────────────────────
# Color output
# ──────────────────────────────────────────────────────────────────────
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

log_info()  { echo -e "${BLUE}[INFO]${NC} $1"; }
log_ok()    { echo -e "${GREEN}[OK]${NC} $1"; }
log_warn()  { echo -e "${YELLOW}[WARN]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1"; }

# ──────────────────────────────────────────────────────────────────────
# Dependency check
# ──────────────────────────────────────────────────────────────────────
check_dependencies() {
    # Try common paths if not in PATH
    if ! command -v "$FFMPEG" &>/dev/null; then
        for path in /opt/homebrew/bin/ffmpeg /usr/local/bin/ffmpeg; do
            if [ -x "$path" ]; then
                FFMPEG="$path"
                FFPROBE="${path%ffmpeg}ffprobe"
                break
            fi
        done
    fi

    if ! command -v "$FFMPEG" &>/dev/null && [ ! -x "$FFMPEG" ]; then
        log_error "ffmpeg not found. Install with: brew install ffmpeg"
        exit 1
    fi

    if ! command -v python3 &>/dev/null; then
        log_error "python3 not found. Required for chapter parsing."
        exit 1
    fi

    log_ok "ffmpeg found: $FFMPEG"
    log_ok "python3 found: $(which python3)"
}

# ──────────────────────────────────────────────────────────────────────
# Parse DVD IFO to extract chapter timestamps
# Returns lines like: chapter_number start_seconds duration_seconds
# ──────────────────────────────────────────────────────────────────────
parse_chapters() {
    local ifo_path="$1"
    python3 << PYEOF
import struct, sys

def bcd(b):
    return ((b >> 4) & 0x0F) * 10 + (b & 0x0F)

with open("$ifo_path", 'rb') as f:
    data = f.read()

pgcit_sector = struct.unpack('>I', data[0xCC:0xD0])[0]
off = pgcit_sector * 2048

if off + 8 > len(data):
    sys.exit(1)

num_pgcs = struct.unpack('>H', data[off:off+2])[0]
if num_pgcs < 1:
    sys.exit(1)

# Read first PGC (main program chain)
entry_off = off + 8
pgc_ptr = struct.unpack('>I', data[entry_off+4:entry_off+8])[0]
pgc_abs = off + pgc_ptr

num_programs = data[pgc_abs + 2]
num_cells = data[pgc_abs + 3]

if num_programs == 0 or num_cells == 0:
    sys.exit(1)

# Program map and cell playback offsets
pgm_map_off = struct.unpack('>H', data[pgc_abs+0xE6:pgc_abs+0xE8])[0]
cell_pb_off = struct.unpack('>H', data[pgc_abs+0xE8:pgc_abs+0xEA])[0]

# Read program start cells
program_starts = []
for p in range(num_programs):
    program_starts.append(data[pgc_abs + pgm_map_off + p])

# Read cell durations
cumulative = 0.0
cell_cumulative = []
cell_durations = []
for c in range(num_cells):
    cb_off = pgc_abs + cell_pb_off + c * 24
    ct = data[cb_off+4:cb_off+8]
    ch, cm, cs = bcd(ct[0]), bcd(ct[1]), bcd(ct[2])
    fps_flag = (ct[3] >> 6) & 0x03
    cf = bcd(ct[3] & 0x3F)
    fps = 25 if fps_flag == 3 else 29.97
    dur = ch * 3600 + cm * 60 + cs + cf / fps
    cell_cumulative.append(cumulative)
    cell_durations.append(dur)
    cumulative += dur

# Output chapter info
for p_idx, start_cell in enumerate(program_starts):
    start = cell_cumulative[start_cell - 1]
    if p_idx + 1 < len(program_starts):
        end = cell_cumulative[program_starts[p_idx+1] - 1]
    else:
        end = cumulative
    duration = end - start
    print(f"{p_idx+1} {start:.3f} {duration:.3f}")
PYEOF
}

# ──────────────────────────────────────────────────────────────────────
# Detect DVD format (PAL vs NTSC)
# ──────────────────────────────────────────────────────────────────────
detect_format() {
    local vob_file="$1"
    local height
    height=$("$FFPROBE" -i "$vob_file" -select_streams v:0 \
        -show_entries stream=height -v quiet -of csv=p=0 2>/dev/null | head -1)

    if [ "$height" = "576" ]; then
        echo "PAL"
    elif [ "$height" = "480" ]; then
        echo "NTSC"
    else
        echo "UNKNOWN"
    fi
}

# ──────────────────────────────────────────────────────────────────────
# Main
# ──────────────────────────────────────────────────────────────────────
main() {
    local dvd_path="${1:-}"
    local output_path="${2:-}"

    if [ -z "$dvd_path" ]; then
        echo "Usage: $0 /path/to/DVD_FOLDER [output_folder]"
        echo ""
        echo "The DVD_FOLDER should contain a VIDEO_TS directory."
        exit 1
    fi

    # Normalize path
    dvd_path="${dvd_path%/}"

    # Find VIDEO_TS
    local video_ts=""
    if [ -d "$dvd_path/VIDEO_TS" ]; then
        video_ts="$dvd_path/VIDEO_TS"
    elif [ -d "$dvd_path/video_ts" ]; then
        video_ts="$dvd_path/video_ts"
    elif basename "$dvd_path" | grep -iq "video_ts"; then
        video_ts="$dvd_path"
    else
        log_error "Cannot find VIDEO_TS directory in: $dvd_path"
        exit 1
    fi

    log_info "Found VIDEO_TS: $video_ts"

    # Set output path
    local dvd_name
    dvd_name=$(basename "$dvd_path")
    if [ -z "$output_path" ]; then
        output_path="$(dirname "$dvd_path")/${dvd_name}_Extracted"
    fi
    mkdir -p "$output_path"
    log_info "Output folder: $output_path"

    check_dependencies

    # ── Find VOB files ──────────────────────────────────────────────
    local intro_vobs=()
    local main_vobs=()
    local ifo_file=""

    # Find all VTS sets
    local vts_numbers=()
    for f in "$video_ts"/VTS_*_0.IFO "$video_ts"/vts_*_0.ifo; do
        [ -f "$f" ] || continue
        local num
        num=$(basename "$f" | sed 's/[^0-9]//g' | sed 's/^0*//' | head -c2)
        vts_numbers+=("$num")
    done

    if [ ${#vts_numbers[@]} -eq 0 ]; then
        log_error "No VTS IFO files found in $video_ts"
        exit 1
    fi

    log_info "Found ${#vts_numbers[@]} VTS title set(s)"

    # Process each VTS
    for vts_num in "${vts_numbers[@]}"; do
        local padded
        padded=$(printf "%02d" "$vts_num")
        ifo_file="$video_ts/VTS_${padded}_0.IFO"
        [ -f "$ifo_file" ] || ifo_file="$video_ts/vts_${padded}_0.ifo"

        # Collect intro/menu VOB (VTS_XX_0.VOB)
        local menu_vob="$video_ts/VTS_${padded}_0.VOB"
        [ -f "$menu_vob" ] || menu_vob="$video_ts/vts_${padded}_0.vob"
        if [ -f "$menu_vob" ]; then
            local menu_size
            menu_size=$(stat -f%z "$menu_vob" 2>/dev/null || stat -c%s "$menu_vob" 2>/dev/null)
            if [ "$menu_size" -gt 100000 ]; then
                intro_vobs+=("$menu_vob")
                log_info "Found intro/menu VOB: $(basename "$menu_vob") ($(numfmt --to=iec "$menu_size" 2>/dev/null || echo "${menu_size} bytes"))"
            fi
        fi

        # Collect main VOBs (VTS_XX_1.VOB, VTS_XX_2.VOB, ...)
        for i in $(seq 1 99); do
            local vob="$video_ts/VTS_${padded}_${i}.VOB"
            [ -f "$vob" ] || vob="$video_ts/vts_${padded}_${i}.vob"
            [ -f "$vob" ] || break
            main_vobs+=("$vob")
        done
    done

    if [ ${#main_vobs[@]} -eq 0 ]; then
        log_error "No main VOB files found!"
        exit 1
    fi

    log_info "Found ${#main_vobs[@]} main VOB file(s) and ${#intro_vobs[@]} intro VOB(s)"

    # ── Detect format ───────────────────────────────────────────────
    local format
    format=$(detect_format "${main_vobs[0]}")
    log_info "Detected format: $format"

    local resolution="720:576"
    local sar="16/15"
    if [ "$format" = "NTSC" ]; then
        resolution="720:480"
        sar="8/9"
    fi

    # ── Build video filter ──────────────────────────────────────────
    local vf="yadif=0:-1:0,scale=${resolution}:flags=lanczos,setsar=${sar},setdar=4/3"

    # ── Step 1: Create FULL combined file ───────────────────────────
    log_info "Creating full combined video (intro + main)..."
    local full_output="$output_path/${dvd_name}_FULL.mp4"

    cat "${intro_vobs[@]}" "${main_vobs[@]}" 2>/dev/null | \
        "$FFMPEG" -i pipe:0 \
        -c:v libx264 -crf "$CRF" -preset "$PRESET" \
        -vf "$vf" \
        -c:a aac -b:a "$AUDIO_BITRATE" \
        -movflags +faststart \
        -y "$full_output" 2>/dev/null

    log_ok "Full video created: $full_output"
    local full_duration
    full_duration=$("$FFPROBE" -i "$full_output" -show_entries format=duration -v quiet -of csv=p=0)
    log_info "Duration: $(printf '%02d:%02d:%02d' $(echo "$full_duration/3600" | bc) $(echo "$full_duration%3600/60" | bc) $(echo "$full_duration%60/1" | bc))"

    # ── Step 2: Extract chapters/songs ──────────────────────────────
    if [ -f "$ifo_file" ]; then
        log_info "Parsing chapters from IFO: $(basename "$ifo_file")"
        local chapters
        chapters=$(parse_chapters "$ifo_file" 2>/dev/null || echo "")

        if [ -n "$chapters" ]; then
            local num_chapters
            num_chapters=$(echo "$chapters" | wc -l | tr -d ' ')
            log_info "Found $num_chapters chapters. Extracting individual files..."

            # First create a main-only MP4 for splitting (no intro)
            log_info "Creating main video (without intro) for chapter splitting..."
            local main_output="$output_path/${dvd_name}_Main.mp4"
            cat "${main_vobs[@]}" | \
                "$FFMPEG" -i pipe:0 \
                -c:v libx264 -crf "$CRF" -preset "$PRESET" \
                -vf "$vf" \
                -c:a aac -b:a "$AUDIO_BITRATE" \
                -movflags +faststart \
                -y "$main_output" 2>/dev/null

            # Split into chapters using stream copy (fast!)
            mkdir -p "$output_path/Songs"
            echo "$chapters" | while IFS=' ' read -r ch_num ch_start ch_dur; do
                local padded_ch
                padded_ch=$(printf "%02d" "$ch_num")
                local ch_output="$output_path/Songs/Chapter_${padded_ch}.mp4"

                log_info "  Extracting Chapter $padded_ch (start: ${ch_start}s, duration: ${ch_dur}s)..."
                "$FFMPEG" -ss "$ch_start" -i "$main_output" -t "$ch_dur" \
                    -c copy -movflags +faststart \
                    -y "$ch_output" 2>/dev/null
            done

            # Clean up intermediate main file
            rm -f "$main_output"
            log_ok "All $num_chapters chapters extracted to: $output_path/Songs/"
        else
            log_warn "Could not parse chapters from IFO. The DVD may not have chapter markers."
        fi
    else
        log_warn "No IFO file found. Skipping chapter extraction."
    fi

    # ── Step 3: Extract screenshots ─────────────────────────────────
    log_info "Extracting screenshots (1 every ${SCREENSHOT_INTERVAL}s)..."
    mkdir -p "$output_path/Screenshots"

    "$FFMPEG" -i "$full_output" \
        -vf "fps=1/${SCREENSHOT_INTERVAL}" \
        -q:v 2 \
        -y "$output_path/Screenshots/screenshot_%03d.jpg" 2>/dev/null

    local num_screenshots
    num_screenshots=$(ls "$output_path/Screenshots/"*.jpg 2>/dev/null | wc -l | tr -d ' ')
    log_ok "Extracted $num_screenshots screenshots to: $output_path/Screenshots/"

    # ── Summary ─────────────────────────────────────────────────────
    echo ""
    echo "════════════════════════════════════════════════════════════"
    echo -e "${GREEN}  DVD EXTRACTION COMPLETE${NC}"
    echo "════════════════════════════════════════════════════════════"
    echo ""
    echo "  Output folder: $output_path"
    echo ""
    echo "  Files created:"
    echo "  ─────────────────────────────────────────────────────────"

    if [ -f "$full_output" ]; then
        local size
        size=$(ls -lh "$full_output" | awk '{print $5}')
        echo "  Full video:    ${dvd_name}_FULL.mp4 ($size)"
    fi

    if [ -d "$output_path/Songs" ]; then
        local song_count
        song_count=$(ls "$output_path/Songs/"*.mp4 2>/dev/null | wc -l | tr -d ' ')
        echo "  Songs/Chapters: $song_count files in Songs/"
    fi

    echo "  Screenshots:   $num_screenshots files in Screenshots/"
    echo ""
    echo "  Settings used:"
    echo "    Video: H.264, CRF $CRF, preset $PRESET"
    echo "    Audio: AAC, $AUDIO_BITRATE"
    echo "    Deinterlaced: Yes (yadif)"
    echo "    YouTube-ready: Yes (faststart)"
    echo ""
    echo "════════════════════════════════════════════════════════════"
}

main "$@"
