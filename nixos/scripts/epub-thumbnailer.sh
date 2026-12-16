#!/usr/bin/env bash
# EPUB cover thumbnailer for Luciole: extracts the cover image from the
# OPF manifest (properties="cover-image", else cover-ish id/href, else the
# first image item) and converts it to PNG at the requested size.
#
# Bounds (a browsed folder can contain hostile EPUBs, and thumbnailing
# runs automatically): the OPF and cover extractions are size-capped so
# a decompression bomb cannot fill memory/disk, both converters run
# under a wall-clock timeout, the size argument is validated numeric
# before it reaches ffmpeg's filter parser, and the zip member name is
# glob-escaped because unzip treats it as a pattern. Luciole additionally
# sandboxes thumbnailers and validates their output; these limits keep
# the script safe standalone as well.
set -euo pipefail

max_opf_bytes=16777216    # 16 MiB of manifest is far beyond real EPUBs
max_cover_bytes=67108864  # 64 MiB cover stream cap (compressed or raw)

input=${1:?usage: epub-thumbnailer <input.epub> <output.png> [size]}
output=${2:?usage: epub-thumbnailer <input.epub> <output.png> [size]}
size=${3:-128}
case "$size" in
  '' | *[!0-9]*)
    printf 'epub-thumbnailer: size must be a non-negative integer\n' >&2
    exit 1
    ;;
esac
# Info-ZIP unzip keeps parsing dash-leading operands as options even
# after "--"; a "./" prefix makes the archive path unambiguous.
case "$input" in
  -*)
    input="./$input"
    ;;
esac

tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT

# Locate the OPF package document via META-INF/container.xml.
opf=$(unzip -p -- "$input" META-INF/container.xml 2>/dev/null \
  | head -c 1048576 \
  | sed -n 's/.*full-path="\([^"]*\)".*/\1/p' | head -n 1 || true)
if [ -z "$opf" ]; then
  opf=$(unzip -Z1 -- "$input" 2>/dev/null \
    | head -c "$max_opf_bytes" \
    | grep -i '\.opf$' | head -n 1 || true)
fi
[ -n "$opf" ] || exit 1

items=$(unzip -p -- "$input" "$opf" 2>/dev/null \
  | head -c "$max_opf_bytes" \
  | tr '\n' ' ' | grep -o '<item [^>]*>' || true)
[ -n "$items" ] || exit 1

attr() {
  # $1 = item tag, $2 = attribute name; prints value or nothing. Pure bash
  # (one regex per attribute) instead of a sed subprocess per attribute:
  # this runs once per EPUB in a browsed folder.
  local tag=$1 name=$2
  local re='(^|[[:space:]])'"$name"'="([^"]*)"'
  if [[ $tag =~ $re ]]; then
    printf '%s' "${BASH_REMATCH[2]}"
  fi
}

urldecode() {
  local s=$1 decoded
  decoded=$(printf '%b' "$(printf '%s' "$s" \
    | sed 's/%\([0-9A-Fa-f][0-9A-Fa-f]\)/\\x\1/g')" 2>/dev/null) || decoded=$s
  printf '%s' "$decoded"
}

tier1="" tier2="" tier3="" tier4=""
while IFS= read -r item; do
  [ -n "$item" ] || continue
  media=$(attr "$item" media-type)
  case "$media" in
    image/*) ;;
    *) continue ;;
  esac
  href=$(attr "$item" href)
  id=$(attr "$item" id)
  props=$(attr "$item" properties)
  base=${href##*/}
  if [ -z "$tier1" ]; then
    case "$props" in
      *cover-image*) tier1=$href ;;
    esac
  fi
  if [ -z "$tier2" ]; then
    case "$id" in
      *cover*) tier2=$href ;;
    esac
  fi
  if [ -z "$tier3" ]; then
    case "$base" in
      *[Cc][Oo][Vv][Ee][Rr]*) tier3=$href ;;
    esac
  fi
  if [ -z "$tier4" ]; then
    tier4=$href
  fi
  # cover-image is definitive: stop paying per-item parsing once found.
  [ -z "$tier1" ] || break
done <<EOF
$items
EOF

href=${tier1:-${tier2:-${tier3:-$tier4}}}
[ -n "$href" ] || exit 1

opfdir=$(dirname -- "$opf")
href=$(urldecode "$href")
if [ "$opfdir" = "." ]; then
  entry=$href
else
  entry="$opfdir/$href"
fi

# unzip treats the member argument as a glob pattern; escape pattern
# metacharacters so a crafted href (e.g. one decoding from %2A) cannot
# match and concatenate unrelated entries.
escaped_entry=$(printf '%s' "$entry" | sed 's/[*?[]/\\&/g')

# Stream extraction is stdout-only (never writes attacker-named paths),
# and size-capped: a zip bomb cover truncates at the cap and then fails
# decoding instead of filling the disk.
unzip -p -- "$input" "$escaped_entry" 2>/dev/null \
  | head -c "$max_cover_bytes" > "$tmpdir/cover" || true
[ -s "$tmpdir/cover" ] || exit 1

# glycin-thumbnailer starts in ~4 ms vs ffmpeg's ~124 ms (measured);
# fall back to ffmpeg if glycin cannot run inside Luciole's sandbox.
# Both are time-boxed so a hostile image cannot hang folder browsing.
if ! timeout 10 glycin-thumbnailer -i "file://$tmpdir/cover" -o "$tmpdir/out.png" -s "$size" 2>/dev/null; then
  timeout 15 ffmpeg -v error -y -i "$tmpdir/cover" \
    -vf "scale=w='min(iw,$size)':h='min(ih,$size)':force_original_aspect_ratio=decrease" \
    -frames:v 1 "$tmpdir/out.png" || exit 1
fi
[ -s "$tmpdir/out.png" ] || exit 1

# Publish atomically when the output directory allows creating a temp
# file there (rename also replaces a pre-planted symlink itself rather
# than following it); otherwise fall back to a direct copy.
outdir=$(dirname -- "$output")
tmpout=$(mktemp "$outdir/.epub-thumbnailer.XXXXXX" 2>/dev/null || true)
if [ -n "$tmpout" ] && cp -- "$tmpdir/out.png" "$tmpout" \
  && mv -f -- "$tmpout" "$output"; then
  :
else
  if [ -n "$tmpout" ]; then
    rm -f -- "$tmpout"
  fi
  cp -- "$tmpdir/out.png" "$output"
fi
