#!/usr/bin/env bash
#
# update-readme.sh — regenerate the gallery READMEs for my-icon-collection.
#
# What it does
#   1. For every top-level folder that contains images, writes <folder>/README.md
#      with a thumbnail grid of all its images. Subfolders (e.g. the
#      "Anime Girls Holding Programming Books/C#" kind) get their own section.
#   2. Writes the root README.md: one cover thumbnail per folder, linking to it.
#
# When it runs
#   Automatically: .github/workflows/update-readme.yml runs it on every push to
#   main and commits the regenerated READMEs, so you never have to remember.
#   Manually (to preview before pushing):
#     bash .github/scripts/update-readme.sh      # from anywhere inside the repo
#
# The script only reads image files and only writes README.md files.

set -u
shopt -s nullglob nocaseglob

# Always work from the repository root, no matter where the script is called from.
cd "$(git rev-parse --show-toplevel)" || exit 1

# ---------------------------------------------------------------------------
# Settings
# ---------------------------------------------------------------------------
FOLDER_COLS=4        # thumbnails per row inside each folder README
ROOT_COLS=5          # folder covers per row in the root README
THUMB_HEIGHT=150     # fixed height (px) so every row lines up
COVER_HEIGHT=130

IMAGE_EXTS=(jpg jpeg png webp gif svg)
# Covers prefer still images: GIFs can be several MB and often fail to render
# as thumbnails on GitHub, so they are only used when a folder has nothing else.
COVER_EXTS=(jpg jpeg png webp gif svg)

# Folders that are part of the tooling, not the collection.
SKIP_DIRS=(scripts .git .github .thumbs)

# Static PNG covers for folders that only contain GIFs/SVGs are stored here.
# GIFs often don't render as small thumbnails (GitHub mobile, some viewers),
# so the first frame is extracted with ImageMagick. If ImageMagick isn't
# installed, the GIF itself is used as the cover instead.
THUMBS_DIR=.thumbs

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

# url_encode PATH
#   Percent-encode the characters that break Markdown/HTML links in this repo
#   (spaces, double quotes, '#', '?'). '%' is encoded first so it isn't doubled.
url_encode() {
  printf '%s' "$1" | sed -e 's/%/%25/g' -e 's/ /%20/g' -e 's/"/%22/g' \
                         -e 's/#/%23/g' -e 's/?/%3F/g'
}

# html_escape TEXT
#   Escape text that is shown inside HTML tags (folder and file names).
html_escape() {
  printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' \
                         -e 's/>/\&gt;/g' -e 's/"/\&quot;/g'
}

# caption FILENAME
#   "Mitaka_Asa_Chainsaw_Man_Cat.jpg" -> "Mitaka Asa Chainsaw Man Cat"
caption() {
  local base="${1%.*}"
  html_escape "${base//_/ }"
}

# plural N WORD  ->  "1 image" / "3 images"
plural() {
  if [ "$1" -eq 1 ]; then echo "$1 $2"; else echo "$1 ${2}s"; fi
}

