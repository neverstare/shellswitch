#!/usr/bin/env bash

set -u
set -o pipefail

if (( BASH_VERSINFO[0] < 4 )); then
  printf 'shellswitch requires Bash 4 or newer.\n' >&2
  exit 1
fi

readonly VERSION="4.0.0"
readonly BASH_HISTORY="${SHELLSWITCH_BASH_HISTORY:-$HOME/.bash_history}"
readonly ZSH_HISTORY="${SHELLSWITCH_ZSH_HISTORY:-$HOME/.zsh_history}"
readonly UNIFIED_HISTORY="${SHELLSWITCH_UNIFIED_HISTORY:-$HOME/.unified_history}"
readonly BACKUP_DIR="${SHELLSWITCH_BACKUP_DIR:-$HOME/.shellswitch_backups}"

CURRENT_SHELL=""

if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
  readonly BOLD=$'\033[1m'
  readonly GREEN=$'\033[0;32m'
  readonly CYAN=$'\033[0;36m'
  readonly YELLOW=$'\033[1;33m'
  readonly RED=$'\033[0;31m'
  readonly DIM=$'\033[2m'
  readonly RESET=$'\033[0m'
else
  readonly BOLD=""
  readonly GREEN=""
  readonly CYAN=""
  readonly YELLOW=""
  readonly RED=""
  readonly DIM=""
  readonly RESET=""
fi

declare -a KNOWN_KEYS=()
declare -A KEY_TS=()
declare -A KEY_B64=()
declare -A KEY_FIRST_SEEN=()
NEXT_KEY_SEQ=0

print_line() {
  printf '%b\n' "$1"
}

info() {
  print_line "  ${CYAN}$1${RESET}"
}

success() {
  print_line "  ${GREEN}$1${RESET}"
}

warn() {
  print_line "  ${YELLOW}$1${RESET}"
}

error() {
  print_line "  ${RED}$1${RESET}" >&2
}

die() {
  error "$1"
  exit 1
}

command_exists() {
  command -v "$1" >/dev/null 2>&1
}

encode_base64() {
  command_exists base64 || die "The 'base64' command is required."
  printf '%s' "$1" | base64 | tr -d '\n'
}

decode_base64() {
  command_exists base64 || die "The 'base64' command is required."
  if printf '' | base64 -d >/dev/null 2>&1; then
    printf '%s' "$1" | base64 -d
    return
  fi
  if printf '' | base64 -D >/dev/null 2>&1; then
    printf '%s' "$1" | base64 -D
    return
  fi
  die "This system base64 utility cannot decode history records."
}

get_file_mtime() {
  local file=$1

  if [[ ! -e $file ]]; then
    date +%s
    return
  fi

  if stat -c %Y "$file" >/dev/null 2>&1; then
    stat -c %Y "$file"
    return
  fi

  if stat -f %m "$file" >/dev/null 2>&1; then
    stat -f %m "$file"
    return
  fi

  date +%s
}

count_lines() {
  local file=$1

  if [[ -f $file ]]; then
    wc -l < "$file"
  else
    printf '0\n'
  fi
}

estimate_plain_history_base() {
  local file=$1
  local bias=${2:-0}
  local file_mtime line_total base_ts

  file_mtime=$(get_file_mtime "$file")
  line_total=$(count_lines "$file")
  base_ts=$((file_mtime - line_total + bias))

  if (( base_ts < 1 )); then
    base_ts=1
  fi

  printf '%s\n' "$base_ts"
}

get_login_shell_path() {
  local shell_path=""

  if command_exists getent; then
    shell_path=$(getent passwd "$USER" | awk -F: '{print $7}')
  fi

  if [[ -z $shell_path && -r /etc/passwd ]]; then
    shell_path=$(awk -F: -v user="$USER" '$1 == user { print $7; exit }' /etc/passwd)
  fi

  if [[ -z $shell_path ]]; then
    shell_path="${SHELL:-}"
  fi

  printf '%s\n' "$shell_path"
}

