#!/usr/bin/env bash
# Links dotai content into each AI tool's home folder, as listed in links/*.links, and into each
# personal project listed in ~/.config/dotai/projects, as listed in links/*.project (Linux, macOS).
#
#   install.sh [--dry-run] [--uninstall] [--home DIR] [tool...]
#
# A manifest line is "<path in repo>  <link to create>  [files] [scoped]".
#   files   The target becomes a real folder with one hard link per file of the source folder.
#           Claude Code skips symbolic links when it loads .claude/rules and .claude/agents; a hard
#           link is a real file. Re-run after a pull: git writes a changed file anew, which
#           detaches its hard link.
#   scoped  Installed only on a machine without ~/.config/dotai/projects. With that file, the
#           projects it lists get the content instead, through links/<tool>.project, whose lines
#           name targets relative to each project root. A target inside a git repository is added
#           to that repository's .git/info/exclude.
#
# Nothing is deleted: a real file or folder in the way is moved to ~/.dotai-backup/<timestamp>/.
# Safe to run again. --uninstall removes only links that point into this repository and restores
# the newest backup. On Windows use scripts/install.ps1: Git Bash "ln -s" silently copies.
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
stamp="$(date +%Y%m%d-%H%M%S)"
dry_run=0 uninstall=0 home_dir="$HOME" tools=() failed=0

while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) dry_run=1 ;;
    --uninstall) uninstall=1 ;;
    --home) home_dir="$2"; shift ;;
    -*) echo "unknown option $1" >&2; exit 2 ;;
    *) tools+=("$1") ;;
  esac
  shift
done

case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*) echo "On Windows run scripts/install.ps1 instead." >&2; exit 2 ;;
esac

projects_file="$home_dir/.config/dotai/projects"
scoped=0; [ -f "$projects_file" ] && scoped=1

# Backups go to their own folder, never next to the target: a tool that loads every subfolder
# (like ~/.codex/skills) would otherwise load the backup as a second copy.
backup_root="$home_dir/.dotai-backup"
backup_path() { # backup_path <target> <run>
  local rel="${1#"$home_dir"/}"
  [ "$rel" = "$1" ] && rel="${1#/}"
  echo "$backup_root/$2/$rel"
}

backup() { mkdir -p "$(dirname "$2")" && mv "$1" "$2"; }

act() { # act <message> <command...>
  local message="$1"; shift
  if [ "$dry_run" -eq 1 ]; then echo "[dry-run] $message"; else "$@"; echo "$message"; fi
}

restore_backup() { # restore_backup <target>
  local run saved
  for run in $(ls -1 "$backup_root" 2>/dev/null | sort -r); do
    saved="$(backup_path "$1" "$run")"
    if [ -e "$saved" ] || [ -L "$saved" ]; then act "restored $1 from $saved" mv "$saved" "$1"; return 0; fi
  done
  return 0
}

append_line() { mkdir -p "$(dirname "$1")" && printf '%s\n' "$2" >> "$1"; }

git_exclude() { # git_exclude <target>: keep a link inside a git repository out of its index
  local top rel exclude
  top="$(git -C "$(dirname "$1")" rev-parse --show-toplevel 2>/dev/null)" || return 0
  rel="/${1#"$top"/}"
  exclude="$(git -C "$top" rev-parse --path-format=absolute --git-path info/exclude)"
  grep -qxF "$rel" "$exclude" 2>/dev/null && return 0
  act "excluded $rel in $exclude" append_line "$exclude" "$rel"
  return 0
}

is_dotai_link() { # is_dotai_link <source> <target>
  [ -L "$2" ] && [ "$(readlink -f "$2" || true)" = "$(readlink -f "$1")" ]
}

link_symlink() { # link_symlink <source> <target>
  local source="$1" target="$2" saved
  if is_dotai_link "$source" "$target"; then echo "ok       $target"; return 0; fi
  if [ -e "$target" ] || [ -L "$target" ]; then
    saved="$(backup_path "$target" "$stamp")"
    act "backup   $target -> $saved" backup "$target" "$saved"
  fi
  [ -d "$(dirname "$target")" ] || act "mkdir    $(dirname "$target")" mkdir -p "$(dirname "$target")"
  act "linked   $target -> $source" ln -s "$source" "$target"
}

unlink_symlink() { # unlink_symlink <source> <target> [quiet]
  local source="$1" target="$2" quiet="${3:-}"
  if ! is_dotai_link "$source" "$target"; then
    [ -z "$quiet" ] && echo "skip     $target (not a dotai link)"
    return 0
  fi
  act "unlinked $target" rm "$target"
  restore_backup "$target"
}