# list_images DIR
#   Print the images directly inside DIR (not recursive), sorted
#   case-insensitively so the order matches what you see in a file manager.
list_images() {
  local dir="$1" ext file
  for ext in "${IMAGE_EXTS[@]}"; do
    for file in "$dir"/*."$ext"; do echo "$file"; done
  done | sort -f
}

# count_images DIR
#   Number of images in DIR, including subfolders.
count_images() {
  local args=() ext
  for ext in "${IMAGE_EXTS[@]}"; do args+=(-o -iname "*.$ext"); done
  find "$1" -type f \( "${args[@]:1}" \) | wc -l
}

# pick_cover DIR
#   Choose the thumbnail that represents DIR on the root page: the first image
#   of the most preferred extension in COVER_EXTS, searching subfolders too.
pick_cover() {
  local ext found
  for ext in "${COVER_EXTS[@]}"; do
    found=$(find "$1" -type f -iname "*.$ext" | sort -f | head -1)
    if [ -n "$found" ]; then echo "$found"; return; fi
  done
}

# imagemagick
#   Print the ImageMagick command available on this machine ("magick" on v7,
#   "convert" on v6), or nothing if it isn't installed.
imagemagick() {
  if command -v magick >/dev/null 2>&1; then echo magick
  elif command -v convert >/dev/null 2>&1; then echo convert
  fi
}

# static_cover DIR COVER
#   If COVER is a GIF/SVG, render a PNG of its first frame into THUMBS_DIR and
#   print that path; otherwise print COVER unchanged.
static_cover() {
  local dir="$1" cover="$2" im out
  case "${cover,,}" in
    *.gif|*.svg) ;;
    *) echo "$cover"; return ;;
  esac
  im=$(imagemagick)
  if [ -z "$im" ]; then echo "$cover"; return; fi
  mkdir -p "$THUMBS_DIR"
  out="$THUMBS_DIR/${dir// /_}.png"
  out="${out//\"/}"
  # Re-render only when the source is newer than the existing thumbnail.
  if [ ! -f "$out" ] || [ "$cover" -nt "$out" ]; then
    "$im" "${cover}[0]" -resize "x$((COVER_HEIGHT * 2))" "$out" 2>/dev/null || { echo "$cover"; return; }
  fi
  echo "$out"
}

# is_skipped NAME  ->  success if NAME is in SKIP_DIRS
is_skipped() {
  local skip
  for skip in "${SKIP_DIRS[@]}"; do [ "$1" = "$skip" ] && return 0; done
  return 1
}

# print_grid DIR PREFIX
#   Emit an HTML table with every image directly inside DIR.
#   PREFIX is prepended to each file name to build a link relative to the
#   README being written (empty for the folder itself, "Sub/" for subfolders).
print_grid() {
  local dir="$1" prefix="$2" i=0 file name link
  local images
  mapfile -t images < <(list_images "$dir")
  [ ${#images[@]} -eq 0 ] && return

  echo "<table>"
  for file in "${images[@]}"; do
    name=$(basename "$file")
    link=$(url_encode "$prefix$name")
    [ $((i % FOLDER_COLS)) -eq 0 ] && echo "<tr>"
    echo "<td align=\"center\" valign=\"top\" width=\"25%\">" \
         "<a href=\"$link\"><img src=\"$link\" height=\"$THUMB_HEIGHT\"></a>" \
         "<br><sub>$(caption "$name")</sub></td>"
    i=$((i + 1))
    [ $((i % FOLDER_COLS)) -eq 0 ] && echo "</tr>"
  done
  # Close the last row if it wasn't full.
  [ $((i % FOLDER_COLS)) -ne 0 ] && echo "</tr>"
  echo "</table>"
}

# ---------------------------------------------------------------------------
# 1) One README per folder
# ---------------------------------------------------------------------------
folders=()
for dir in */; do
  dir="${dir%/}"
  is_skipped "$dir" && continue
  [ "$(count_images "$dir")" -eq 0 ] && continue
  folders+=("$dir")

  {
    echo "# $(html_escape "$dir")"
    echo
    echo "**$(plural "$(count_images "$dir")" image)** · [⬅ Back to the collection](../README.md)"
    echo
    print_grid "$dir" ""

    # Subfolders become sections of the same page.
    for sub in "$dir"/*/; do
      sub="${sub%/}"
      [ "$(count_images "$sub")" -eq 0 ] && continue
      echo
      echo "## $(html_escape "$(basename "$sub")")"
      echo
      print_grid "$sub" "$(basename "$sub")/"
    done
  } > "$dir/README.md"
done

# ---------------------------------------------------------------------------
# 2) Root README with one cover per folder
# ---------------------------------------------------------------------------
used_thumbs=()
total=0
for dir in "${folders[@]}"; do
  total=$((total + $(count_images "$dir")))
done

{
  echo "# 🗂️ My Icon Collection"
  echo
  echo "Personal collection of icons and avatars — **$(plural "$total" image)** in **$(plural "${#folders[@]}" folder)**."
  echo
  echo "Click a cover to open the folder and see all of its images."
  echo
  echo "<table>"
  i=0
  for dir in "${folders[@]}"; do
    cover=$(pick_cover "$dir")
    [ -z "$cover" ] && continue
    cover=$(static_cover "$dir" "$cover")
    used_thumbs+=("$cover")
    [ $((i % ROOT_COLS)) -eq 0 ] && echo "<tr>"
    echo "<td align=\"center\" valign=\"top\" width=\"20%\">" \
         "<a href=\"$(url_encode "$dir")\"><img src=\"$(url_encode "$cover")\" height=\"$COVER_HEIGHT\">" \
         "<br><b>$(html_escape "$dir")</b></a>" \
         "<br><sub>$(plural "$(count_images "$dir")" image)</sub></td>"
    i=$((i + 1))
    [ $((i % ROOT_COLS)) -eq 0 ] && echo "</tr>"
  done
  [ $((i % ROOT_COLS)) -ne 0 ] && echo "</tr>"
  echo "</table>"
  echo
  echo "## 📛 Naming"
  echo
  echo "- Each character has a folder named after them, e.g. \`Mitaka Asa/\`."
  echo "- Files follow \`Character_Series_Description.ext\`, e.g. \`Mitaka_Asa_Chainsaw_Man_Cat.jpg\`."
  echo "- Images not identified yet live in \`Unidentified/\`; a \`Maybe_\` prefix marks an unconfirmed guess."
  echo
  echo "## 🔄 Updating"
  echo
  echo "Just add images and push. A GitHub Action runs \`.github/scripts/update-readme.sh\` on every push"
  echo "and commits the refreshed READMEs. To preview locally: \`bash .github/scripts/update-readme.sh\`."
  echo
  echo "---"
  echo
  echo "<sub>All rights belong to their original artists. This README is generated by \`.github/scripts/update-readme.sh\`.</sub>"
} > README.md

# Remove thumbnails of folders that no longer need one (renamed/deleted).
for thumb in "$THUMBS_DIR"/*.png; do
  keep=0
  for used in "${used_thumbs[@]}"; do [ "$used" = "$thumb" ] && keep=1 && break; done
  [ $keep -eq 0 ] && rm -f "$thumb"
done

echo "Updated README.md: $(plural "$total" image) in $(plural "${#folders[@]}" folder), plus one README per folder."
