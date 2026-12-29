#!/bin/bash
#
# Apply, compare or refresh GNOME settings kept as dconf keyfiles:
# gnome/common.dconf for every desktop and gnome/host-HOSTNAME.dconf for
# this machine, if there is one.  Only the keys in those files are touched.
#
# sync is for unattended runs: it sets a key only if it is unset here or
# still holds the value this script last set, and reports the rest as
# local changes.  Exit status: 0 nothing changed, 2 something changed (or
# would, with -n), 1 failure.

set -o errexit
set -o nounset
set -o pipefail
# Run the ERR trap below in functions too.
set -o errtrace

REPO="$(cd "$(dirname "$0")" && pwd)"
readonly REPO
readonly BACKUP_DIR="${XDG_STATE_HOME:-${HOME}/.local/state}/dotfiles"
# "/path/key<TAB>value" for every key as this script last left it.
readonly APPLIED="${BACKUP_DIR}/applied-dconf.tsv"

# A failure must not look like sync's "changed" status, 2.
trap 'exit 1' ERR

usage() {
  cat >&2 <<EOF
usage: ${0##*/} {down|diff|up}
       ${0##*/} [-n] sync
  down  back up all of dconf, then load the keyfiles into it
  diff  list keys whose value here differs from the keyfiles
  up    copy this machine's values of the keys into the keyfiles
  sync  set keys not changed here; -n only reports
EOF
  exit 1
}

#######################################
# Prints the keyfiles that apply to this machine.
#######################################
keyfiles() {
  echo "${REPO}/gnome/common.dconf"
  local host
  host="${REPO}/gnome/host-$(hostname -s).dconf"
  if [[ -f "${host}" ]]; then
    echo "${host}"
  fi
}

#######################################
# Prints "/path/key<TAB>value" for every key in a keyfile.
# Arguments:
#   Keyfile.
#######################################
entries() {
  awk '
    /^[ \t]*(#|$)/ { next }
    /^\[/ { section = substr($0, 2, length($0) - 2); next }
    {
      i = index($0, "=")
      printf "/%s/%s\t%s\n", section, substr($0, 1, i - 1), substr($0, i + 1)
    }' "$1"
}

#######################################
# Prints every key and value of the keyfiles that apply here.
#######################################
all_entries() {
  local file
  while read -r file; do
    entries "${file}"
  done < <(keyfiles)
}

#######################################
# Records the keyfiles' values as what this machine was last given.
#######################################
record_all() {
  mkdir -p "${BACKUP_DIR}"
  all_entries > "${APPLIED}.tmp"
  mv "${APPLIED}.tmp" "${APPLIED}"
}

#######################################
# Makes sure dconf can write: it needs a D-Bus session bus.  Uses the
# user's running session if there is one, so the desktop sees the change;
# otherwise reruns this script under a private bus.
# Arguments:
#   This script's arguments.
#######################################
ensure_bus() {
  if [[ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ]]; then
    return
  fi
  local bus
  bus="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/bus"
  if [[ -S "${bus}" ]]; then
    export DBUS_SESSION_BUS_ADDRESS="unix:path=${bus}"
  else
    exec dbus-run-session -- "$0" "$@"
  fi
}

#######################################
# Sets each key that is unset here or still holds the value last set by
# this script; reports the others as local changes.
# Globals:
#   changed: set to 1 if anything changed or, when only reporting, would.
# Arguments:
#   Non-empty to only report.
#######################################
sync_keys() {
  local dry_run=$1 key want have
  local -A base=()
  if [[ -f "${APPLIED}" ]]; then
    while IFS=$'\t' read -r key want; do
      base["${key}"]="${want}"
    done < "${APPLIED}"
  fi
  local -a applied=()
  while IFS=$'\t' read -r key want; do
    have="$(dconf read "${key}")"
    if [[ "${have}" == "${want}" ]]; then
      echo "ok ${key}"
      applied+=("${key}"$'\t'"${want}")
    elif [[ -v base["${key}"] && "${have}" == "${base["${key}"]}" ]] \
        || [[ ! -v base["${key}"] && -z "${have}" ]]; then
      if [[ -z "${dry_run}" ]]; then
        dconf write "${key}" "${want}"
        echo "updated ${key}"
      else
        echo "would be updated ${key}"
      fi
      applied+=("${key}"$'\t'"${want}")
      changed=1
    else
      echo "kept ${key} (local changes)"
      if [[ -v base["${key}"] ]]; then
        applied+=("${key}"$'\t'"${base["${key}"]}")
      fi
    fi
  done < <(all_entries)
  if [[ -z "${dry_run}" ]]; then
    mkdir -p "${BACKUP_DIR}"
    if [[ ${#applied[@]} -gt 0 ]]; then
      printf '%s\n' "${applied[@]}"
    fi > "${APPLIED}.tmp"
    mv "${APPLIED}.tmp" "${APPLIED}"
  fi
}

#######################################
# Loads the keyfiles, after saving a dump of all of dconf.
#######################################
down() {
  mkdir -p "${BACKUP_DIR}"
  local backup
  backup="${BACKUP_DIR}/dconf-$(date +%Y%m%d-%H%M%S).ini"
  dconf dump / > "${backup}"
  echo "Saved current settings to ${backup}"
  local file
  while read -r file; do
    echo "Loading ${file#"${REPO}"/}"
    dconf load / < "${file}"
  done < <(keyfiles)
  record_all
}

#######################################
# Prints each key whose value here differs from its keyfile.
# Returns:
#   1 if any differ.
#######################################
diff_keys() {
  local rc=0 file key want have
  while read -r file; do
    while IFS=$'\t' read -r key want; do
      have="$(dconf read "${key}")"
      if [[ "${have}" != "${want}" ]]; then
        printf '%s\n  %s: %s\n  here: %s\n' "${key}" \
          "${file#"${REPO}"/}" "${want}" "${have:-(default)}"
        rc=1
      fi
    done < <(entries "${file}")
  done < <(keyfiles)
  return "${rc}"
}

#######################################
# Rewrites each keyfile with this machine's values of its keys.  A key left
# at its default here keeps the keyfile's value.
#######################################
up() {
  local file line section key have
  while read -r file; do
    section=
    while IFS= read -r line; do
      if [[ "${line}" =~ ^\[(.*)\]$ ]]; then
        section="${BASH_REMATCH[1]}"
      elif [[ -n "${section}" && "${line}" =~ ^([^#=[:space:]][^=]*)= ]]; then
        key="${BASH_REMATCH[1]}"
        have="$(dconf read "/${section}/${key}")"
        if [[ -n "${have}" ]]; then
          line="${key}=${have}"
        else
          echo "/${section}/${key} is at its default here; kept" >&2
        fi
      fi
      printf '%s\n' "${line}"
    done < "${file}" > "${file}.tmp"
    mv "${file}.tmp" "${file}"
    echo "Updated ${file#"${REPO}"/}"
  done < <(keyfiles)
  record_all
}

main() {
  local dry_run='' opt
  while getopts n opt; do
    case "${opt}" in
      n) dry_run=1 ;;
      *) usage ;;
    esac
  done
  shift $((OPTIND - 1))
  [[ $# -eq 1 ]] || usage
  [[ -z "${dry_run}" || "$1" == sync ]] || usage
  if ! command -v dconf > /dev/null; then
    # Headless machines have no dconf; that is not a failure for sync.
    if [[ "$1" == sync ]]; then
      echo "skipped: dconf is not installed"
      exit 0
    fi
    echo "${0##*/}: dconf is not installed" >&2
    exit 1
  fi
  case "$1" in
    down)
      ensure_bus "$@"
      down
      ;;
    diff) diff_keys ;;
    up) up ;;
    sync)
      if [[ -z "${dry_run}" ]]; then
        ensure_bus "$@"
      fi
      changed=0
      sync_keys "${dry_run}"
      # Not a function's return status: the ERR trap would turn it into 1.
      if [[ "${changed}" -eq 1 ]]; then
        exit 2
      fi
      ;;
    *) usage ;;
  esac
}

main "$@"
