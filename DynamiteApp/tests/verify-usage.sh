#!/bin/bash
set -euo pipefail

TESTS_DIR="$(cd "$(dirname "$0")" && pwd)"
USAGE_DIR="$TESTS_DIR/../Dynamite/Usage"
CHECK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/dynamite-usage.XXXXXX")"
trap 'find "$CHECK_DIR" -depth -delete' EXIT

# Run the shipped script with its destination redirected to the test directory.
python3 - "$USAGE_DIR/ClaudeUsageStatusLine.pl" "$CHECK_DIR" <<'PY'
from pathlib import Path
import sys

script = Path(sys.argv[1]).read_text()
script = script.replace('my $home = (getpwuid($<))[7] or exit 0;', 'my $home = shift;')
Path(sys.argv[2], 'statusline.pl').write_text(script)
PY
printf '%s' '{"rate_limits":{"five_hour":{"used_percentage":37}},"workspace":{"path":"/private"},"session_id":"private"}' |
    /usr/bin/perl "$CHECK_DIR/statusline.pl" "$CHECK_DIR"

cd "$USAGE_DIR"
xcrun swiftc Models/AgentCatalog.swift Models/UsageAgentSelection.swift Models/RateLimitTypes.swift Providers/*.swift Services/UsageCLI.swift Services/UsagePaths.swift Services/UsageDesktopApp.swift \
    Detection/CliCommandResolver.swift "$TESTS_DIR/main.swift" -o "$CHECK_DIR/verify"
"$CHECK_DIR/verify" "$CHECK_DIR/Library/Application Support/Dynamite/ClaudeUsage.json"