get_current_shell() {
  local shell_path

  shell_path=$(get_login_shell_path)
  if [[ -n $shell_path ]]; then
    basename "$shell_path"
  else
    printf 'unknown\n'
  fi
}

refresh_current_shell() {
  CURRENT_SHELL=$(get_current_shell)
}

resolve_shell_path() {
  local shell_name=$1
  local shell_path

  shell_path=$(command -v "$shell_name" 2>/dev/null || true)
  [[ -n $shell_path ]] || return 1
  printf '%s\n' "$shell_path"
}

is_shell_allowed_for_chsh() {
  local shell_path=$1

  if command_exists chsh && chsh -l >/dev/null 2>&1; then
    chsh -l 2>/dev/null | tr ' ' '\n' | grep -Fx -- "$shell_path" >/dev/null 2>&1 && return 0
  fi

  [[ -r /etc/shells ]] && grep -Fx -- "$shell_path" /etc/shells >/dev/null 2>&1 && return 0
  return 1
}

validate_target_shell() {
  local shell_name=$1
  local shell_path

  shell_path=$(resolve_shell_path "$shell_name") || die "Could not find '$shell_name' on PATH."

  if [[ ! -x $shell_path ]]; then
    die "Resolved shell path is not executable: $shell_path"
  fi

  if ! is_shell_allowed_for_chsh "$shell_path"; then
    die "$shell_path is not listed in /etc/shells (or chsh -l), so chsh will usually reject it."
  fi

  printf '%s\n' "$shell_path"
}

check_target_shell_status() {
  local shell_name=$1
  local shell_path

  shell_path=$(resolve_shell_path "$shell_name" 2>/dev/null || true)
  if [[ -z $shell_path ]]; then
    error "Target shell '$shell_name' was not found on PATH."
    return 1
  fi

  if [[ ! -x $shell_path ]]; then
    error "Target shell '$shell_name' is not executable: $shell_path"
    return 1
  fi

  if ! is_shell_allowed_for_chsh "$shell_path"; then
    error "Target shell '$shell_name' is not listed in /etc/shells: $shell_path"
    return 1
  fi

  success "Target shell '$shell_name' is available for chsh: $shell_path"
  return 0
}

backup_file() {
  local src=$1
  local dest=$2

  if [[ -f $src ]]; then
    cp -p "$src" "$dest" || die "Failed to back up $src to $dest"
  fi
}

backup_histories() {
  local ts

  mkdir -p "$BACKUP_DIR" || die "Failed to create backup directory: $BACKUP_DIR"
  ts=$(date +"%Y%m%d_%H%M%S")

  backup_file "$BASH_HISTORY" "$BACKUP_DIR/bash_history_${ts}"
  backup_file "$ZSH_HISTORY" "$BACKUP_DIR/zsh_history_${ts}"
  backup_file "$UNIFIED_HISTORY" "$BACKUP_DIR/unified_history_${ts}"

  print_line "  ${DIM}Backups saved in ${BACKUP_DIR}${RESET}"
}

reset_history_index() {
  KNOWN_KEYS=()
  KEY_TS=()
  KEY_B64=()
  KEY_FIRST_SEEN=()
  NEXT_KEY_SEQ=0
}

remember_key() {
  local key=$1
  local ts=$2
  local b64=$3

  if [[ -z ${KEY_FIRST_SEEN[$key]+x} ]]; then
    KEY_FIRST_SEEN["$key"]=$NEXT_KEY_SEQ
    KEY_TS["$key"]=$ts
    KEY_B64["$key"]=$b64
    KNOWN_KEYS+=("$key")
    ((NEXT_KEY_SEQ += 1))
  fi
}

register_record() {
  local map_name=$1
  local ts=$2
  local cmd=$3
  local b64 key
  local -n count_map="$map_name"

  [[ -n $cmd ]] || return 0

  b64=$(encode_base64 "$cmd")
  key="${ts}"$'\t'"${b64}"

  count_map["$key"]=$(( ${count_map["$key"]:-0} + 1 ))
  remember_key "$key" "$ts" "$b64"
}

