#!/bin/bash
#
# Install every udev rule under this directory into /etc/udev/rules.d,
# owned by root and not writable by anyone else.  Run as root.

set -o errexit
set -o nounset
set -o pipefail

readonly DEST_DIR="/etc/udev/rules.d"

main() {
  local src_dir
  src_dir="$(dirname "$(readlink -f "$0")")"

  find "${src_dir}" -type f -name '*.rules' \
    -exec install -v -o root -g root -m 644 -t "${DEST_DIR}" {} +
  udevadm control --reload
}

main "$@"
