#!/bin/bash
#
# Imports the built suite into a LogicMonitor portal from a Mac (or Linux), overwriting modules
# of the same name. The counterpart of Import-Modules.ps1; needs nothing that macOS does not ship.
#
#   bash tools/import-modules.sh [--preserve FIELDS] [FOLDER]
#
#   FOLDER       where the module .json files are. Default: beside tools/, the release zip's modules/
#                or, in the repository, the built dist/.
#   --preserve   comma-separated fields to keep from the modules already in the portal, for example
#                DATAPOINT_ALERT_THRESHOLDS,APPLIES_TO_SCRIPT. Default: keep nothing, so every field
#                comes from the files, thresholds and AppliesTo included. This is about changes
#                made in the module itself: an import leaves thresholds set on a group or a resource
#                alone, with or without it.
#
# It asks for the portal name and an API token, whose role must be able to manage modules: an LMv1
# token (Access ID and Access Key), or a Bearer token, which has no Access ID. To skip the questions,
# set LM_PORTAL, LM_ACCESS_ID (none for a Bearer token) and LM_ACCESS_KEY (the key or the Bearer token).
#
# It imports the PropertySources first, then the DataSources, then the TopologySource, so that each
# module finds what it depends on.
#
# Kept to bash 3.2 and BSD tools, which is what macOS has.

set -u
export LC_ALL=C

die() { printf '%s\n' "$*" >&2; exit 1; }
usage() { sed -n '3,23s/^# \{0,1\}//p' "$0"; }

folder=''
preserve=''
while [ $# -gt 0 ]; do
    case "$1" in
        -h|--help) usage; exit 0 ;;
        --preserve) [ $# -ge 2 ] || die '--preserve needs a list of fields'; preserve=$2; shift ;;
        -*) die "Unknown option: $1 (see --help)" ;;
        *) [ -z "$folder" ] || die 'Give one folder only'; folder=$1 ;;
    esac
    shift
done
# The API takes one fieldsToPreserve per field and refuses a comma-separated list. Its field names,
# from the portal's own error message, are checked here so that a typing mistake stops at once.
fields='NAME APPLIES_TO_SCRIPT COLLECTION_INTERVAL ACTIVE_DISCOVERY_INTERVAL ACTIVE_DISCOVERY_FILTERS
MODULE_GROUP DISPLAY_NAME USE_WILD_VALUE_AS_UUID DATAPOINT_ALERT_THRESHOLDS TAGS'
case "$preserve" in *[!A-Z_,]*) die "--preserve takes field names and commas only: $preserve" ;; esac
query='handleConflict=FORCE_OVERWRITE'
for field in ${preserve//,/ }; do
    case " ${fields//$'\n'/ } " in
        *" $field "*) query="$query&fieldsToPreserve=$field" ;;
        *) die "--preserve does not know $field. It takes: $fields" ;;
    esac
done
if [ -z "$folder" ]; then
    # In the repository modules/ is source code, so only a folder without the build uses it.
    root="$(dirname "$0")/.."
    if [ -f "$root/build/build.py" ]; then folder=$root/dist; else folder=$root/modules; fi
fi
[ -d "$folder" ] || die "No folder $folder. Run python build/build.py first, or give the release zip's modules folder."
for tool in curl openssl; do command -v $tool >/dev/null || die "$tool is needed and was not found"; done

# LogicMonitor's module type ids, as the build writes them: 0 DataSource, 5 PropertySource,
# 9 TopologySource. A top-level key is indented by exactly two spaces.
module_type() { sed -n 's/^  "type": \([0-9][0-9]*\),\{0,1\}.\{0,1\}$/\1/p' "$1" | head -1; }

