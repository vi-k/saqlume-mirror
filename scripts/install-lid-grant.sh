#!/bin/sh
# Grants Saqlume the one privilege it needs to hold a shut lid: raising and
# lowering the machine-wide sleep-disable flag, and nothing else.
#
# Holding a closed lid cannot be done without root. The unprivileged door —
# an IOKit assertion carrying AppliesOnLidClose — is refused to everyone but
# Apple's own processes, and the kernel bit Saqlume sets instead is wiped by
# powerd whenever its clamshell decision changes. What survives that is
# `pmset -a disablesleep`, which needs root. See
# docs/records/2026-09-19-what-root-buys-for-the-lid-report.md.
#
#   sudo install-lid-grant.sh            grant it to $SUDO_USER
#   sudo install-lid-grant.sh --remove   take it away again
#   install-lid-grant.sh --print         show the line, change nothing
#
# The grant outlives every version of Saqlume, so it names both commands in
# full: it allows those two invocations and no other use of pmset.
#
# Removing it also lowers the flag Saqlume raised, because afterwards nobody
# else can: the flag has no owner and no expiry, and Saqlume lowers it through
# the very grant being taken away.

set -eu

PMSET=/usr/bin/pmset
IOREG=/usr/sbin/ioreg
VISUDO=/usr/sbin/visudo
MODE=install
USER_NAME=${SUDO_USER:-}

# Test seams, every one of them inert unless set: with none of them the script
# writes /etc/sudoers.d, runs the real pmset, reads the real ioreg and refuses to
# do any of that without root. They exist because `--remove` has an order that
# matters — the grant goes first, the flag comes down second — and an order
# deserves a test. The grant line never uses them: what it allows is always the
# real /usr/bin/pmset.
GRANT_FILE=${SAQLUME_TEST_GRANT_FILE:-/etc/sudoers.d/saqlume-lid-hold}
RUN_PMSET=${SAQLUME_TEST_PMSET:-${PMSET}}
RUN_IOREG=${SAQLUME_TEST_IOREG:-${IOREG}}
TEST_MARKER=${SAQLUME_TEST_MARKER:-}

while [ $# -gt 0 ]; do
    case $1 in
        --print) MODE=print ;;
        --remove) MODE=remove ;;
        --user)
            shift
            USER_NAME=${1:-}
            ;;
        -h | --help)
            /usr/bin/sed -n '2,21p' "$0"
            exit 0
            ;;
        *)
            echo "unknown argument: $1" >&2
            exit 64
            ;;
    esac
    shift
done

grant_line() {
    cat <<EOF
# Saqlume: hold the Mac awake with the lid shut while agent sessions run.
# Installed by install-lid-grant.sh; remove it with --remove.
${USER_NAME} ALL=(root) NOPASSWD: ${PMSET} -a disablesleep 1, ${PMSET} -a disablesleep 0
EOF
}

require_user() {
    if [ -z "${USER_NAME}" ]; then
        echo "no user to grant to: run under sudo, or pass --user <name>" >&2
        exit 64
    fi
    if [ "${USER_NAME}" = root ]; then
        echo "refusing to grant to root: root needs no grant" >&2
        exit 64
    fi
}

require_root() {
    # A test writes its grant file into a temporary directory of its own, which
    # needs no root. /etc/sudoers.d does.
    if [ -n "${SAQLUME_TEST_GRANT_FILE:-}" ]; then
        return 0
    fi
    if [ "$(/usr/bin/id -u)" != 0 ]; then
        echo "run this under sudo: writing ${GRANT_FILE} needs root" >&2
        exit 77
    fi
}

# Where the helper records that the standing flag is Saqlume's. Written before
# the flag goes up, removed after it comes down; see SystemSleepFlag.
marker_path() {
    if [ -n "${TEST_MARKER}" ]; then
        printf '%s\n' "${TEST_MARKER}"
        return 0
    fi
    if [ -z "${USER_NAME}" ]; then
        return 1
    fi
    home=$(/usr/bin/dscl . -read "/Users/${USER_NAME}" NFSHomeDirectory 2>/dev/null |
        /usr/bin/awk '{print $2}')
    if [ -z "${home}" ]; then
        return 1
    fi
    printf '%s\n' "${home}/Library/Application Support/Saqlume/run/lid-flag-owned"
}

# The live property, never the preferences file: the plist lags behind by
# seconds, and a lagging answer here would be a Mac that never sleeps again.
flag_stands() {
    "${RUN_IOREG}" -l -n IOPMrootDomain 2>/dev/null |
        /usr/bin/grep -q '"SleepDisabled" = Yes'
}

stuck_flag() {
    echo "the machine-wide sleep flag is still set, and Saqlume can no longer" \
        "lower it: run '${PMSET} -a disablesleep 0' as root, or this Mac will" \
        "never sleep again" >&2
    exit 75
}

lower_our_flag() {
    marker=$(marker_path) || marker=''
    if [ -z "${marker}" ]; then
        echo "no home to look for the flag marker in; if this Mac stops" \
            "sleeping, run '${PMSET} -a disablesleep 0' as root" >&2
        return 0
    fi
    if [ ! -f "${marker}" ]; then
        # Nothing claims the flag, so if one stands it is somebody else's — the
        # owner's own pmset, say — and taking Saqlume's grant away is no reason
        # to touch it.
        return 0
    fi
    if ! flag_stands; then
        rm -f "${marker}"
        echo "no machine-wide flag stands; removed the marker that claimed one"
        return 0
    fi
    "${RUN_PMSET}" -a disablesleep 0 || stuck_flag
    # A command that exits zero without the kernel moving is a refusal wearing a
    # success, and here it would cost the machine every future sleep.
    if flag_stands; then
        stuck_flag
    fi
    rm -f "${marker}"
    echo "lowered the machine-wide sleep flag Saqlume had raised"
}

case ${MODE} in
    print)
        require_user
        grant_line
        ;;
    remove)
        require_root
        if [ -f "${GRANT_FILE}" ]; then
            rm -f "${GRANT_FILE}"
            echo "removed ${GRANT_FILE}"
        else
            echo "nothing to remove at ${GRANT_FILE}"
        fi
        # The grant goes first and the flag comes down second: while the grant
        # stood, the helper could raise the flag again between the two, and after
        # that nobody would be left who is allowed to put it down.
        lower_our_flag
        echo "the lid hold stays, but it is fragile again"
        ;;
    install)
        require_user
        require_root
        # Written aside and checked first: a broken file under /etc/sudoers.d
        # breaks sudo for everything, which is a worse day than no lid hold.
        STAGED=$(/usr/bin/mktemp -t saqlume-lid-grant)
        trap 'rm -f "${STAGED}"' EXIT
        grant_line >"${STAGED}"
        if ! "${VISUDO}" -cf "${STAGED}" >/dev/null; then
            echo "refusing to install: visudo rejected the grant" >&2
            exit 65
        fi
        /usr/sbin/chown root:wheel "${STAGED}"
        /bin/chmod 0440 "${STAGED}"
        /bin/mv "${STAGED}" "${GRANT_FILE}"
        trap - EXIT
        echo "granted to ${USER_NAME} in ${GRANT_FILE}:"
        grant_line | /usr/bin/sed 's/^/  /'
        ;;
esac
