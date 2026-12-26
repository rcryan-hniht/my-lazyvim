#!/usr/bin/env bash
set -euo pipefail

RAW_CONFIG="$HOME/.config/ghostty/nvim-opacity.conf"
CONFIG_PATH="$(realpath -m "$RAW_CONFIG" 2>/dev/null || printf '%s' "$RAW_CONFIG")"

MIN_PCT=10
MAX_PCT=100
BAR_WIDTH=20

clamp_pct() {
  local pct="$1"
  if ((pct < MIN_PCT)); then pct=$MIN_PCT; fi
  if ((pct > MAX_PCT)); then pct=$MAX_PCT; fi
  printf '%d' "$pct"
}

parse_pct() {
  local raw="$1"
  raw="${raw%%#*}"
  raw="${raw//[[:space:]]/}"
  if [[ "$raw" =~ ^([0-9]*)\.?([0-9]*)$ ]] && [[ -n "${BASH_REMATCH[1]}${BASH_REMATCH[2]}" ]]; then
    local whole="${BASH_REMATCH[1]:-0}"
    local frac="${BASH_REMATCH[2]:-00}"
    frac="${frac}00"
    frac="${frac:0:2}"
    local pct=$((10#$whole * 100 + 10#$frac))
    clamp_pct "$pct"
    return 0
  fi
  printf '%d' "$MAX_PCT"
}

format_opacity() {
  local pct="$1"
  if ((pct >= 100)); then
    printf '1.00'
  else
    printf '0.%02d' "$pct"
  fi
}

read_opacity_pct() {
  if [[ ! -f "$CONFIG_PATH" ]]; then
    printf '%d' "$MAX_PCT"
    return 0
  fi

  local last_val=""
  local line
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ ! "$line" =~ ^[[:space:]]*# ]] && [[ "$line" =~ ^[[:space:]]*background-opacity[[:space:]]*=[[:space:]]*(.*)$ ]]; then
      last_val="${BASH_REMATCH[1]}"
    fi
  done <"$CONFIG_PATH"

  if [[ -z "$last_val" ]]; then
    printf '%d' "$MAX_PCT"
  else
    parse_pct "$last_val"
  fi
}

write_opacity_pct() {
  local pct
  pct="$(clamp_pct "$1")"
  local val
  val="$(format_opacity "$pct")"
  local new_line="background-opacity = ${val}"

  mkdir -p "$(dirname "$CONFIG_PATH")"

  local -a lines=()
  local has_uncommented=0
  if [[ -f "$CONFIG_PATH" ]]; then
    local line
    while IFS= read -r line || [[ -n "$line" ]]; do
      lines+=("$line")
      if [[ ! "$line" =~ ^[[:space:]]*# ]] && [[ "$line" =~ ^[[:space:]]*background-opacity[[:space:]]*= ]]; then
        has_uncommented=1
      fi
    done <"$CONFIG_PATH"
  fi

  local -a out=()
  local replaced=0
  local line

  if ((has_uncommented)); then
    for line in "${lines[@]}"; do
      if [[ ! "$line" =~ ^[[:space:]]*# ]] && [[ "$line" =~ ^[[:space:]]*background-opacity[[:space:]]*= ]]; then
        if ((replaced == 0)); then
          out+=("$new_line")
          replaced=1
        fi
      else
        out+=("$line")
      fi
    done
  else
    for line in "${lines[@]}"; do
      if ((replaced == 0)) && [[ "$line" =~ ^[[:space:]]*#[[:space:]]*background-opacity[[:space:]]*= ]]; then
        out+=("$new_line")
        replaced=1
      else
        out+=("$line")
      fi
    done
    if ((replaced == 0)); then
      out+=("$new_line")
    fi
  fi

  local has_cells=0
  for line in "${out[@]}"; do
    if [[ ! "$line" =~ ^[[:space:]]*# ]] && [[ "$line" =~ ^[[:space:]]*background-opacity-cells[[:space:]]*= ]]; then
      has_cells=1
      break
    fi
  done
  if ((has_cells == 0)); then
    out+=("background-opacity-cells = false")
  fi

  printf '%s\n' "${out[@]}" >"${CONFIG_PATH}.tmp.$$"
  mv -f "${CONFIG_PATH}.tmp.$$" "$CONFIG_PATH"
  pkill -USR2 -f 'ghostty.*nvim-opacity\.conf' 2>/dev/null || true
}

render() {
  local pct="$1"
  local val
  val="$(format_opacity "$pct")"
  local filled=$(((pct * BAR_WIDTH + 50) / 100))
  local empty=$((BAR_WIDTH - filled))

  local bar_filled="" bar_empty=""
  local i
  for ((i = 0; i < filled; i++)); do
    bar_filled+="█"
  done
  for ((i = 0; i < empty; i++)); do
    bar_empty+="░"
  done

  printf '\033[2J\033[H'
  printf '\n'
  printf '  \033[1mTmux & Neovim Opacity\033[0m\n'
  printf '  [\033[36m%s\033[90m%s\033[0m] \033[1m%3d%% (%s)\033[0m\n' "$bar_filled" "$bar_empty" "$pct" "$val"
  printf '\n'
  printf '  \033[2mh/l/-/+ ±5%%   H/L ±1%%   min 10%%\033[0m\n'
  printf '  \033[2m0 75%%  1/r 100%%  q/Esc/Enter quit\033[0m\n'
}

ORIG_STTY="$(stty -g 2>/dev/null || true)"
cleanup() {
  if [[ -n "${ORIG_STTY:-}" ]]; then
    stty "$ORIG_STTY" 2>/dev/null || true
  fi
  printf '\033[?25h\033[0m'
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

stty -echo 2>/dev/null || true
printf '\033[?25l'

current_pct="$(read_opacity_pct)"

set_pct() {
  local next
  next="$(clamp_pct "$1")"
  if ((next != current_pct)); then
    current_pct="$next"
    write_opacity_pct "$current_pct"
  else
    # Still apply if user explicitly pressed reset/preset and config was commented out
    write_opacity_pct "$current_pct"
  fi
}

step_pct() {
  local delta="$1"
  local next
  next="$(clamp_pct $((current_pct + delta)))"
  if ((next != current_pct)); then
    current_pct="$next"
    write_opacity_pct "$current_pct"
  fi
}

render "$current_pct"

while true; do
  key=""
  IFS= read -rsn1 key || break

  if [[ "$key" == $'\x1b' ]]; then
    next1=""
    if IFS= read -rsn1 -t 0.05 next1; then
      if [[ "$next1" == "[" ]]; then
        # Read full CSI sequence up to final byte (0x40..0x7E)
        seq=""
        ch=""
        while IFS= read -rsn1 -t 0.05 ch; do
          seq+="$ch"
          case "$ch" in
          [0-9\;:\<\=\>?]) ;;
          *) break ;;
          esac
          if ((${#seq} >= 24)); then
            break
          fi
        done
        case "$seq" in
        D | 1\;*D)
          if [[ "$seq" == "1;2D" ]]; then step_pct -1; else step_pct -5; fi
          ;;
        C | 1\;*C)
          if [[ "$seq" == "1;2C" ]]; then step_pct 1; else step_pct 5; fi
          ;;
        27u | 27\;*u | 13u | 13\;*u | 113u | 113\;*u | 81u | 81\;*u | 99\;5u | 100\;5u)
          break
          ;;
        esac
      elif [[ "$next1" == "O" ]]; then
        next2=""
        IFS= read -rsn1 -t 0.05 next2 || true
        case "$next2" in
        D) step_pct -5 ;;
        C) step_pct 5 ;;
        esac
      elif [[ "$next1" == $'\x1b' ]]; then
        break
      fi
    else
      break
    fi
    render "$current_pct"
    continue
  fi

  case "$key" in
  "" | $'\r' | $'\n' | $'\x03' | $'\x04' | q | Q) break ;;
  h | -) step_pct -5 ;;
  l | + | =) step_pct 5 ;;
  H) step_pct -1 ;;
  L) step_pct 1 ;;
  r | 1) set_pct 100 ;;
  0) set_pct 75 ;;
  esac

  render "$current_pct"
done
