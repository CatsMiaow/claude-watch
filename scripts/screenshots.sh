#!/bin/sh
# Draws the panel images of the README into assets/ from made-up sessions. Run ./build.sh first.
# The real app reads a temporary home folder with its own `claude` stub and git repositories, so none of your sessions show.
set -eu
cd "$(dirname "$0")/.."
APP=$PWD/build/ClaudeWatch.app/Contents/MacOS/ClaudeWatch
OUT=$PWD/assets
DEMO=$(mktemp -d)
PIDS=
trap 'kill $PIDS; wait 2>/dev/null; rm -rf "$DEMO"' EXIT
CODE=$DEMO/code
mkdir -p "$DEMO/bin" "$DEMO/.claude/sessions" "$DEMO/.claude/projects/demo" "$CODE"
echo "export PATH=$DEMO/bin:\$PATH" > "$DEMO/.zprofile"

repo() { git init -q -b "$2" "$CODE/$1"; git -C "$CODE/$1" -c user.name=demo -c user.email=demo@example.com commit -q --allow-empty -m demo; }
repo docs-site main
repo payments-api main
repo storefront main
git -C "$CODE/storefront" worktree add -q -b feat/search "$CODE/storefront-search"
git -C "$CODE/storefront" worktree add -q -b fix/login-redirect "$CODE/storefront-login"

SEP=
# session <folder> <name> <kind> <status> <waitingFor> <remote control id> <topic>
session() {
  script -q /dev/null sleep 300 >/dev/null 2>&1 </dev/null &  # a process with a terminal, as a real session has
  sleep 0.2
  pid=$(pgrep -P $!)
  PIDS="$PIDS $pid"
  printf '%s{"cwd":"%s","kind":"%s","startedAt":%s,"sessionId":"%s","name":"%s","pid":%s,"status":"%s"%s}' \
    "$SEP" "$CODE/$1" "$3" "$pid" "$2" "$2" "$pid" "$4" "${5:+,\"waitingFor\":\"$5\"}" >> "$DEMO/agents.json"
  SEP=,
  printf '{"type":"ai-title","aiTitle":"%s"}\n' "$7" > "$DEMO/.claude/projects/demo/$2.jsonl"
  printf '{"bridgeSessionId":%s}' "${6:-null}" > "$DEMO/.claude/sessions/$pid.json"
}
printf '[' > "$DEMO/agents.json"
session docs-site         api-reference  background  busy    ''                  ''          'Regenerate the API reference'
session payments-api      refund-retries interactive busy    ''                  '"session"' 'Retry failed refund webhooks'
session payments-api      refund-tests   interactive idle    ''                  ''          'Cover partial refunds with tests'
session storefront        checkout-copy  interactive idle    ''                  ''          'Shorten the checkout copy'
session storefront-login  login-redirect interactive busy    ''                  ''          'Fix the redirect loop after login'
session storefront-search search-filters interactive waiting 'permission prompt' ''          'Add filters to the search page'
printf ']' >> "$DEMO/agents.json"

RESET=$(date -u -v+2d -v+5H +%Y-%m-%dT%H:%M:%SZ)
cat > "$DEMO/bin/claude" <<EOF
#!/bin/sh
[ "\$1" = agents ] && exec cat "$DEMO/agents.json"
echo '{"type":"control_response","response":{"response":{"rate_limits":{"seven_day":{"utilization":58,"resets_at":"$RESET"}}}}}'
EOF
chmod +x "$DEMO/bin/claude"

# shot <image> <theme> [option...]
shot() {
  out=$OUT/$1.png
  echo "{\"theme\":\"$2\"}" > "$DEMO/.claude/settings.json"
  shift 2
  HOME=$DEMO ZDOTDIR=$DEMO CFFIXED_USER_HOME=$DEMO "$APP" --snapshot "$out" "$@" -AppleLanguages '(en)'
}
shot panel dark
shot names-off dark --hide-session
shot details dark --expanded
shot collapsed dark --collapsed
shot full-screen dark --full-screen