collect_bash_history() {
  local file=$1
  local map_name=$2
  local plain_bias=${3:-0}
  local line next_plain_ts current_ts="" current_cmd=""
  local timestamp_mode=0

  [[ -f $file ]] || return 0

  next_plain_ts=$(estimate_plain_history_base "$file" "$plain_bias")
  while IFS= read -r line || [[ -n $line ]]; do
    if [[ $line =~ ^#([0-9]+)$ ]]; then
      if (( timestamp_mode )) && [[ -n $current_cmd ]]; then
        register_record "$map_name" "$current_ts" "$current_cmd"
        current_cmd=""
      fi
      current_ts=${BASH_REMATCH[1]}
      timestamp_mode=1
      continue
    fi

    if (( timestamp_mode )); then
      if [[ -z $current_cmd ]]; then
        current_cmd=$line
      else
        current_cmd+=$'\n'"$line"
      fi
    else
      register_record "$map_name" "$next_plain_ts" "$line"
      ((next_plain_ts += 1))
    fi
  done < "$file"

  if (( timestamp_mode )) && [[ -n $current_cmd ]]; then
    register_record "$map_name" "$current_ts" "$current_cmd"
  fi
}

collect_zsh_history() {
  local file=$1
  local map_name=$2
  local plain_bias=${3:-0}
  local line next_plain_ts current_ts="" current_cmd=""
  local extended_mode=0
  local extended_regex='^: ([0-9]+):[0-9]+;(.*)$'

  [[ -f $file ]] || return 0

  next_plain_ts=$(estimate_plain_history_base "$file" "$plain_bias")
  while IFS= read -r line || [[ -n $line ]]; do
    if [[ $line =~ $extended_regex ]]; then
      if (( extended_mode )) && [[ -n $current_cmd ]]; then
        register_record "$map_name" "$current_ts" "$current_cmd"
      fi
      current_ts=${BASH_REMATCH[1]}
      current_cmd=${BASH_REMATCH[2]}
      extended_mode=1
      continue
    fi

    if (( extended_mode )); then
      current_cmd+=$'\n'"$line"
    else
      register_record "$map_name" "$next_plain_ts" "$line"
      ((next_plain_ts += 1))
    fi
  done < "$file"

  if (( extended_mode )) && [[ -n $current_cmd ]]; then
    register_record "$map_name" "$current_ts" "$current_cmd"
  fi
}

write_bash_history_file() {
  local out_file=$1
  local map_name=$2
  local index_file output_file key count
  local -n count_map="$map_name"

  index_file=$(mktemp) || die "Could not create a temporary file."
  output_file=$(mktemp) || {
    rm -f "$index_file"
    die "Could not create a temporary file."
  }

  for key in "${KNOWN_KEYS[@]}"; do
    count=${count_map[$key]:-0}
    (( count > 0 )) || continue
    printf '%s\t%s\t%s\n' "${KEY_TS[$key]}" "${KEY_FIRST_SEEN[$key]}" "${KEY_B64[$key]}" >> "$index_file"
  done

  LC_ALL=C sort -n -k1,1 -k2,2n "$index_file" |
    while IFS=$'\t' read -r ts seq b64; do
      key="${ts}"$'\t'"${b64}"
      count=${count_map[$key]:-0}
      while (( count > 0 )); do
        printf '#%s\n' "$ts"
        decode_base64 "$b64"
        printf '\n'
        ((count -= 1))
      done
    done > "$output_file"

  chmod 600 "$output_file" 2>/dev/null || true
  mv "$output_file" "$out_file" || {
    rm -f "$output_file" "$index_file"
    die "Failed to write history file: $out_file"
  }
  rm -f "$index_file"
}

write_zsh_history_file() {
  local out_file=$1
  local map_name=$2
  local index_file output_file key count
  local -n count_map="$map_name"

  index_file=$(mktemp) || die "Could not create a temporary file."
  output_file=$(mktemp) || {
    rm -f "$index_file"
    die "Could not create a temporary file."
  }

  for key in "${KNOWN_KEYS[@]}"; do
    count=${count_map[$key]:-0}
    (( count > 0 )) || continue
    printf '%s\t%s\t%s\n' "${KEY_TS[$key]}" "${KEY_FIRST_SEEN[$key]}" "${KEY_B64[$key]}" >> "$index_file"
  done

  LC_ALL=C sort -n -k1,1 -k2,2n "$index_file" |
    while IFS=$'\t' read -r ts seq b64; do
      key="${ts}"$'\t'"${b64}"
      count=${count_map[$key]:-0}
      while (( count > 0 )); do
        printf ': %s:0;' "$ts"
        decode_base64 "$b64"
        printf '\n'
        ((count -= 1))
      done
    done > "$output_file"

  chmod 600 "$output_file" 2>/dev/null || true
  mv "$output_file" "$out_file" || {
    rm -f "$output_file" "$index_file"
    die "Failed to write history file: $out_file"
  }
  rm -f "$index_file"
}

sum_record_counts() {
  local map_name=$1
  local key total=0
  local -n count_map="$map_name"

  for key in "${!count_map[@]}"; do
    (( total += count_map[$key] ))
  done

  printf '%s\n' "$total"
}

rebuild_unified_history() {
  local -A unified_counts=()
  local -A bash_counts=()
  local -A zsh_counts=()
  local -A merged_counts=()
  local key merged_count
  local unified_count bash_count zsh_count
  local merged_total

  reset_history_index
  collect_bash_history "$UNIFIED_HISTORY" unified_counts 172800
  collect_bash_history "$BASH_HISTORY" bash_counts 0
  collect_zsh_history "$ZSH_HISTORY" zsh_counts 86400

  for key in "${KNOWN_KEYS[@]}"; do
    unified_count=${unified_counts[$key]:-0}
    bash_count=${bash_counts[$key]:-0}
    zsh_count=${zsh_counts[$key]:-0}

    merged_count=$unified_count
    (( bash_count > merged_count )) && merged_count=$bash_count
    (( zsh_count > merged_count )) && merged_count=$zsh_count

    merged_counts["$key"]=$merged_count
  done

  write_bash_history_file "$UNIFIED_HISTORY" merged_counts
  merged_total=$(sum_record_counts merged_counts)
  success "Unified history rebuilt with ${merged_total} entries."
}

refresh_bash_history_from_unified() {
  local -A unified_counts=()

  reset_history_index
  collect_bash_history "$UNIFIED_HISTORY" unified_counts 172800
  write_bash_history_file "$BASH_HISTORY" unified_counts
  success "Bash history refreshed from unified history."
}

refresh_zsh_history_from_unified() {
  local -A unified_counts=()

  reset_history_index
  collect_bash_history "$UNIFIED_HISTORY" unified_counts 172800
  write_zsh_history_file "$ZSH_HISTORY" unified_counts
  success "Zsh history refreshed from unified history."
}

sync_histories() {
  info "Backing up history files..."
  backup_histories

  info "Rebuilding unified history..."
  rebuild_unified_history

  info "Refreshing shell history files..."
  refresh_bash_history_from_unified
  refresh_zsh_history_from_unified

  success "${BOLD}History sync complete.${RESET}"
}

install_zsh() {
  info "Detecting package manager..."

  if command_exists apt; then
    sudo apt install -y zsh
    return
  fi

  if command_exists dnf; then
    sudo dnf install -y zsh
    return
  fi

  if command_exists pacman; then
    sudo pacman -S --noconfirm zsh
    return
  fi

  if command_exists zypper; then
    sudo zypper install -y zsh
    return
  fi

  if command_exists apk; then
    sudo apk add zsh
    return
  fi

  if command_exists brew; then
    brew install zsh
    return
  fi

  die "Could not detect a supported package manager. Install zsh manually first."
}

check_zsh_installed() {
  if command_exists zsh; then
    return 0
  fi

  warn "zsh is not installed."

  if [[ ! -t 0 || ! -t 1 ]]; then
    return 1
  fi

  read -r -p "  Install zsh now? [y/N]: " confirm
  if [[ $confirm =~ ^[Yy]$ ]]; then
    install_zsh
    success "zsh installed successfully."
    return 0
  fi

  return 1
}

apply_login_shell_change() {
  local shell_path=$1

  command_exists chsh || die "The 'chsh' command is not available on this system."

  if chsh -s "$shell_path"; then
    success "Login shell changed to $(basename "$shell_path")."
    warn "Open a new terminal session or log out/in for the change to take effect."
    refresh_current_shell
  else
    die "chsh failed. Some systems require extra PAM or account configuration."
  fi
}

switch_to_zsh() {
  local zsh_path

  if ! check_zsh_installed; then
    die "Cannot switch to zsh because it is not installed."
  fi

  zsh_path=$(validate_target_shell zsh)
  sync_histories
  apply_login_shell_change "$zsh_path"
}

switch_to_bash() {
  local bash_path

  bash_path=$(validate_target_shell bash)
  sync_histories
  apply_login_shell_change "$bash_path"
}

count_history_entries() {
  local kind=$1
  local file=$2
  local -A counts=()

  reset_history_index
  case $kind in
    bash)
      collect_bash_history "$file" counts 0
      ;;
    zsh)
      collect_zsh_history "$file" counts 86400
      ;;
    *)
      die "Unsupported history kind: $kind"
      ;;
  esac

  sum_record_counts counts
}

