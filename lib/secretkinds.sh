# shellcheck shell=bash
# lib/secretkinds.sh — the key shapes `deploys transcript-secrets` and `deploys env-reach` look for.

# secret_kinds: JSON [[name, regex, production]]; production: the key acts on live things, so a .env file with one counts.
secret_kinds() {
  cat <<'JSON'
[["Anthropic/OpenAI key", "\\bsk-(ant-|proj-)[A-Za-z0-9_-]{20,}", false],
 ["Stripe live key", "\\b(sk|rk)_live_[A-Za-z0-9]{16,}", true],
 ["GitHub token", "\\b(gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,})", true],
 ["GitLab token", "\\bglpat-[A-Za-z0-9_-]{20,}", true],
 ["Slack token", "\\bxox[abprs]-[0-9]{8,}-[A-Za-z0-9-]{10,}", false],
 ["AWS access key", "\\bAKIA[A-Z0-9]{16}\\b", true],
 ["Google API key", "\\bAIza[A-Za-z0-9_-]{35}", false],
 ["npm token", "\\bnpm_[A-Za-z0-9]{36}", false],
 ["Render key", "\\brnd_[A-Za-z0-9]{24,}", true],
 ["Vercel token", "\\b(vcp|vck)_[A-Za-z0-9_-]{24,}", true],
 ["webhook secret", "\\bwhsec_[A-Za-z0-9]{24,}", false],
 ["private key", "-----BEGIN [A-Z ]*PRIVATE KEY-----[\\\\nr\\s]+[A-Za-z0-9+/]{20,}", false],
 ["database password", "(postgres(ql)?|mysql|mariadb|mongodb(\\+srv)?|rediss?)://[^/\\s:@\"*]*:[^@\\s\"*<>$\\[\\]{}]{8,}@[A-Za-z0-9.-]+\\.[a-z]{2,}", true]]
JSON
}
