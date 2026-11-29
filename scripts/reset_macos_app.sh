#!/usr/bin/env bash
# Copyright (c) 2026 brokengoose <brokengoose@users.noreply.github.com>
# SPDX-License-Identifier: MIT
#
# Resets FediCaption on macOS to a clean first-launch state by removing all
# settings, signed-in accounts/tokens, AI API keys, cached instance limits,
# on-demand AI media descriptions, media disk caches, and macOS container data.
#
# Usage:
#   ./scripts/reset_macos_app.sh [--dry-run] [--yes] [--launch] [--help]

set -euo pipefail

BUNDLE_ID="io.github.brokengoose.fedicaptionMobile"
APP_NAME="FediCaption"
LEGACY_PROCESS_NAME="fedicaption_mobile"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

DRY_RUN="false"
ASSUME_YES="false"
LAUNCH_AFTER="false"

usage() {
  cat <<'EOF'
Usage: reset_macos_app.sh [OPTIONS]

Removes all local FediCaption macOS settings, credentials, caches, and
container files so you can test the first-launch initial setup flow.

Options:
  -n, --dry-run   Show what would be stopped or removed without changing anything
  -y, --yes       Skip interactive confirmation prompt
      --launch    Launch FediCaption after resetting (prefers local build)
  -h, --help      Show this help message and exit
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -n|--dry-run)
      DRY_RUN="true"
      shift
      ;;
    -y|--yes)
      ASSUME_YES="true"
      shift
      ;;
    --launch)
      LAUNCH_AFTER="true"
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Error: Unknown option '$1'." >&2
      usage >&2
      exit 1
      ;;
  esac
done

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Error: This script is intended for macOS (Darwin) only." >&2
  exit 1
fi

CONTAINER_DIR="$HOME/Library/Containers/$BUNDLE_ID"
CONTAINER_PLIST="$CONTAINER_DIR/Data/Library/Preferences/$BUNDLE_ID.plist"

LIBRARY_PATHS=(
  "$CONTAINER_DIR"
  "$HOME/Library/Preferences/$BUNDLE_ID.plist"
  "$HOME/Library/Caches/$BUNDLE_ID"
  "$HOME/Library/Application Support/$BUNDLE_ID"
  "$HOME/Library/Saved Application State/$BUNDLE_ID.savedState"
  "$HOME/Library/HTTPStorages/$BUNDLE_ID"
  "$HOME/Library/WebKit/$BUNDLE_ID"
)

if [[ "$DRY_RUN" != "true" && "$ASSUME_YES" != "true" ]]; then
  cat <<EOF
WARNING: This will permanently delete all local $APP_NAME macOS data, including:
  - App settings and first-run setup state
  - Signed-in Mastodon accounts and access tokens
  - Saved AI provider API keys and model preferences
  - Cached Mastodon instance limits, AI media descriptions, and media files

Bundle ID: $BUNDLE_ID
EOF
  read -r -p "Continue? [y/N] " reply
  case "$reply" in
    [Yy]|[Yy][Ee][Ss]) ;;
    *)
      echo "Aborted. No files or settings were modified."
      exit 0
      ;;
  esac
fi

is_app_running() {
  pgrep -x "$APP_NAME" >/dev/null 2>&1 || pgrep -x "$LEGACY_PROCESS_NAME" >/dev/null 2>&1
}

quit_running_app() {
  echo "Step 1: Checking running $APP_NAME processes..."
  if ! is_app_running; then
    echo "  [absent] $APP_NAME is not currently running"
    return 0
  fi

  if [[ "$DRY_RUN" == "true" ]]; then
    echo "  [would stop] Running process ($APP_NAME)"
    return 0
  fi

  osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true

  local waited=0
  while is_app_running && [[ "$waited" -lt 15 ]]; do
    sleep 0.2
    waited=$((waited + 1))
  done

  if is_app_running; then
    pkill -x "$APP_NAME" >/dev/null 2>&1 || true
    pkill -x "$LEGACY_PROCESS_NAME" >/dev/null 2>&1 || true
    sleep 0.3
  fi

  if is_app_running; then
    echo "  [warn] $APP_NAME process is still running; reset may be incomplete." >&2
  else
    echo "  [stopped] $APP_NAME quit cleanly"
  fi
}

clear_defaults_domains() {
  echo "Step 2: Clearing UserDefaults preference domains..."
  if [[ "$DRY_RUN" == "true" ]]; then
    if [[ -e "$CONTAINER_PLIST" ]]; then
      echo "  [would clear] defaults domain $CONTAINER_PLIST"
    else
      echo "  [absent] $CONTAINER_PLIST"
    fi
    if defaults read "$BUNDLE_ID" >/dev/null 2>&1; then
      echo "  [would clear] defaults domain $BUNDLE_ID"
    else
      echo "  [absent] defaults domain $BUNDLE_ID"
    fi
    return 0
  fi

  if [[ -e "$CONTAINER_PLIST" ]]; then
    defaults delete "$CONTAINER_PLIST" >/dev/null 2>&1 || true
    echo "  [cleared] defaults domain $CONTAINER_PLIST"
  else
    echo "  [absent] $CONTAINER_PLIST"
  fi

  if defaults read "$BUNDLE_ID" >/dev/null 2>&1; then
    defaults delete "$BUNDLE_ID" >/dev/null 2>&1 || true
    echo "  [cleared] defaults domain $BUNDLE_ID"
  else
    echo "  [absent] defaults domain $BUNDLE_ID"
  fi
}

