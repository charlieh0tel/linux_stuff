#!/bin/bash
#
# Apply, compare or refresh GNOME settings kept as dconf keyfiles:
# gnome/common.dconf for every desktop and gnome/host-HOSTNAME.dconf for
# this machine, if there is one.  Only the keys in those files are touched.

set -o errexit
set -o nounset
set -o pipefail

REPO="$(cd "$(dirname "$0")" && pwd)"
readonly REPO
readonly BACKUP_DIR="${XDG_STATE_HOME:-${HOME}/.local/state}/dotfiles"

usage() {
  cat >&2 <<EOF
usage: ${0##*/} {down|diff|up}
  down  back up all of dconf, then load the keyfiles into it
  diff  list keys whose value here differs from the keyfiles
  up    copy this machine's values of the keys into the keyfiles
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
}

main() {
  [[ $# -eq 1 ]] || usage
  command -v dconf > /dev/null || {
    echo "${0##*/}: dconf is not installed" >&2
    exit 1
  }
  case "$1" in
    down) down ;;
    diff) diff_keys ;;
    up) up ;;
    *) usage ;;
  esac
}

main "$@"
