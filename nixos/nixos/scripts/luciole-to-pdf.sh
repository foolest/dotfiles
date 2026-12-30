#!/usr/bin/env bash
# Luciole custom script: convert each selected file to a PDF placed next to
# the original (<name>.pdf, then <name>-2.pdf, ... if that already exists).
#
# Safety model (the selected documents are untrusted input to parsers):
# - Installed read-only from the Nix store (see luciole.nix); Luciole sees a
#   symlink in ~/.local/share/luciole/scripts pointing at the store copy.
# - Originals are never written to: each input is bind-mounted read-only as
#   the single input path inside a bubblewrap sandbox (no network, all
#   capabilities dropped, cleared environment, private HOME/staging, no
#   access to the real home directory). Sandboxed parsers can only write to
#   their private staging dir, which is deleted after each file.
# - A wall-clock timeout plus per-file size limits and a virtual-memory
#   limit (image and document converters) bound a hung or
#   decompression-bombing converter.
# - Output is validated in staging (regular non-symlink file, %PDF header,
#   size cap), then copied onto a freshly exclusively-created destination,
#   so a pre-existing PDF can never be overwritten.
# - Only regular files (no symlinks, dirs or devices) with an allowlisted
#   extension and at most 1 GiB are converted. Macro-enabled Office
#   formats (docm, xlsm, ...) are deliberately not accepted. Anything else
#   is skipped and reported via notification and stderr.
set -euo pipefail
umask 077

max_input_bytes=$((1024 * 1024 * 1024))
max_output_bytes=$((2048 * 1024 * 1024))
max_file_blocks=4194304 # ulimit -f unit is KiB on Linux: ~4 GiB per file
image_vmem_kb=4194304 # ulimit -v unit is KiB: 4 GiB for Pillow/img2pdf
doc_vmem_kb=8388608   # ulimit -v: 8 GiB for LibreOffice (see below)
timeout_seconds=180
image_exts=" jpg jpeg jfif png webp tif tiff bmp gif jp2 j2k jpx jpf "
doc_exts=" odt ott fodt doc docx dot dotx rtf txt text md markdown html htm xhtml epub csv ods fods xls xlsx ppt pptx pps ppsx pot potx odp fodp svg "

converted=0
skipped=0
failed=0
first_problem=""

problem() {
  local kind=$1 file=$2 reason=$3
  printf 'convert-to-pdf: %s %s: %s\n' "$kind" "$file" "$reason" >&2
  if [ -z "$first_problem" ]; then
    first_problem="$kind: $(basename -- "$file") ($reason)"
  fi
}

skip_file() {
  skipped=$((skipped + 1))
  problem skipped "$1" "$2"
}

fail_file() {
  failed=$((failed + 1))
  problem failed "$1" "$2"
}

notify_bin=$(command -v notify-send || true)
notify() {
  if [ -n "$notify_bin" ]; then
    "$notify_bin" --app-name="Convert to PDF" "Convert to PDF" "$1" \
      >/dev/null 2>&1 || true
  fi
}

if [ "$#" -eq 0 ]; then
  printf 'convert-to-pdf: no files selected\n' >&2
  notify "Select one or more files in Luciole, then run this script again."
  exit 1
fi

missing=""
bwrap_bin=$(command -v bwrap || true)
[ -n "$bwrap_bin" ] || missing="$missing bwrap"
soffice_bin=$(command -v soffice || true)
[ -n "$soffice_bin" ] || missing="$missing libreoffice"
img2pdf_bin=$(command -v img2pdf || true)
[ -n "$img2pdf_bin" ] || missing="$missing img2pdf"
timeout_bin=$(command -v timeout || true)
[ -n "$timeout_bin" ] || missing="$missing coreutils(timeout)"
# $BASH is the store bash running this script; resolve it so the sandbox
# inner shell is that same store path, not whatever PATH finds on the host.
bash_bin=${BASH:-}
if [ -z "$bash_bin" ]; then
  bash_bin=$(command -v bash || true)
fi
if [ -n "$bash_bin" ]; then
  bash_bin=$(readlink -f -- "$bash_bin" || true)
fi
[ -n "$bash_bin" ] || missing="$missing bash"
# Resolve the converters to their real store paths (like bash above) so
# converter_path is a store bin dir the sandbox binds, not a profile
# symlink dir that does not exist inside it.
if [ -n "$soffice_bin" ]; then
  soffice_bin=$(readlink -f -- "$soffice_bin" || printf '%s' "$soffice_bin")
fi
if [ -n "$img2pdf_bin" ]; then
  img2pdf_bin=$(readlink -f -- "$img2pdf_bin" || printf '%s' "$img2pdf_bin")
