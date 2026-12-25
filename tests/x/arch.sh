#!/bin/bash
# doctor's Intel-only notes (lib/x-arch.sh), with stand-ins for uname, sysctl and file.
. "$(dirname "$0")/lib.sh"
mkdir -p "$tmp/bin"
printf '%s\n' '#!/bin/bash' 'echo Darwin' > "$tmp/bin/uname"
printf '%s\n' '#!/bin/bash' 'echo "${FAKE_ARM:-1}"' > "$tmp/bin/sysctl"
printf '%s\n' '#!/bin/bash' 'case "$2" in */jq) echo "Mach-O 64-bit executable x86_64" ;; */gh) echo "Mach-O universal binary with 2 architectures: [x86_64] [arm64]" ;; */node) echo "Mach-O 64-bit executable arm64" ;; *) echo "Bourne-Again shell script text executable" ;; esac' > "$tmp/bin/file"
for t in jq gh node vercel; do printf '#!/bin/sh\n' > "$tmp/bin/$t"; done
chmod +x "$tmp/bin/"*
notes() { PATH="$tmp/bin:/usr/bin:/bin" bash -c '. lib/x-arch.sh; ARCH_TOOLS="jq gh node vercel"; arch_doctor_lines'; }
expect "only the Intel-only program, scripts skipped" "$(notes)" "NOTE jq is built for Intel only ($tmp/bin/jq); it stops working without Rosetta   -> install the Apple silicon (arm64) version of jq again"
expect "nothing on an Intel Mac" "$(FAKE_ARM=0 notes)" ""
expect "from the Intel Homebrew" "$(bash -c '. lib/x-arch.sh; arch_fix gh /usr/local/Cellar/gh/2.0/bin/gh')" "/opt/homebrew/bin/brew install gh (the one in /usr/local is the Intel Homebrew)"
exit "$fails"
