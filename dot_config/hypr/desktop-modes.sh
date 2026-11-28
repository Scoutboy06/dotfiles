#!/bin/bash
set -euo pipefail

state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy"
state="$state_dir/desktop-modes"
legacy="$state_dir/toggles/hypr/series-workspaces.lua"

read_mode() {
  workspace=original
  layout=original
  if [[ -s $state ]]; then
    read -r workspace layout <"$state"
  fi
}

status() {
  local effective=$workspace
  if [[ $effective == original ]]; then
    if [[ -f $legacy ]]; then effective=series; else effective=split; fi
  fi
  printf '%s %s %s\n' "$workspace" "$layout" "$effective"
}

if [[ ${1:-} == status ]]; then
  read_mode
  status
  exit
fi

mkdir -p "$state_dir"
exec 9>"${XDG_RUNTIME_DIR:-/tmp}/hypr-workspace-mode.lock"
flock -n 9 || { echo "Another desktop mode switch is running." >&2; exit 1; }
read_mode
old_workspace=$workspace
old_layout=$layout

case ${1:-} in
  workspace) workspace=${2:-} ;;
  layout) layout=${2:-} ;;
  restore) workspace=original; layout=original ;;
  toggle)
    if [[ $workspace == series ]]; then workspace=split; else workspace=series; fi
    ;;
  *) echo "Usage: desktop-modes.sh status|workspace MODE|layout MODE|restore" >&2; exit 2 ;;
esac

case $workspace in original|series|split|independent|linked|global) ;; *) exit 2 ;; esac
case $layout in original|tile-tile|tile-scroll|scroll-tile|scroll-scroll|tile-float) ;; *) exit 2 ;; esac

if [[ $workspace == "$old_workspace" && $layout == "$old_layout" ]]; then
  status
  exit
fi

if [[ $workspace != "$old_workspace" && $workspace != original ]]; then
  hyprctl monitors -j | jq -e 'map(.name) | (index("DP-1") != null and index("HDMI-A-1") != null)' >/dev/null \
    || { echo "Connect DP-1 and HDMI-A-1 before switching workspace modes." >&2; exit 1; }
fi

write_mode() {
  if [[ $1 == original && $2 == original ]]; then
    rm -f -- "$state"
  else
    local temporary
    temporary=$(mktemp "$state.XXXXXX")
    printf '%s %s\n' "$1" "$2" >"$temporary"
    mv -f -- "$temporary" "$state"
  fi
}

apply_config() {
  local errors result
  [[ $(hyprctl reload config-only) == ok ]] || return 1
  errors=$(hyprctl configerrors) || return 1
  if [[ -n ${errors//[[:space:]]/} ]]; then
    printf '%s\n' "$errors" >&2
    return 1
  fi
  result=$(hyprctl repl 'return elias_desktop_modes.reconcile()') || return 1
  if [[ $result != ok ]]; then
    printf '%s\n' "$result" >&2
    return 1
  fi
}

write_mode "$workspace" "$layout"
if ! apply_config; then
  write_mode "$old_workspace" "$old_layout"
  apply_config || true
  echo "Hyprland could not apply the selected desktop mode." >&2
  exit 1
fi
status