show_history_file_status() {
  local label=$1
  local file=$2

  if [[ -f $file ]]; then
    print_line "  ${label}: ${file} ($(wc -c < "$file") bytes)"
  else
    print_line "  ${label}: ${file} (missing)"
  fi
}

run_preflight_check() {
  local failures=0
  local bash_entries zsh_entries unified_entries
  local required_cmd
  local required_cmds=(bash zsh chsh base64 mktemp sort stat)

  print_line ""
  print_line "  ${BOLD}Requirements${RESET}"
  for required_cmd in "${required_cmds[@]}"; do
    if command_exists "$required_cmd"; then
      success "$required_cmd found at $(command -v "$required_cmd")"
    else
      error "$required_cmd is required but not installed."
      ((failures += 1))
    fi
  done

  print_line ""
  print_line "  ${BOLD}Shell Validation${RESET}"
  check_target_shell_status bash || ((failures += 1))
  check_target_shell_status zsh || ((failures += 1))

  print_line ""
  print_line "  ${BOLD}History Files${RESET}"
  show_history_file_status "Bash" "$BASH_HISTORY"
  show_history_file_status "Zsh" "$ZSH_HISTORY"
  show_history_file_status "Unified" "$UNIFIED_HISTORY"

  bash_entries=$(count_history_entries bash "$BASH_HISTORY")
  zsh_entries=$(count_history_entries zsh "$ZSH_HISTORY")
  unified_entries=$(count_history_entries bash "$UNIFIED_HISTORY")
  print_line "  Parsed bash entries:    ${bash_entries}"
  print_line "  Parsed zsh entries:     ${zsh_entries}"
  print_line "  Parsed unified entries: ${unified_entries}"

  print_line ""
  if (( failures == 0 )); then
    success "${BOLD}Preflight passed.${RESET} The script is ready for sync and switch operations."
    return 0
  fi

  error "${BOLD}Preflight failed.${RESET} Fix the missing requirements above before switching shells."
  return 1
}

