# Read by modules/features/games/requests.nix: packs each settled game folder Questarr staged into one tar for GameVault, moves single files.

# what the games space can still take: the disk's free space, or less where the space has a limit
room() {
  local free cap used
  free=$(df -B1 --output=avail "$LIBRARY" | tail -n 1 | tr -d ' ')
  case $LIMIT in
    "")
      echo "$free"
      return
      ;;
    # a share of the filesystem, as core's storage unit sets it
    *%) cap=$(($(df -B1 --output=size "$SPACE" | tail -n 1 | tr -d ' ') * ${LIMIT%"%"} / 100)) ;;
    *) cap=$(numfmt --from=iec "${LIMIT^^}") ;;
  esac
  used=$(du -s -B1 "$SPACE" | cut -f 1)
  echo $((cap - used < free ? cap - used : free))
}

# a pack that stopped half way: its files are in the tar, gone from the folder; unpacked back, the tar goes once all are there
restore() {
  local part=$1 dir=${1%/*} member missing=0
  # the member tar stopped on is cut off in the tar but still whole in the folder
  tar -xf "$part" --skip-old-files -C "$dir" 2>/dev/null || :
  while IFS= read -r member; do
    [ -e "$dir/$member" ] || missing=1
  done < <(tar -tf "$part" 2>/dev/null)
  if [ "$missing" = 0 ]; then
    rm -f "$part"
    echo "unpacked $part back"
  else
    echo "<3>$part still holds files of its game; unpack it with tar -xf $part --skip-old-files -C $dir" >&2
    failed=1
  fi
}

part=
failed=0
trap '[ -z "$part" ] || restore "$part"' EXIT
# entries that failed or clash in this run: tried again on the next start
declare -A skip

# a run stopped before it could unpack
for part in "$STAGING"/*/*.tar.part; do
  if [ -e "$part" ]; then
    restore "$part"
  fi
done
part=

# Questarr writes for a while after the trigger: pack what has settled, wait for the rest
while :; do
  pending=0
  for entry in "$STAGING"/*/*; do
    [ -e "$entry" ] || continue
    [ -z "${skip[$entry]:-}" ] || continue
    case $entry in *.tar.part) continue ;; esac
    name=${entry##*/}
    # unpacking keeps the files' old times, so only a recent ctime shows it is still being written
    if [ -n "$(find "$entry" -cmin -3 -print -quit)" ]; then
      pending=1
      continue
    fi
    target="$LIBRARY/$name"
    [ -f "$entry" ] || target="$target.tar"
    if [ -e "$target" ]; then
      echo "<4>$target exists, so $entry stays; remove one of them"
      skip[$entry]=1
      continue
    fi
    # a single-file release (an archive or setup GameVault reads as it is) only moves, on the same disk
    if [ -f "$entry" ]; then
      mv "$entry" "$target"
      echo "moved $name"
      continue
    fi
    # each file leaves the folder once it is in the tar, so the space needs room only for the largest
    need=$(find "$entry" -type f -printf '%s\n' | sort -n | tail -n 1)
    if [ "${need:-0}" -gt "$(room)" ]; then
      echo "<4>no room in the games space to pack $entry ($need bytes for its largest file)"
      skip[$entry]=1
      continue
    fi
    # next to the folder, so a stopped run finds it; same space as the library, so the move is a rename
    part="$entry.tar.part"
    if ! tar -cf "$part" --remove-files -C "${entry%/*}" "$name"; then
      echo "<3>packing $entry failed" >&2
      restore "$part"
      part=
      failed=1
      skip[$entry]=1
      continue
    fi
    mv "$part" "$target"
    part=
    echo "packed $name"
  done
  [ "$pending" = 1 ] || break
  sleep 60
done

exit "$failed"
