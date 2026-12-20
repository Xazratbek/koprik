#!/bin/bash
# Makes an engine's native libraries self-contained. Every library they link
# from a Homebrew prefix is copied into LIB and referenced relative to the
# file that needs it (@loader_path), and so on for the copies, until nothing
# points into the prefix.
#
# Without it an engine runs only on the machine that built it. Ko'prik's
# engine 0.1.1 linked FreeType, GnuTLS, FFmpeg and GStreamer into /usr/local,
# so on other Macs it had no TrueType fonts, HTTPS or video (docs/SINOV.md, B44).
#
# Usage: scripts/bundle-dylibs.sh LIB PREFIX PATH...
#   LIB     folder the libraries are copied into (the engine's lib/)
#   PREFIX  Homebrew prefix whose libraries are bundled (/usr/local)
#   PATH    Mach-O files to start from; folders are searched for *.dylib and *.so
set -euo pipefail

[ $# -ge 3 ] || { sed -n '2,15p' "$0"; exit 64; }
LIB=$(cd "$1" && pwd -P)
PREFIX=${2%/}
shift 2

# @loader_path for a file in LIB, @loader_path/../.. for one in LIB/wine/x86_64-unix.
loader_path_to_lib() {
  local dir rel up=""
  dir=$(cd "$(dirname "$1")" && pwd -P)
  case "$dir" in
    "$LIB") echo "@loader_path"; return ;;
    "$LIB"/*) rel=${dir#"$LIB"/} ;;
    *) echo "bundle-dylibs: $1 is outside $LIB" >&2; exit 1 ;;
  esac
  local parts
  IFS=/ read -ra parts <<< "$rel"
  for _ in "${parts[@]}"; do up="$up/.."; done
  echo "@loader_path$up"
}

# The file a reference names, if it is one of PREFIX's: absolute paths into
# the prefix, and @rpath or @loader_path names found in its lib folders.
source_of() {
  local reference=$1 leaf
  case "$reference" in
    "$PREFIX"/*) [ -e "$reference" ] && echo "$reference"; return ;;
    @rpath/*|@loader_path/*|@executable_path/*)
      leaf=${reference##*/}
      [ -e "$LIB/$leaf" ] && return
      find "$PREFIX/lib" "$PREFIX/opt"/*/lib -maxdepth 1 -name "$leaf" 2>/dev/null | head -1 ;;
  esac
}

queue=()
for path in "$@"; do
  if [ -d "$path" ]; then
    while IFS= read -r -d '' file; do queue+=("$file"); done \
      < <(find "$path" -type f \( -name '*.dylib' -o -name '*.so' \) -print0)
  elif [ -f "$path" ]; then
    queue+=("$path")
  fi
done

copied=0
changed=()
while [ ${#queue[@]} -gt 0 ]; do
  file=${queue[0]}
  queue=("${queue[@]:1}")
  otool -h "$file" >/dev/null 2>&1 || continue
  loader=$(loader_path_to_lib "$file")
  own_id=$(otool -D "$file" | sed -n '2p')
  touched=false

  # A library copied in with its Homebrew install name answers to its new place.
  if [ -n "$own_id" ] && [ "$(dirname "$file")" -ef "$LIB" ] && [ "$own_id" != "@loader_path/${file##*/}" ]; then
    chmod u+w "$file"
    install_name_tool -id "@loader_path/${file##*/}" "$file" 2>/dev/null
    touched=true
  fi

  while IFS= read -r reference; do
    [ -n "$reference" ] && [ "$reference" != "$own_id" ] || continue
    source=$(source_of "$reference")
    [ -n "$source" ] || continue
    name=${reference##*/}
    if [ ! -e "$LIB/$name" ]; then
      cp -L "$source" "$LIB/$name"
      chmod u+w "$LIB/$name"
      install_name_tool -id "@loader_path/$name" "$LIB/$name" 2>/dev/null
      queue+=("$LIB/$name")
      changed+=("$LIB/$name")
      copied=$((copied + 1))
    fi
    chmod u+w "$file"
    install_name_tool -change "$reference" "$loader/$name" "$file" 2>/dev/null
    touched=true
  done < <(otool -L "$file" | tail -n +2 | awk '{print $1}')

  $touched && changed+=("$file")
done

# install_name_tool leaves signatures invalid; sign the changed files again.
if [ ${#changed[@]} -gt 0 ]; then
  printf '%s\0' "${changed[@]}" | sort -zu | xargs -0 codesign --force --sign - 2>/dev/null || true
fi
echo "bundle-dylibs: $copied libraries copied into $LIB"