show_shell_info() {
  local shell_path bash_entries zsh_entries unified_entries

  shell_path=$(get_login_shell_path)
  bash_entries=$(count_history_entries bash "$BASH_HISTORY")
  zsh_entries=$(count_history_entries zsh "$ZSH_HISTORY")
  unified_entries=$(count_history_entries bash "$UNIFIED_HISTORY")

  print_line ""
  print_line "  ${BOLD}Shell${RESET}"
  print_line "  Active shell:   ${CURRENT_SHELL}"
  print_line "  Shell path:     ${shell_path:-unknown}"
  print_line ""
  print_line "  ${BOLD}History${RESET}"
  print_line "  Bash entries:   ${bash_entries}"
  print_line "  Zsh entries:    ${zsh_entries}"
  print_line "  Unified entries:${unified_entries}"
  print_line "  Backups:        ${BACKUP_DIR}"
  print_line ""
}

show_help() {
  print_line ""
  print_line "  ${BOLD}shellswitch v${VERSION}${RESET}"
  print_line "  Sync bash and zsh history, then switch your login shell safely."
  print_line ""
  print_line "  ${BOLD}Usage${RESET}"
  print_line "  ./shellswitch.sh                 interactive menu"
  print_line "  ./shellswitch.sh switch zsh      sync history, then switch to zsh"
  print_line "  ./shellswitch.sh switch bash     sync history, then switch to bash"
  print_line "  ./shellswitch.sh check           validate dependencies and shell targets"
  print_line "  ./shellswitch.sh sync            sync history only"
  print_line "  ./shellswitch.sh info            show shell and history stats"
  print_line "  ./shellswitch.sh help            show this help"
  print_line ""
  print_line "  ${BOLD}What changed in v${VERSION}${RESET}"
  print_line "  - History merges are timestamp-aware instead of alphabetically sorted."
  print_line "  - Bash timestamp lines and zsh EXTENDED_HISTORY lines are parsed correctly."
  print_line "  - Duplicate commands are preserved when they are distinct history records."
  print_line "  - chsh targets are validated against the system shell list before switching."
  print_line ""
  print_line "  ${BOLD}Recommended shell settings${RESET}"
  print_line "  Bash: set a non-empty HISTTIMEFORMAT so Bash keeps writing timestamps."
  print_line "  Zsh:  enable EXTENDED_HISTORY so zsh keeps writing timestamps."
  print_line ""
}

