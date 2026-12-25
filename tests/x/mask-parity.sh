#!/bin/bash
# The masker of the MCP server knows the token shapes of af_mask (tests/fixtures/mask/secrets-new.txt): a build log goes to the
# model through it. The two rule sets are kept apart on purpose (the server ships as one file), so this compares them.
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
command -v node >/dev/null 2>&1 || { echo "ok   skipped: no node"; exit 0; }
f=tests/fixtures/mask/secrets-new.txt
sed -n '/^const SECRET_RULES/,/^];/p;/^const MAX_LINE/p;/^const PEM_/p;/^const B64_LINE/p;/^function maskLine/,/^}/p;/^function maskSecrets/,/^}/p' integrations/mcp/server.mjs > "$tmp/mask.js"
echo 'process.stdout.write(maskSecrets(require("fs").readFileSync(process.argv[2], "utf8")));' >> "$tmp/mask.js"
out="$(node "$tmp/mask.js" "$f")"; expect "the masker runs" "$?" 0
expect "MCP: no newer token shape survives" "$(grep SECRET <<<"$out" | cut -c1-40)" ""
expect "MCP: as many lines as before" "$(wc -l <<<"$out" | tr -d ' ')" "$(wc -l < "$f" | tr -d ' ')"
[ "$fails" = 0 ]
