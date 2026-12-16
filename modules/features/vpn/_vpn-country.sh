# Read by modules/features/vpn/client.nix: for a dial, steps the country, toggles, prints the state.

# the country chosen while none is up
state=${XDG_STATE_HOME:-$HOME/.local/state}/vpn-country

fail() {
  echo "<3>vpn-country: $1" >&2
  exit 1
}

# "<name> <state>" per AirVPN profile (NetworkManager's WireGuard connections named airvpn-<cc>), by name
connections=$(nmcli -t -f NAME,TYPE,STATE connection show)
mapfile -t profiles < <(awk -F : '$2 == "wireguard" && $1 ~ /^airvpn-/ { print $1, $3 }' <<<"$connections" | sort)
names=()
up=()
level=off
for line in "${profiles[@]}"; do
  names+=("${line%% *}")
  case ${line#* } in
    activated)
      up+=("${line%% *}")
      level=on
      ;;
    activating)
      up+=("${line%% *}")
      [ "$level" = on ] || level=warn
      ;;
    deactivating) [ "$level" = on ] || level=warn ;;
  esac
done

chosen=${up[0]:-}
[ -n "$chosen" ] || chosen=$(cat "$state" 2>/dev/null || true)

choose() {
  mkdir -p "${state%/*}"
  echo "$1" >"$state"
}

case "${1:-show}" in
  next | prev)
    [ ${#names[@]} -gt 0 ] || fail "no AirVPN profile; import one: nmcli connection import type wireguard file airvpn-<cc>.conf, then nmcli connection modify airvpn-<cc> connection.autoconnect no"
    step=${2:-1}
    [[ $step =~ ^[0-9]+$ ]] || fail "'$step' is not a number of steps"
    [ "$1" = prev ] && step=$((-step))
    # with none chosen, next starts at the first and prev at the last
    index=-1
    for i in "${!names[@]}"; do
      [ "${names[$i]}" = "$chosen" ] && index=$i
    done
    [ "$index" = -1 ] && [ "$1" = prev ] && index=0
    index=$((((index + step) % ${#names[@]} + ${#names[@]}) % ${#names[@]}))
    choose "${names[$index]}"
    # only one full tunnel at a time: the old one is down before the next comes up
    if [ ${#up[@]} -gt 0 ]; then
      for name in "${up[@]}"; do
        nmcli connection down id "$name" >/dev/null
      done
      nmcli connection up id "${names[$index]}" >/dev/null
    fi
    ;;
  toggle)
    [ ${#names[@]} -gt 0 ] || fail "no AirVPN profile; import one: nmcli connection import type wireguard file airvpn-<cc>.conf, then nmcli connection modify airvpn-<cc> connection.autoconnect no"
    if [ ${#up[@]} -gt 0 ]; then
      choose "${up[0]}"
      for name in "${up[@]}"; do
        nmcli connection down id "$name" >/dev/null
      done
    else
      printf '%s\n' "${names[@]}" | grep -qxF -- "$chosen" || chosen=${names[0]}
      choose "$chosen"
      nmcli connection up id "$chosen" >/dev/null
    fi
    ;;
  show)
    printf '%s\n' "${names[@]}" | grep -qxF -- "$chosen" || chosen=${names[0]:-}
    code=${chosen#airvpn-}
    code=${code^^}
    echo "$level ${code:-none}"
    ;;
  *)
    fail "unknown command '$1', expected next|prev [n], toggle or show"
    ;;
esac