# Check the folder before asking for a token.
found=0
for file in "$folder"/*.json; do
    [ -f "$file" ] || continue
    case "$(module_type "$file")" in
        0|5|9) found=$((found + 1)) ;;
        *) die "$file is not a built module. Give dist/, or the release zip's modules folder." ;;
    esac
done
[ $found -gt 0 ] || die "No .json files in $folder"

portal=${LM_PORTAL:-}
access_id=${LM_ACCESS_ID:-}
access_key=${LM_ACCESS_KEY:-}
[ -n "$portal" ] || read -r -p 'Portal name (the part before .logicmonitor.com): ' portal
if [ -z "$access_key" ]; then
    [ -n "$access_id" ] || read -r -p 'Access ID (for a Bearer token, just press Return): ' access_id
    read -r -s -p 'Access Key or Bearer token (not shown as you type): ' access_key
    echo
fi

portal=${portal#https://}
portal=${portal%%/*}
case "$portal" in *.*) host=$portal ;; *) host=$portal.logicmonitor.com ;; esac
case "$host" in
    *[!A-Za-z0-9.-]*|.*) die "Not a portal name: $portal" ;;
    *.logicmonitor.com|*.lmgov.us) ;;
    *) die "Not a LogicMonitor portal: $portal" ;;
esac
[ -n "$access_key" ] || die 'The Access Key or Bearer token is empty'
case "$access_id" in *[!A-Za-z0-9_-]*) die 'The Access ID has characters it cannot have' ;; esac
access_key=${access_key#Bearer }
# LogicMonitor's Bearer tokens start with lmb_. One needs no Access ID, so ignore any given.
case "$access_key" in lmb_*) access_id='' ;; esac
if [ -n "$access_id" ]; then
    token_kind='an LMv1 token'
else
    token_kind='a Bearer token'
    case "$access_key" in *[[:space:]\"\\]*) die 'The Bearer token has characters it cannot have: copy it again' ;; esac
fi

work=$(mktemp -d "${TMPDIR:-/tmp}/lm-import.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT TERM

# HMAC-SHA256 of stdin, as lowercase hex. Built from plain SHA-256 rather than openssl's -hmac,
# which would put the key on a command line that every user of the machine can read.
hmac_hex() {
    local key=$1 inner='' outer='' i code hex
    local codes=()
    if [ ${#key} -gt 64 ]; then
        # HMAC replaces a key longer than its 64-byte block with the key's own hash.
        for hex in $(printf '%s' "$key" | openssl dgst -sha256 -binary | od -An -v -tx1); do
            codes+=("0x$hex")
        done
    else
        for ((i = 0; i < ${#key}; i++)); do
            printf -v code '%d' "'${key:i:1}"
            codes+=("$code")
        done
    fi
    for ((i = 0; i < 64; i++)); do
        code=${codes[i]:-0}
        printf -v inner '%s\\x%02x' "$inner" $((code ^ 0x36))
        printf -v outer '%s\\x%02x' "$outer" $((code ^ 0x5c))
    done
    # shellcheck disable=SC2059  # inner and outer are formats: \x36\x5c...
    { printf "$inner"; cat; } | openssl dgst -sha256 -binary > "$work/inner"
    # shellcheck disable=SC2059
    { printf "$outer"; cat "$work/inner"; } | openssl dgst -sha256 -binary | od -An -v -tx1 | tr -d ' \n'
}

# import_file FILE TYPE: sets $status to the HTTP code and leaves the reply in $work/reply.
import_file() {
    local path="/setting/$2/importjson" epoch signature auth
    if [ -n "$access_id" ]; then
        epoch=$(date +%s)000
        # LMv1: the hex digest, not the raw one, is what goes into base64.
        signature=$({ printf 'POST%s' "$epoch"; cat "$1"; printf '%s' "$path"; } |
            hmac_hex "$access_key" | openssl base64 -A)
        auth="LMv1 $access_id:$signature:$epoch"
    else
        auth="Bearer $access_key"
    fi
    : > "$work/reply"
    # The header goes in on stdin, off the command line, for the same reason as the key.
    status=$(printf 'header = "Authorization: %s"\n' "$auth" |
        curl -sS -K - -H 'X-Version: 3' --max-time 120 -o "$work/reply" -w '%{http_code}' \
            -F "file=@\"$1\"" "https://$host/santaba/rest$path?$query" 2> "$work/error") || status=000
}

reason() {
    local text
    if [ "$status" = 000 ]; then cat "$work/error"; return; fi
    # Two expressions, not an alternation: BSD sed has no \|.
    text=$(tr -d '\n' < "$work/reply" | sed -n -e 's/.*"errorMessage" *: *"\([^"]*\)".*/\1/p' -e 's/.*"errmsg" *: *"\([^"]*\)".*/\1/p' | head -1)
    printf 'HTTP %s %s\n' "$status" "$text"
}

printf 'Connecting to %s with %s\n' "$host" "$token_kind"
imported=0
failed=0
# The API calls PropertySources propertyrules.
for kind in 5:propertyrules 0:datasources 9:topologysources; do
    for file in "$folder"/*.json; do
        [ "$(module_type "$file")" = "${kind%%:*}" ] || continue
        type=${kind#*:}
        name=$(basename "$file" .json)
        for try in 1 2 3; do
            import_file "$file" "$type"
            [ "$status" = 429 ] && [ $try -lt 3 ] || break
            echo 'LogicMonitor asked to slow down; waiting 30 seconds'
            sleep 30
        done
        # An error can also come back as HTTP 200 with an errorMessage in the reply.
        if [ "${status:0:1}" = 2 ] && ! grep -q '"errorMessage" *: *"[^"]' "$work/reply"; then
            imported=$((imported + 1))
            printf 'imported  %-16s %s\n' "$type" "$name"
            continue
        fi
        failed=$((failed + 1))
        printf 'FAILED    %s: %s\n' "$name" "$(reason)" >&2
        # Every other module would fail in the same way.
        case "$status" in
            401) die 'Stopped: LogicMonitor refused the token. Check the Access ID, the key or Bearer token, and the clock of this computer.' ;;
            403) die 'Stopped: the role of this token cannot manage modules.' ;;
            000) die "Stopped: no connection to $host." ;;
        esac
    done
done

printf '\n%s imported, %s failed\n' $imported $failed
[ $failed -eq 0 ] || echo 'Import each FAILED module by hand: Modules > My Module Toolbox > Add > Import from file'
[ $failed -eq 0 ]
