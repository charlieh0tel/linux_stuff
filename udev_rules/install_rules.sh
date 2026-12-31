#!/bin/bash
#
# Install every udev rule under this directory into /etc/udev/rules.d,
# owned by root and not writable by anyone else, and remove rules this
# script installed earlier that are no longer here.  Run as root.

set -o errexit
set -o nounset
set -o pipefail

readonly DEST_DIR="/etc/udev/rules.d"
# Names of the rules this script installed, one per line.
readonly MANIFEST="/var/lib/linux_stuff/udev-rules.installed"

main() {
  local src_dir
  src_dir="$(dirname "$(readlink -f "$0")")"

  local -a rules
  mapfile -t rules < <(find "${src_dir}" -type f -name '*.rules' | sort)
  install -v -o root -g root -m 644 -t "${DEST_DIR}" "${rules[@]}"

  local -A current=()
  local rule name
  for rule in "${rules[@]}"; do
    current["${rule##*/}"]=1
  done
  if [[ -f "${MANIFEST}" ]]; then
    while read -r name; do
      if [[ -n "${name}" && ! -v current["${name}"] ]]; then
        rm -fv "${DEST_DIR}/${name}"
      fi
    done < "${MANIFEST}"
  fi
  mkdir -p "$(dirname "${MANIFEST}")"
  printf '%s\n' "${!current[@]}" | sort > "${MANIFEST}"

  udevadm control --reload
}

main "$@"