fi
if [ -n "$missing" ]; then
  printf 'convert-to-pdf: missing required tools:%s\n' "$missing" >&2
  notify "Cannot convert to PDF: missing required tools:$missing"
  exit 1
fi

# Store root derived from a known store path, so the sandbox can bind it
# read-only wherever the tools actually live.
store_dir=${bash_bin%/bin/bash}
store_dir=${store_dir%/*}
# The result must look like a Nix store root; anything else (e.g. bash
# resolved under /run/current-system because readlink failed) falls back
# to /nix/store instead of bind-mounting a symlink-tree root that makes
# every sandbox setup fail.
case "$store_dir" in
*/store) ;;
*) store_dir=/nix/store ;;
esac
[ -d "$store_dir" ] || store_dir=/nix/store
converter_path="$(dirname -- "$soffice_bin"):$(dirname -- "$img2pdf_bin")"

stage=$(mktemp -d)
trap 'rm -rf -- "$stage"' EXIT

for src in "$@"; do
  name=$(basename -- "$src")
  dir=$(dirname -- "$src")

  stem=$name
  ext=""
  case "$name" in
  *.*)
    stem=${name%.*}
    ext=${name##*.}
    ;;
  esac
  [ -n "$stem" ] || stem=$name
  ext_lower=${ext,,}

  if [ "$ext_lower" = "pdf" ]; then
    skip_file "$src" "already a PDF"
    continue
  fi
  if [ -L "$src" ]; then
    skip_file "$src" "symbolic links are not converted"
    continue
  fi
  if [ ! -f "$src" ]; then
    skip_file "$src" "not a regular file"
    continue
  fi
  if [ ! -r "$src" ]; then
    skip_file "$src" "not readable"
    continue
  fi
  if [[ ! $ext_lower =~ ^[a-z0-9]+$ ]]; then
    skip_file "$src" "unsupported file type"
    continue
  fi

  kind=""
  case "$image_exts" in *" $ext_lower "*) kind=image ;; esac
  case "$doc_exts" in *" $ext_lower "*) kind=document ;; esac
  if [ -z "$kind" ]; then
    skip_file "$src" "unsupported file type '.$ext_lower'"
    continue
  fi

  if ! input_bytes=$(stat -c %s -- "$src" 2>/dev/null); then
    fail_file "$src" "could not stat input"
    continue
  fi
  case "$input_bytes" in
  '' | *[!0-9]*)
    fail_file "$src" "could not stat input"
    continue
    ;;
  esac
  if [ "$input_bytes" -gt "$max_input_bytes" ]; then
    skip_file "$src" "larger than the 1 GiB input limit"
    continue
  fi
  if [ ! -w "$dir" ]; then
    skip_file "$src" "containing folder is not writable"
    continue
  fi

  if ! work=$(mktemp -d "$stage/run.XXXXXX"); then
    fail_file "$src" "could not create a staging directory"
    continue
  fi
  if ! mkdir -p -- "$work/in" "$work/out" "$work/home" "$work/tmp"; then
    fail_file "$src" "could not create a staging directory"
    rm -rf -- "$work"
    continue
  fi

  in_path="/work/in/$name"
  staged_pdf="$work/out/$stem.pdf"
  vmem_kb=0
  if [ "$kind" = image ]; then
    # Cap virtual memory for the Python/Pillow decoder.
    vmem_kb=$image_vmem_kb
    converter=("$img2pdf_bin" --output "/work/out/$stem.pdf" -- "$in_path")
  else
    # Cap LibreOffice's virtual memory too. Measured on 26.8: txt/html/
    # xlsx conversions succeed even at 4 GiB; 8 GiB keeps generous
    # headroom for larger documents while still bounding arena/mmap
    # growth from a hostile file (previously unbounded on this path).
    vmem_kb=$doc_vmem_kb
    # A fresh per-run UserInstallation avoids talking to (or being hijacked
    # by) a LibreOffice instance the user may already have open.
    # No "--" before the input: LibreOffice's option parser rejects it.
    # The path is absolute (/work/in/...), so it cannot be seen as an option.
    converter=(
      "$soffice_bin" --headless --norestore
      "-env:UserInstallation=file:///work/home/lo-profile"
      --convert-to pdf --outdir /work/out
      "$in_path"
    )
  fi

  bwrap_args=(
    --unshare-all
    --die-with-parent
    --new-session
    --cap-drop ALL
    --clearenv
    --setenv PATH "$converter_path"
    --setenv HOME /work/home
    --setenv TMPDIR /work/tmp
    --setenv LANG "${LANG:-C.UTF-8}"
    --setenv SAL_USE_VCLPLUGIN svp
    # "disabled:" stops LibreOffice's Nix wrapper from spawning a private
    # dbus-daemon, which dies in the PID namespace and would fail the
    # wrapper (set -e) even after a successful conversion.
    --setenv DBUS_SESSION_BUS_ADDRESS disabled:
    --ro-bind "$store_dir" "$store_dir"
    --ro-bind-try /etc/fonts /etc/fonts
    --ro-bind-try /etc/ld.so.cache /etc/ld.so.cache
    --proc /proc
    --dev /dev
    --tmpfs /tmp
    --bind "$work" /work
    --ro-bind "$src" "$in_path"
    --chdir /work/out
  )
  if [ -n "${TZ:-}" ]; then
    bwrap_args+=(--setenv TZ "$TZ")
  fi

  # shellcheck disable=SC2016 # $1/$2/$@ belong to the sandbox-side bash -c
  if "$timeout_bin" --signal=TERM --kill-after=10 "$timeout_seconds" \
    "$bwrap_bin" "${bwrap_args[@]}" \
    "$bash_bin" -c 'ulimit -f "$1"; if [ "$2" != 0 ]; then ulimit -v "$2"; fi; shift 2; exec "$@"' _ \
    "$max_file_blocks" "$vmem_kb" "${converter[@]}" \
    >"$work/log" 2>&1; then
    conversion_ok=1
  else
    conversion_ok=0
  fi

  if [ "$conversion_ok" -ne 1 ]; then
    tail -n 5 -- "$work/log" >&2 || true
    fail_file "$src" "converter failed or timed out"
    rm -rf -- "$work"
    continue
  fi

  # The converter had the staging dir to itself, but still do not trust it:
  # reject symlinked outputs/directories and anything that is not a PDF of
  # sane size before copying it next to the original.
  valid=1
  reject_reason="no PDF was produced"
  if [ -L "$work/out" ] || [ ! -d "$work/out" ] || [ -L "$staged_pdf" ] || [ ! -f "$staged_pdf" ]; then
    valid=0
  else
    output_bytes=$(stat -c %s -- "$staged_pdf" 2>/dev/null || echo 0)
    magic=$(head -c 4 -- "$staged_pdf" 2>/dev/null || true)
    if [ "$output_bytes" -eq 0 ] || [ "$output_bytes" -gt "$max_output_bytes" ]; then
      valid=0
      reject_reason="output is empty or over the 2 GiB limit"
    elif [ "$magic" != "%PDF" ]; then
      valid=0
      reject_reason="output is not a PDF"
    fi
  fi
  if [ "$valid" -ne 1 ]; then
    fail_file "$src" "$reject_reason"
    rm -rf -- "$work"
    continue
  fi

  # Reserve the destination with O_EXCL (via noclobber) and keep the fd
  # open, so an existing PDF is never overwritten and a symlink swapped
  # in afterwards cannot redirect the copy: both the destination and the
  # staged PDF are written/read through pinned fds, never by path again.
  # execfail keeps a failed exec-redirection from killing the script.
  shopt -s execfail
  dest=""
  attempt=1
  while [ "$attempt" -le 1000 ]; do
    if [ "$attempt" -eq 1 ]; then
      candidate="$dir/$stem.pdf"
    else
      candidate="$dir/$stem-$attempt.pdf"
    fi
    if [ -e "$candidate" ] || [ -L "$candidate" ]; then
      attempt=$((attempt + 1))
      continue
    fi
    set -C
    if { exec 9>"$candidate"; } 2>/dev/null; then
      set +C
      dest=$candidate
      break
    fi
    set +C
    attempt=$((attempt + 1))
  done
  if [ -z "$dest" ]; then
    fail_file "$src" "could not create a new output file name"
    rm -rf -- "$work"
    continue
  fi
  copy_ok=1
  if { exec 8<"$staged_pdf"; } 2>/dev/null; then
    if ! cat <&8 >&9; then
      copy_ok=0
    fi
    exec 8<&-
  else
    copy_ok=0
  fi
  exec 9>&-
  if [ "$copy_ok" -ne 1 ]; then
    rm -f -- "$dest"
    fail_file "$src" "could not write the PDF next to the original"
    rm -rf -- "$work"
    continue
  fi

  converted=$((converted + 1))
  printf 'convert-to-pdf: %s -> %s\n' "$src" "$dest"
  rm -rf -- "$work"
done

summary="Converted $converted file(s) to PDF."
if [ "$skipped" -gt 0 ]; then
  summary="$summary Skipped $skipped."
fi
if [ "$failed" -gt 0 ]; then
  summary="$summary Failed $failed."
fi
if [ -n "$first_problem" ]; then
  summary="$summary First problem: $first_problem"
fi
printf 'convert-to-pdf: %s\n' "$summary" >&2
notify "$summary"

if [ "$failed" -gt 0 ] || [ "$skipped" -gt 0 ]; then
  exit 1
fi
