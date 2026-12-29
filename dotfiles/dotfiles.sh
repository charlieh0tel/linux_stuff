#!/bin/bash

set -o errexit
set -o nounset
set -o pipefail
# Run the ERR trap below in functions too.
set -o errtrace

REPO=$(cd "$(dirname "$0")" && pwd)
# What each dot file was when last installed here, so sync can tell a file
# that is merely behind the repo from one changed on this machine.
APPLIED="${XDG_STATE_HOME:-${HOME}/.local/state}/dotfiles/applied"

usage() {
    cat >&2 <<EOF
usage: $0 [-s host] {down|up|diff} [~/.file ...]
       $0 [-s host] [-n] sync [~/.file ...]
  sync installs repo files over ones not changed here since the last
  install (or still /etc/skel's) and keeps the rest.  -n reports only.
  Exit status: 0 nothing changed, 2 something changed, 1 failure.
EOF
    exit 1
}

# A failure inside sync must not look like its "changed" status, 2.
trap 'exit 1' ERR

home_path() {
    echo "${HOME}/.${1#"${REPO}"/dot.}"
}

repo_path() {
    local rel=${1#"${HOME}"/}
    echo "${REPO}/dot.${rel#.}"
}

tracked() {
    find "${REPO}" -path "${REPO}/dot.*" -type f ! -name '*~' | sort
}

applied_path() {
    echo "${APPLIED}/.${1#"${REPO}"/dot.}"
}

# Install repo file $1 at its home path, keeping a numbered backup
# (~/.foo.~1~, ...) of a different file there, and record it as applied.
install_file() {
    local r=$1 h
    h=$(home_path "${r}")
    mkdir -p "$(dirname "${h}")"
    if [ -e "${h}" ] && ! cmp -s "${r}" "${h}"; then
        cp --backup=numbered "${r}" "${h}"
    else
        cp "${r}" "${h}"
    fi
    # ssh refuses config that others can write.
    case "${h}" in
        "${HOME}"/.ssh/*) chmod go-rwx "$(dirname "${h}")" "${h}" ;;
    esac
    record "${r}"
}

# Record repo file $1 as what this machine was last given.
record() {
    local a
    a=$(applied_path "$1")
    mkdir -p "$(dirname "${a}")"
    cp "$1" "${a}"
}

# Print what sync does with repo file $1: ok, new, update or keep.
sync_action() {
    local r=$1 h a skel
    h=$(home_path "${r}")
    a=$(applied_path "${r}")
    skel="/etc/skel/${h#"${HOME}"/}"
    if [ -e "${h}" ] && cmp -s "${r}" "${h}"; then
        echo ok
    elif [ ! -e "${h}" ]; then
        echo new
    elif [ -e "${a}" ] && cmp -s "${a}" "${h}"; then
        echo update
    elif [ ! -e "${a}" ] && [ -e "${skel}" ] && cmp -s "${skel}" "${h}"; then
        echo update
    else
        echo keep
    fi
}

# Ship the repo to a temp dir on host and run the command there; for "up",
# ship the updated dot files back.
# The script is expanded on the remote side.
# shellcheck disable=SC2016,SC2029
remote() {
    local host=$1 cmd=$2
    shift 2
    local args=() f r
    for f in "$@"; do
        r=$(repo_path "$(realpath -ms "${f}")")
        printf -v f '"$HOME"/.%q' "${r#"${REPO}"/dot.}"
        args+=("${f}")
    done
    local script='set -e; t=$(mktemp -d); trap '\''rm -rf "$t"'\'' EXIT'
    script+='; tar -C "$t" -xf -'
    script+="; bash \"\$t/dotfiles.sh\" ${dry_run:+-n} ${cmd} ${args[*]}"
    local back=cat
    if [ "${cmd}" = up ]; then
        script+=' >&2; cd "$t" && tar -cf - dot.*'
        back="tar -C ${REPO@Q} -xf -"
    fi
    (cd "${REPO}" && tar -cf - dotfiles.sh dot.*) \
        | ssh "${host}" "${script}" \
        | eval "${back}"
}

host=
dry_run=
while getopts ns: opt; do
    case "${opt}" in
        n) dry_run=1 ;;
        s) host=${OPTARG} ;;
        *) usage ;;
    esac
done
shift $((OPTIND - 1))

[ $# -ge 1 ] || usage
cmd=$1
shift

case "${cmd}" in
    down|download) cmd=down ;;
    up|upload) cmd=up ;;
    diff|sync) ;;
    *) usage ;;
esac
if [ -n "${dry_run}" ] && [ "${cmd}" != sync ]; then
    usage
fi

if [ -n "${host}" ]; then
    rc=0
    remote "${host}" "${cmd}" "$@" || rc=$?
    exit "${rc}"
fi

if [ $# -gt 0 ]; then
    files=()
    for f in "$@"; do
        files+=("$(repo_path "$(realpath -ms "${f}")")")
    done
else
    mapfile -t files < <(tracked)
fi

case "${cmd}" in
    up)
        for r in "${files[@]}"; do
            mkdir -p "$(dirname "${r}")"
            cp -v "$(home_path "${r}")" "${r}"
            record "${r}"
        done
        ;;
    down)
        for r in "${files[@]}"; do
            install_file "${r}"
            echo "installed $(home_path "${r}")"
        done
        ;;
    sync)
        rc=0
        for r in "${files[@]}"; do
            h=$(home_path "${r}")
            action=$(sync_action "${r}")
            case "${action}" in
                ok)
                    [ -n "${dry_run}" ] || record "${r}"
                    echo "ok ${h}"
                    ;;
                new|update)
                    [ -n "${dry_run}" ] || install_file "${r}"
                    if [ "${action}" = new ]; then
                        echo "${dry_run:+would be }installed ${h}"
                    else
                        echo "${dry_run:+would be }updated ${h}"
                    fi
                    rc=2
                    ;;
                keep)
                    echo "kept ${h} (local changes)"
                    ;;
            esac
        done
        exit "${rc}"
        ;;
    diff)
        rc=0
        for r in "${files[@]}"; do
            diff -uN --label "${r#"${REPO}"/}" --label "$(home_path "${r}")" "${r}" "$(home_path "${r}")" || rc=1
        done
        exit ${rc}
        ;;
    *)
        usage
        ;;
esac
