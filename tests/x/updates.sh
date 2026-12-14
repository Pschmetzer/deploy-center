#!/bin/bash
# deploys updates with a fake brew and mas.
. "$(dirname "$0")/lib.sh"
set +e
cat > "$tmp/brew" <<'B'
#!/bin/bash
echo '{"formulae":[{"name":"jq","installed_versions":["1.6"],"current_version":"1.7","pinned":false}],"casks":[{"name":"vlc","installed_versions":"3.0","current_version":"3.1"}]}'
B
printf '#!/bin/bash\necho "497799835 Xcode (15.0 -> 16.0)"\n' > "$tmp/mas"
chmod +x "$tmp/brew" "$tmp/mas"; export DEPLOYS_BREW="$tmp/brew" DEPLOYS_MAS="$tmp/mas"
j="$(cli updates --json)"
expect "three updates" "$(jq -r '[.items[]|.source+":"+.name+":"+.latest]|join(" ")' <<<"$j")" "formula:jq:1.7 cask:vlc:3.1 appstore:Xcode:16.0"
expect "commands" "$(jq -r '.items[2].command' <<<"$j")" "mas upgrade 497799835"
has "text" "$(cli updates)" "brew upgrade --cask vlc"
has "no mas: a note" "$(DEPLOYS_MAS="$tmp/none" cli updates)" "brew install mas"
exit "$fails"