link_files() { # link_files <source dir> <target dir>: one hard link per file
  local source="$1" target="$2" f dst saved changed=0
  if [ -L "$target" ] || { [ -e "$target" ] && [ ! -d "$target" ]; }; then
    saved="$(backup_path "$target" "$stamp")"
    act "backup   $target -> $saved" backup "$target" "$saved"
  fi
  [ -d "$target" ] || act "mkdir    $target" mkdir -p "$target"
  for f in "$source"/*; do
    [ -f "$f" ] || continue
    dst="$target/$(basename "$f")"
    [ "$dst" -ef "$f" ] && continue
    if [ -e "$dst" ] || [ -L "$dst" ]; then
      saved="$(backup_path "$dst" "$stamp")"
      act "backup   $dst -> $saved (stale)" backup "$dst" "$saved"
    fi
    act "hardlink $dst" ln "$f" "$dst"
    changed=1
  done
  for dst in "$target"/*; do # files the repository no longer has
    { [ -e "$dst" ] || [ -L "$dst" ]; } || continue
    [ -e "$source/$(basename "$dst")" ] && continue
    saved="$(backup_path "$dst" "$stamp")"
    act "backup   $dst -> $saved (gone from dotai)" backup "$dst" "$saved"
    changed=1
  done
  if [ "$changed" -eq 0 ]; then echo "ok       $target"; fi
}

unlink_files() { # unlink_files <source dir> <target dir> [quiet]
  local source="$1" target="$2" quiet="${3:-}" f dst
  if [ ! -d "$target" ]; then
    [ -z "$quiet" ] && echo "skip     $target (missing)"
    return 0
  fi
  for f in "$source"/*; do
    [ -f "$f" ] || continue
    dst="$target/$(basename "$f")"
    if [ "$dst" -ef "$f" ]; then act "unlinked $dst" rm "$dst"; fi
  done
  if [ "$dry_run" -eq 0 ] && rmdir "$target" 2>/dev/null; then echo "removed  $target"; fi
  restore_backup "$target"
}

selected() { # selected <tool>: true when the tool was asked for, or none were
  [ ${#tools[@]} -eq 0 ] || [[ " ${tools[*]} " == *" $1 "* ]]
}

parse_flags() { # parse_flags <flag>...: sets files=0|1 scoped_line=0|1; false on a bad flag
  files=0 scoped_line=0
  local flag
  for flag in "$@"; do
    case "$flag" in
      files) files=1 ;;
      scoped) scoped_line=1 ;;
      *) return 1 ;;
    esac
  done
  return 0
}

apply() { # apply <source> <target> [quiet]: install or uninstall by the current line's mode
  if [ "$uninstall" -eq 1 ]; then
    if [ "$files" -eq 1 ]; then unlink_files "$1" "$2" "${3:-}"; else unlink_symlink "$1" "$2" "${3:-}"; fi
    return 0
  fi
  if [ ! -e "$1" ]; then echo "MISSING  $1"; failed=$((failed + 1)); return 0; fi
  if [ "$files" -eq 1 ]; then link_files "$1" "$2"; else link_symlink "$1" "$2"; fi
  git_exclude "$2"
}

for manifest in "$repo"/links/*.links; do
  tool="$(basename "$manifest" .links)"
  selected "$tool" || continue
  echo "== $tool"
  while read -r src dst f1 f2 _; do
    case "$src" in ''|'#'*) continue ;; esac
    if ! parse_flags $f1 $f2; then echo "BAD LINE $src $dst $f1 $f2"; failed=$((failed + 1)); continue; fi
    source="$repo/$src"
    target="${dst/#\~/$home_dir}"
    if [ "$scoped_line" -eq 1 ] && [ "$scoped" -eq 1 ] && [ "$uninstall" -eq 0 ]; then
      # This machine scopes agentic content to listed projects: make sure no global copy remains.
      uninstall=1; apply "$source" "$target" quiet; uninstall=0
      echo "scoped   $target (projects in $projects_file get it instead)"
      continue
    fi
    apply "$source" "$target"
  done < "$manifest"
done

for template in "$repo"/links/*.project; do
  [ -e "$template" ] || continue
  tool="$(basename "$template" .project)"
  selected "$tool" || continue
  echo "== $tool projects"
  if [ "$scoped" -eq 0 ]; then echo "none     (no $projects_file)"; continue; fi
  while read -r line; do
    case "$line" in ''|'#'*) continue ;; esac
    project="${line/#\~/$home_dir}"
    if [ ! -d "$project" ]; then echo "skip     $project (not on this machine)"; continue; fi
    while read -r src dst f1 f2 _; do
      case "$src" in ''|'#'*) continue ;; esac
      if ! parse_flags $f1 $f2; then echo "BAD LINE $src $dst $f1 $f2"; failed=$((failed + 1)); continue; fi
      apply "$repo/$src" "$project/$dst"
    done < "$template"
  done < "$projects_file"
done

if [ "$uninstall" -eq 0 ] && [ "$dry_run" -eq 0 ]; then git -C "$repo" config core.hooksPath .githooks; fi
if [ "$failed" -gt 0 ]; then echo "$failed link(s) not created"; exit 1; fi