remove_path_if_present() {
  local target="$1"
  if [[ -e "$target" || -L "$target" ]]; then
    if [[ "$DRY_RUN" == "true" ]]; then
      echo "  [would remove] $target"
    else
      rm -rf "$target"
      echo "  [removed] $target"
    fi
  else
    echo "  [absent] $target"
  fi
}

collect_temp_dirs() {
  local raw_candidates=()
  if [[ -n "${TMPDIR:-}" ]]; then
    raw_candidates+=("${TMPDIR%/}")
  else
    raw_candidates+=("/tmp")
  fi

  local darwin_tmp=""
  darwin_tmp="$(getconf DARWIN_USER_TEMP_DIR 2>/dev/null || true)"
  if [[ -n "$darwin_tmp" ]]; then
    raw_candidates+=("${darwin_tmp%/}")
  fi

  local dir
  for dir in "${raw_candidates[@]}"; do
    [[ -n "$dir" ]] && printf '%s\n' "$dir"
  done | awk '!seen[$0]++'
}

remove_files_and_caches() {
  echo "Step 3: Removing container, Library files, and temporary caches..."
  local path
  for path in "${LIBRARY_PATHS[@]}"; do
    remove_path_if_present "$path"
  done

  local temp_roots=()
  while IFS= read -r path; do
    temp_roots+=("$path")
  done < <(collect_temp_dirs)

  local prev_nullglob
  prev_nullglob="$(shopt -p nullglob || true)"
  shopt -s nullglob

  local tmp_root opt_matches opt_item
  for tmp_root in "${temp_roots[@]}"; do
    remove_path_if_present "$tmp_root/fedicaption_media_cache"
    opt_matches=("$tmp_root"/fedicaption_opt_*)
    if [[ ${#opt_matches[@]} -eq 0 ]]; then
      echo "  [absent] $tmp_root/fedicaption_opt_*"
    else
      for opt_item in "${opt_matches[@]}"; do
        remove_path_if_present "$opt_item"
      done
    fi
  done

  eval "$prev_nullglob"
}

clear_legacy_keychain() {
  echo "Step 4: Checking legacy macOS Keychain entries for $BUNDLE_ID..."
  if [[ "$DRY_RUN" == "true" ]]; then
    if security find-generic-password -s "$BUNDLE_ID" >/dev/null 2>&1; then
      echo "  [would remove] Keychain generic password entries for service $BUNDLE_ID"
    else
      echo "  [absent] No Keychain entries for service $BUNDLE_ID"
    fi
    return 0
  fi

  local deleted_count=0
  while security delete-generic-password -s "$BUNDLE_ID" >/dev/null 2>&1; do
    deleted_count=$((deleted_count + 1))
  done

  if [[ "$deleted_count" -gt 0 ]]; then
    echo "  [removed] $deleted_count Keychain entry/entries for service $BUNDLE_ID"
  else
    echo "  [absent] No Keychain entries for service $BUNDLE_ID"
  fi
}

flush_cfprefsd_and_maybe_launch() {
  echo "Step 5: Flushing macOS preferences daemon (cfprefsd)..."
  if [[ "$DRY_RUN" == "true" ]]; then
    echo "  [would run] killall cfprefsd"
  else
    killall cfprefsd >/dev/null 2>&1 || true
    echo "  [flushed] cfprefsd restarted"
  fi

  if [[ "$LAUNCH_AFTER" == "true" ]]; then
    local candidates=(
      "$PROJECT_ROOT/build/macos/Build/Products/Release/$APP_NAME.app"
      "$PROJECT_ROOT/build/macos/Build/Products/Debug/$APP_NAME.app"
      "/Applications/$APP_NAME.app"
    )
    local found_app=""
    local app_path
    for app_path in "${candidates[@]}"; do
      if [[ -d "$app_path" ]]; then
        found_app="$app_path"
        break
      fi
    done

    if [[ -n "$found_app" ]]; then
      if [[ "$DRY_RUN" == "true" ]]; then
        echo "  [would launch] $found_app"
      else
        open "$found_app"
        echo "  [launched] $found_app"
      fi
    else
      echo "  [warn] No built $APP_NAME.app found to launch." >&2
    fi
  fi
}

quit_running_app
clear_defaults_domains
remove_files_and_caches
clear_legacy_keychain
flush_cfprefsd_and_maybe_launch

echo ""
if [[ "$DRY_RUN" == "true" ]]; then
  echo "Dry run complete. No files or settings were modified."
else
  echo "Reset complete. Next launch of $APP_NAME will start from initial setup."
fi
