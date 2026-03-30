#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT_PATH="$ROOT_DIR/shellswitch.sh"
TEST_TMPDIR=""

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

assert_file_exists() {
  [[ -f $1 ]] || fail "Expected file to exist: $1"
}

assert_contains() {
  local file=$1
  local needle=$2

  grep -F -- "$needle" "$file" >/dev/null 2>&1 || fail "Expected '$needle' in $file"
}

assert_eq() {
  local actual=$1
  local expected=$2
  local context=${3:-}

  [[ $actual == "$expected" ]] || fail "Expected '$expected' but got '$actual'${context:+ ($context)}"
}

assert_ge() {
  local actual=$1
  local minimum=$2
  local context=${3:-}

  (( actual >= minimum )) || fail "Expected $actual to be >= $minimum${context:+ ($context)}"
}

cleanup() {
  if [[ -n ${TEST_TMPDIR:-} && -d ${TEST_TMPDIR:-} ]]; then
    rm -rf "$TEST_TMPDIR"
  fi
}

trap cleanup EXIT

new_test_env() {
  cleanup
  TEST_TMPDIR="$(mktemp -d)"
}

run_shellswitch() {
  env \
    SHELLSWITCH_BASH_HISTORY="$TEST_TMPDIR/bash_history" \
    SHELLSWITCH_ZSH_HISTORY="$TEST_TMPDIR/zsh_history" \
    SHELLSWITCH_UNIFIED_HISTORY="$TEST_TMPDIR/unified_history" \
    SHELLSWITCH_BACKUP_DIR="$TEST_TMPDIR/backups" \
    "$SCRIPT_PATH" "$@"
}

test_timestamped_sync() {
  new_test_env

  printf '#1700000000\nls -la\n#1700000001\necho bash\n' > "$TEST_TMPDIR/bash_history"
  printf ': 1700000002:0;echo zsh\n: 1700000003:0;printf '\''z1\nz2'\''\n' > "$TEST_TMPDIR/zsh_history"

  run_shellswitch sync > "$TEST_TMPDIR/sync.log"

  assert_file_exists "$TEST_TMPDIR/unified_history"
  assert_contains "$TEST_TMPDIR/unified_history" 'echo bash'
  assert_contains "$TEST_TMPDIR/unified_history" 'echo zsh'
  assert_contains "$TEST_TMPDIR/unified_history" "printf 'z1"
  assert_eq "$(grep -c '^#' "$TEST_TMPDIR/unified_history")" "4" "unified timestamp count"
  assert_eq "$(grep -c '^: ' "$TEST_TMPDIR/zsh_history")" "4" "zsh timestamp count"
  assert_ge "$(find "$TEST_TMPDIR/backups" -maxdepth 1 -type f | wc -l)" 2 "backup file count"
}

test_plain_history_check_and_sync() {
  new_test_env

  printf 'ls -la\necho bash\n' > "$TEST_TMPDIR/bash_history"
  printf 'echo zsh\npwd\n' > "$TEST_TMPDIR/zsh_history"

  run_shellswitch check > "$TEST_TMPDIR/check.log"
  assert_contains "$TEST_TMPDIR/check.log" 'Preflight passed.'

  run_shellswitch sync > /dev/null

  assert_file_exists "$TEST_TMPDIR/unified_history"
  assert_eq "$(grep -c '^#' "$TEST_TMPDIR/unified_history")" "4" "plain-history unified count"
  assert_contains "$TEST_TMPDIR/unified_history" 'ls -la'
  assert_contains "$TEST_TMPDIR/unified_history" 'echo zsh'
  assert_contains "$TEST_TMPDIR/unified_history" 'pwd'
}

test_sync_is_idempotent() {
  new_test_env

  printf '#1700000000\nls -la\n#1700000001\necho bash\n' > "$TEST_TMPDIR/bash_history"
  printf ': 1700000002:0;echo zsh\n' > "$TEST_TMPDIR/zsh_history"

  run_shellswitch sync > /dev/null
  cp "$TEST_TMPDIR/unified_history" "$TEST_TMPDIR/unified_before"
  cp "$TEST_TMPDIR/bash_history" "$TEST_TMPDIR/bash_before"
  cp "$TEST_TMPDIR/zsh_history" "$TEST_TMPDIR/zsh_before"

  run_shellswitch sync > /dev/null

  cmp -s "$TEST_TMPDIR/unified_before" "$TEST_TMPDIR/unified_history" || fail 'Unified history changed on second sync'
  cmp -s "$TEST_TMPDIR/bash_before" "$TEST_TMPDIR/bash_history" || fail 'Bash history changed on second sync'
  cmp -s "$TEST_TMPDIR/zsh_before" "$TEST_TMPDIR/zsh_history" || fail 'zsh history changed on second sync'
}

main() {
  bash -n "$SCRIPT_PATH"
  test_timestamped_sync
  test_plain_history_check_and_sync
  test_sync_is_idempotent
  printf 'All tests passed.\n'
}

main "$@"