print_banner() {
  print_line ""
  print_line "  ${CYAN}${BOLD}shellswitch v${VERSION}${RESET}"
  print_line "  ${DIM}bash <-> zsh with history-safe sync${RESET}"
  print_line ""
}

show_status() {
  print_line "  ${BOLD}Active shell:${RESET} ${GREEN}${CURRENT_SHELL}${RESET}"
  print_line "  ${DIM}Backups: ${BACKUP_DIR}${RESET}"
  print_line ""
}

run_menu() {
  local choice

  if [[ -t 1 ]]; then
    clear
  fi

  print_banner
  show_status

  while true; do
    print_line "  ${BOLD}Choose an action${RESET}"
    print_line "  ${CYAN}[1]${RESET} Switch to zsh"
    print_line "  ${CYAN}[2]${RESET} Switch to bash"
    print_line "  ${CYAN}[3]${RESET} Show shell info"
    print_line "  ${CYAN}[4]${RESET} Sync history only"
    print_line "  ${CYAN}[5]${RESET} Help"
    print_line "  ${CYAN}[6]${RESET} Exit"
    print_line ""

    read -r -p "  Enter choice (1-6): " choice
    print_line ""

    case $choice in
      1)
        if [[ $CURRENT_SHELL == "zsh" ]]; then
          warn "Already using zsh as the login shell."
        else
          switch_to_zsh
        fi
        ;;
      2)
        if [[ $CURRENT_SHELL == "bash" ]]; then
          warn "Already using bash as the login shell."
        else
          switch_to_bash
        fi
        ;;
      3)
        show_shell_info
        ;;
      4)
        sync_histories
        ;;
      5)
        show_help
        ;;
      6)
        print_line "  ${CYAN}Bye.${RESET}"
        exit 0
        ;;
      *)
        warn "Invalid choice. Use 1 through 6."
        ;;
    esac

    print_line ""
    refresh_current_shell
  done
}

main() {
  refresh_current_shell

  case "${1:-menu}" in
    menu)
      run_menu
      ;;
    switch)
      case "${2:-}" in
        zsh)
          switch_to_zsh
          ;;
        bash)
          switch_to_bash
          ;;
        *)
          die "Use 'switch zsh' or 'switch bash'."
          ;;
      esac
      ;;
    sync)
      sync_histories
      ;;
    check)
      run_preflight_check
      ;;
    info)
      show_shell_info
      ;;
    help|-h|--help)
      show_help
      ;;
    *)
      die "Unknown command: $1"
      ;;
  esac
}

main "$@"
