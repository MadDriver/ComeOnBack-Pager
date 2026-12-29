#!/usr/bin/env bash
# Tests record-check.sh with made-up answers from GitHub. Needs nothing.
set -euo pipefail

scripts=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
mkdir "$work/bin"
cat >"$work/bin/gh" <<'GH'
#!/usr/bin/env bash
case "$*" in
  "api repos/o/r/commits/abc "*) [ -z "${UNKNOWN:-}" ] && echo "${KNOWN:-abc}" ;;
  "api -X POST repos/o/r/statuses/abc "*) printf '%s\n' "$@" >"$SENT"; [ -z "${REFUSED:-}" ] && echo "${BY:-lunoho}" ;;
  *) exit 1 ;;
esac
GH
chmod +x "$work/bin/gh"
export PATH="$work/bin:$PATH" SENT="$work/sent"

passed=0
failed=0
# record <test> <expected exit code> <text its output must have> <sent|nothing> [VAR=value...]
record() {
  local test=$1 expected=$2 text=$3 sends=$4 status=0
  shift 4
  rm -f "$SENT"
  env "$@" "$BASH" "$scripts/record-check.sh" o/r abc success "$(printf '9 passed%.0s' $(seq 30))" \
    >"$work/log" 2>&1 || status=$?
  if [ "$status" = "$expected" ] && grep -qF -- "$text" "$work/log" \
    && [ "$sends" = "$([ -e "$SENT" ] && echo sent || echo nothing)" ]; then
    passed=$((passed + 1))
    echo "ok    $test"
  else
    failed=$((failed + 1))
    printf 'FAIL  %s (exit %s)\n%s\n' "$test" "$status" "$(cat "$work/log")"
  fi
}
record "records a commit that GitHub has" 0 "laptop/check success" sent X=
if ! grep -qx 'context=laptop/check' "$SENT" || ! grep -qx 'state=success' "$SENT" \
  || [ "$(grep '^description=' "$SENT" | wc -c)" -gt 153 ]; then
  echo "FAIL  sends the context, the state and at most 140 characters"
  failed=$((failed + 1))
fi
record "records nothing for a commit GitHub doesn't know" 1 "NOT RECORDED" nothing UNKNOWN=1
record "records nothing if GitHub names another commit" 1 "NOT RECORDED" nothing KNOWN=def
record "says so if GitHub refuses" 1 "NOT RECORDED on GitHub: it refused" sent REFUSED=1
record "says so if another account did it" 1 "set by somebody" sent BY=somebody

echo "$passed passed, $failed failed"
[ "$failed" -eq 0 ]
