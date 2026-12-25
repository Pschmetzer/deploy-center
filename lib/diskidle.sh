# shellcheck shell=bash
# lib/diskidle.sh — `deploys disk idle`: project folders nobody touched for a while, each with a delete recommendation.
#
#   deploys disk idle [--days 14] [--refresh] [--json]          the folders, a rating, the reasons and a plan
#   deploys disk idle apply <folder> [--yes] [--include-yellow] [--json]   carry out the plan of one folder
#
# Folders one and two levels under the clean roots (clean.json) whose newest file is older than --days days (.git and
# .DS_Store aside). A folder whose own children changed lately is split into its children; a git checkout never is.
# Each folder gets a rating:
#   red "keep"      a marker file (NICHT-LOESCHEN*, DO-NOT-DELETE*, .keep-deploy-center); a git repository with
#                   changes, a stash or commits on no remote; its name or path written in code or JSON of a folder
#                   changed within --days days (venv, node_modules, site-packages skipped); or nothing but trained
#                   weights with no other copy anywhere.
#   green "safe"    what goes is: intermediate training checkpoints (name_000001500.safetensors, checkpoint-1500/)
#                   when the run has a final file (else the last step stays), weights byte-identical to a file
#                   elsewhere under the roots or in the Hugging Face cache, caches, virtualenvs, node_modules,
#                   __pycache__ and build output, and the data of a benchmark or test folder whose result is written
#                   in a small doc (ERGEBNIS*.md, RESULT*.md, README.md): its docs and scripts under 1 MB stay.
#   yellow "your call"  finished media (mp4, mov, png … in out/, output/, export/), measurement data, anything else.
# The plan says which subpaths go and which stay, and the GB it frees. A yellow plan also drops the data no rule
# knows; media in out/, docs, small scripts and unique weights stay in every plan.
# `apply` measures the folder again, refuses red, wants --include-yellow for yellow, and with --yes moves exactly the
# planned subpaths to the Trash (never rm); without --yes it shows the plan. It refuses when the plan differs from the
# one in the cached list (the folder changed since): search again first, and while a process works in the folder.
# Never automatic: the perf agent only
# refreshes the cached list once a day at the lowest priority (idle.json).
# Sourced by deploys; uses die, journal_add, clean_cfg, trap_fn, DISK_DIR, disk_now, disk_cfg, disk_gb, disk_free_kb.

disk_idle_days() { local d; d="$(disk_cfg .idleDays)"; [[ "$d" =~ ^[0-9]+$ ]] && [ "$d" -ge 1 ] || d=14; printf '%s' "$d"; }
disk_idle_hf() { printf '%s' "${HF_HOME:-$HOME/.cache/huggingface}"; }
disk_idle_trash() { printf '%s' "${DEPLOYS_TRASH_DIR:-$HOME/.Trash}"; }

# Whether a file below <dir> changed within <days> days (.git and Finder's .DS_Store do not count).
disk_idle_recent() {  # disk_idle_recent <dir> <days> [maxdepth]
  local md=(); [ -z "${3:-}" ] || md=(-maxdepth "$3")
  local out rc=0   # out of time: counts as changed, so nothing is retired on a guess
  out="$(disk_find_limited "${DEPLOYS_DISK_FIND_SECS:-20}" "$1" ${md[@]+"${md[@]}"} -name .git -prune -o -type f ! -name .DS_Store -mtime "-$2" -print -quit)" || rc=$?
  [ -n "$out" ] || [ "$rc" = 124 ]
}

# The folders to rate ("unit\t<path>") and the active places whose code may name them ("place\t<path>\t<maxdepth>").
disk_idle_scan() {  # disk_idle_scan <days>
  local days="$1" r d c
  while IFS= read -r r; do
    [ -n "$r" ] || continue; r="${r/#\~/$HOME}"; r="${r%/}"; [ -d "$r" ] || continue
    printf 'place\t%s\t1\n' "$r"
    for d in "$r"/*/; do
      d="${d%/}"; [ -d "$d" ] && [ ! -L "$d" ] || continue
      if ! disk_idle_recent "$d" "$days"; then printf 'unit\t%s\n' "$d"; continue; fi
      if [ -e "$d/.git" ]; then printf 'place\t%s\t\n' "$d"; continue; fi
      printf 'place\t%s\t1\n' "$d"
      for c in "$d"/*/; do
        c="${c%/}"; [ -d "$c" ] && [ ! -L "$c" ] || continue
        if disk_idle_recent "$c" "$days"; then printf 'place\t%s\t\n' "$c"; else printf 'unit\t%s\n' "$c"; fi
      done
    done
  done < <(clean_cfg '.roots[]?')
}

# Weight files of 1 MB and more under the roots and every file of 1 MB and more in the Hugging Face cache:
# "<bytes>\t<path>", for the duplicate check. 10 minutes at most per search: a file missing here only keeps its copy.
disk_idle_index() {
  local r hf; hf="$(disk_idle_hf)"
  { while IFS= read -r r; do
      [ -n "$r" ] || continue; r="${r/#\~/$HOME}"; [ -d "$r" ] || continue
      disk_find_limited 600 "$r" \( -name node_modules -o -name .git -o -name venv -o -name .venv -o -name site-packages \) -prune -o -type f -size +1024k \
        \( -iname '*.safetensors' -o -iname '*.pt' -o -iname '*.pth' -o -iname '*.ckpt' -o -iname '*.gguf' \) -print0 || true
    done < <(clean_cfg '.roots[]?')
    [ ! -d "$hf" ] || disk_find_limited 600 "$hf" -type f -size +1024k -print0 || true
  } | perl -0ne 'chomp; next if /[\t\n]/; my @s = stat($_) or next; print "$s[7]\t$_\n"'
}

# The names of the folders to rate, searched for in code and JSON of the active places: "<name>\t<file>" (the
# first file per name). A name counts as written when a path separator, a quote or = stands before it and a
# separator or a quote after it ("lora-old/model.safetensors", 'lora-old'). When a search runs out of time every name gets
# the file "?": it could stand in what was not searched, so its folder stays.
disk_idle_refs() {  # disk_idle_refs <scan file> <names file>
  local scan="$1" names="$2" p md
  [ -s "$names" ] || return 0
  while IFS=$'\t' read -r _ p md; do
    [ -d "$p" ] || continue
    disk_find_limited 600 "$p" ${md:+-maxdepth "$md"} \( -name node_modules -o -name venv -o -name .venv -o -name site-packages -o -name .git -o -name __pycache__ \) -prune \
      -o -type f -size -1024k \( -name '*.py' -o -name '*.sh' -o -name '*.js' -o -name '*.mjs' -o -name '*.cjs' -o -name '*.ts' -o -name '*.tsx' \
      -o -name '*.jsx' -o -name '*.json' -o -name '*.yaml' -o -name '*.yml' -o -name '*.toml' -o -name '*.ipynb' -o -name '*.swift' -o -name '*.rb' \
      -o -name '*.go' -o -name '*.rs' -o -name '*.cfg' -o -name '*.ini' -o -name '.env' -o -name Makefile -o -name Dockerfile \) -print0 || { [ $? != 124 ] || printf '\ntimeout\0'; }
  done < <(grep "$(printf '^place\t')" "$scan") | perl -e '
    open my $n, "<", $ARGV[0] or exit 0; my @n = grep { length } map { chomp; $_ } <$n>; exit 0 unless @n;
    my $alt = join "|", map { quotemeta } sort { length($b) <=> length($a) } @n;
    my $re = qr{(?:^|(?<=[/"\x27`=]))($alt)(?=[/"\x27`]|$)}m;
    my @files = do { local $/ = "\0"; map { chomp; $_ } <STDIN> }; my %seen;
    if (grep { $_ eq "\ntimeout" } @files) { print "$_\t?\n" for @n; exit 0 }
    for my $f (@files) {
      next if $f =~ /[\t\n]/;
      open my $h, "<", $f or next; my $t = do { local $/; <$h> }; next unless defined $t;
      while ($t =~ /$re/g) { next if $seen{$1}++; print "$1\t$f\n" }
    }' "$names"
}

# One folder, walked once: sizes, the newest file, the class of every file, the checkpoints and duplicates, the
# level (green, yellow, or redmodel: nothing to drop but weights with no other copy) and the plan. JSON on stdout.
DISK_IDLE_PL='
use strict; use warnings; use File::Find (); use JSON::PP ();
my ($unit, $index, $samef) = @ARGV; my $MB = 1048576;
my %cachedir = map { $_ => 1 } qw(node_modules venv .venv __pycache__ .pytest_cache .mypy_cache .ruff_cache .next .turbo .parcel-cache .cache .gradle .ipynb_checkpoints DerivedData);
my %builddir = map { $_ => 1 } qw(build dist .build target);
my @manifest = qw(package.json pyproject.toml setup.py Cargo.toml Package.swift CMakeLists.txt Makefile build.gradle);
my %outdir = map { $_ => 1 } qw(out output outputs export exports render renders);
my $wext = qr/\.(?:safetensors|pt|pth|ckpt|gguf)$/i;
my $media = qr/\.(?:mp4|mov|m4v|mkv|avi|webm|gif|png|jpe?g|webp|heic|tiff?|exr|wav|mp3|flac|aac|m4a)$/i;
my $data = qr/\.(?:csv|tsv|parquet|feather|arrow|h5|hdf5|npy|npz|jsonl|ndjson|log|db|sqlite3?|pkl|pickle|tfrecord|mat)$/i;
my $doc = qr/\.(?:md|markdown|txt|rst|pdf|org)$/i;
my $script = qr/(?:\.(?:py|sh|bash|zsh|js|mjs|cjs|ts|tsx|jsx|ipynb|json|ya?ml|toml|cfg|ini|swift|rb|go|rs|r|jl|lua|c|h|cpp|hpp|java|kt|sql|html|css)$|^(?:Makefile|Dockerfile|Procfile|\.gitignore|\.env.*|requirements[^\/]*\.txt)$)/i;
my (@ent, @weights, @markers, %cbytes, %ccls, $cur); my $newest = 0;
my $alloc = sub { defined $_[0][12] ? $_[0][12] * 512 : $_[0][7] };
File::Find::find({ no_chdir => 1, wanted => sub {
  my $p = $File::Find::name; return if $p eq $unit;
  my $rel = substr($p, length($unit) + 1); my @st = lstat($p) or return;
  my $isdir = (-d _) && !(-l _); (my $base = $rel) =~ s{.*/}{};
  if (defined $cur && index($rel, "$cur/") == 0) {
    return if $isdir;
    $cbytes{$cur} += $alloc->(\@st);
    $newest = $st[9] if $ccls{$cur} ne "git" && $base ne ".DS_Store" && $st[9] > $newest;
    return;
  }
  undef $cur;
  if ($isdir) {
    my $parent = $rel =~ m{^(.*)/} ? "$unit/$1" : $unit;
    if ($base eq ".git") { $cur = $rel; $ccls{$rel} = "git"; $cbytes{$rel} = 0 }
    elsif ($cachedir{$base} || ($builddir{$base} && grep { -e "$parent/$_" } @manifest)) { $cur = $rel; $ccls{$rel} = "cache"; $cbytes{$rel} = 0 }
    return;
  }
  my $b = $alloc->(\@st);
  $newest = $st[9] if $base ne ".DS_Store" && $st[9] > $newest;
  if ($rel =~ /[\n\t]/) { (my $s = $rel) =~ s/[\n\t]/?/g; push @ent, [$s, $b, "odd"]; return }
  if ($base =~ /^(?:NICHT-LOESCHEN|DO-NOT-DELETE)/i || $base eq ".keep-deploy-center") { push @markers, $rel; push @ent, [$rel, $b, "marker"]; return }
  if (-l _) { push @ent, [$rel, $b, "other"]; return }
  if ($base =~ $wext) { push @weights, [$rel, $b, $st[7]]; return }
  my $dirs = $rel =~ m{^(.*)/} ? $1 : "";
  my $inout = grep { $outdir{lc $_} } split m{/}, $dirs;
  my $c = $base =~ $media ? ($inout ? "mediaout" : "media")
        : ($st[7] < $MB && $base =~ $doc) ? "doc"
        : ($st[7] < $MB && $base =~ $script) ? "script"
        : $base =~ $data ? "data" : "other";
  push @ent, [$rel, $b, $c];
}}, $unit);
push @ent, [$_, $cbytes{$_}, $ccls{$_}] for keys %cbytes;

# Checkpoints: runs of step files in one folder (name_000001500.safetensors, name-step1500.pt) and checkpoint-N folders.
my (%run, %finals, %ckdir);
my $split = sub { my ($r) = @_; $r =~ m{^(?:(.*)/)?([^/]+)$}; (defined $1 ? $1 : "", $2) };
for my $w (@weights) {
  my ($d, $b) = $split->($w->[0]); (my $stem = $b) =~ s/\.[^.]+$//;
  my ($r, $s);
  if ($stem !~ /-of-\d+$/ && ($stem =~ /^(.*?)[-_.](?:step|steps|epoch|ep|checkpoint|ckpt|iter)[-_]?(\d+)$/i || $stem =~ /^(.*?)[-_.](0\d{5,})$/ || $stem =~ /^()(?:step|epoch|checkpoint|ckpt|iter)[-_]?(\d+)$/i)) { ($r, $s) = ($1, $2) }
  my ($pd, $pb) = $d ne "" ? $split->($d) : ("", "");
  if (!defined $s && $pb =~ /^(?:checkpoint|step|ckpt|epoch)[-_]?(\d+)$/i) { $ckdir{$d} = [$pd, $1 + 0]; $w->[3] = "dir"; next }
  $s = undef if defined $s && $s =~ /^(?:19|20)\d\d(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\d|3[01])$/;   # a date, not a step
  if (defined $s) { $w->[3] = "f\0$d\0" . lc($r); $w->[4] = $s + 0; push @{ $run{$w->[3]} }, $w; next }
  $finals{"$d\0" . lc $stem} = 1; $finals{"$d\0*"} = 1;
}
my (%class, $ckfinal, $cklast);   # rel -> class for weights; ckpt folders below
for my $k (keys %run) {
  my (undef, $d, $r) = split /\0/, $k, 3; my @w = @{ $run{$k} };
  my $fin = $r eq "" ? $finals{"$d\0*"} : grep { $finals{"$d\0$r$_"} } ("", "-final", "_final", ".final", "-last", "_last", "-best", "_best");
  my $max = (sort { $b <=> $a } map { $_->[4] } @w)[0];
  for my $w (@w) { $class{$w->[0]} = ($fin || $w->[4] < $max) ? "ckpt" : "cand" }
  if ($fin) { $ckfinal = 1 } else { $cklast = 1 }
}
my (%ckgo);
my %bypd; push @{ $bypd{$ckdir{$_}[0]} }, $_ for keys %ckdir;
for my $pd (keys %bypd) {
  my @d = @{ $bypd{$pd} }; my $max = (sort { $b <=> $a } map { $ckdir{$_}[1] } @d)[0];
  my $fin = $finals{"$pd\0*"};
  for my $d (@d) { $ckgo{$d} = ($fin || $ckdir{$d}[1] < $max) ? 1 : 0 }
  if ($fin) { $ckfinal = 1 } else { $cklast = 1 }
}
my $inck = sub { my ($rel) = @_; for my $d (keys %ckgo) { return $d if index($rel, "$d/") == 0 } undef };

# Duplicates: same size, then the same bytes, outside this folder.
my %idx;
if (open my $ih, "<", $index) { while (<$ih>) { chomp; my ($s, $p) = split /\t/, $_, 2; push @{ $idx{$s} }, $p if defined $p } }
my $same = sub {
  my ($x, $y) = @_; open my $fa, "<:raw", $x or return 0; open my $fb, "<:raw", $y or return 0;
  while (1) { my ($a1, $b1); my $na = read($fa, $a1, 4 << 20); my $nb = read($fb, $b1, 4 << 20);
    return 0 unless defined $na && defined $nb && $na == $nb; return 1 if $na == 0; return 0 if $a1 ne $b1 }
};
my ($dupof, %samec);
if (defined $samef && open my $sh, "<", $samef) { while (<$sh>) { chomp; my ($k, $v) = split /\t/; $samec{$k} = $v if defined $v && $v =~ /^[01]$/ } close $sh }
# Hard links: how many names of a file lie in this folder. Its size counts once.
my %inside;
for my $w (@weights) {
  my @s = stat("$unit/$w->[0]") or next; $w->[5] = "$s[0]:$s[1]"; $w->[6] = $s[3];
  $w->[1] = 0 if $inside{$w->[5]}++;
}
for my $w (@weights) {
  my $c = $class{$w->[0]};
  if (($w->[3] // "") eq "dir") { my $d = $inck->($w->[0]); $c = (defined $d && $ckgo{$d}) ? "ckpt" : "cand" }
  $c //= "cand";
  # A name outside this folder holds the same file: dropping these frees nothing, whatever other copies there are.
  if ($c eq "cand" && defined $w->[5] && $w->[6] > $inside{$w->[5]}) { $c = "linked" }
  if ($c eq "cand") {
    $c = "model";
    for my $o (@{ $idx{$w->[2]} || [] }) {
      next if index($o, "$unit/") == 0;
      my @x = stat("$unit/$w->[0]"); my @y = stat($o);
      # The byte-by-byte answer is kept by device, inode, size and mtime of both files: the next run reads no bytes.
      my $key = join(":", @x[0, 1, 7, 9]) . "|" . join(":", @y[0, 1, 7, 9]);
      my $eq = $samec{$key};
      if (!defined $eq) {
        $eq = $same->("$unit/$w->[0]", $o) ? 1 : 0; $samec{$key} = $eq;
        if (defined $samef && open my $sh, ">>", $samef) { print $sh "$key\t$eq\n"; close $sh }
      }
      if ($eq) { $c = "dup"; $dupof //= $o; last }
    }
  }
  push @ent, [$w->[0], $w->[1], $c];
}
# Everything else in a checkpoint folder goes with it, or stays with the last one.
for my $e (@ent) {
  next if $e->[2] eq "ckpt" || $e->[2] eq "dup" || $e->[2] eq "model" || $e->[2] eq "linked";
  for my $d (keys %ckgo) { next unless index($e->[0], "$d/") == 0; $e->[2] = $ckgo{$d} ? "ckpt" : "ckptlast"; last }
}

# A benchmark or test folder whose result is written down: its data goes.
(my $uname = $unit) =~ s{.*/}{};
my ($bench) = grep { /^(?:ERGEBNIS|RESULTS?)[^\/]*\.md$/i } map { $_->[0] } grep { $_->[0] !~ m{/} && $_->[2] eq "doc" } @ent;
if (!defined $bench && $uname =~ /bench|test|experiment|eval|trial|probe|try|demo|sandbox|playground|scratch|tmp/i) {
  ($bench) = grep { /^README[^\/]*\.md$/i } map { $_->[0] } grep { $_->[0] !~ m{/} && $_->[2] eq "doc" } @ent;
}
my %safe = map { $_ => 1 } qw(cache ckpt dup);
my %rest = map { $_ => 1 } qw(media data other);
my %t; my ($total, $benchkb) = (0, 0);
for my $e (@ent) {
  $total += $e->[1]; $t{$e->[2]} += $e->[1]; $t{"n_" . $e->[2]}++;
  if (defined $bench && $rest{$e->[2]}) { $benchkb += $e->[1] }
}
my $kb = sub { int(($_[0] || 0) / 1024) };
my $safeb = ($t{cache} // 0) + ($t{ckpt} // 0) + ($t{dup} // 0) + (defined $bench ? $benchkb : 0);
my $restb = defined $bench ? 0 : ($t{media} // 0) + ($t{data} // 0) + ($t{other} // 0);
my $level = ($t{mediaout} // 0) > 0 ? "yellow"
          : ($restb > 50 * $MB && $restb > 0.05 * $total) ? "yellow"
          : $safeb > 0 ? "green"
          : ($t{n_model} // 0) > 0 ? "redmodel" : "yellow";
my $goes = sub { my ($c) = @_; return 0 if $level eq "redmodel"; return 1 if $safe{$c}; return 1 if $rest{$c} && (defined $bench || $level eq "yellow"); 0 };

# The plan: each file or folder that goes (or stays), as high up as nothing of the other kind lies below it.
my (%hasgo, %hasstay, %plan);
for my $e (@ent) { my $g = $goes->($e->[2]); my @c = split m{/}, $e->[0];
  for my $i (1 .. $#c) { my $a = join "/", @c[0 .. $i - 1]; if ($g) { $hasgo{$a} = 1 } else { $hasstay{$a} = 1 } } }
for my $e (@ent) {
  my $g = $goes->($e->[2]); my $other = $g ? \%hasstay : \%hasgo; my @c = split m{/}, $e->[0]; my $top = $e->[0];
  for my $i (1 .. $#c) { my $a = join "/", @c[0 .. $i - 1]; unless ($other->{$a}) { $top = $a; last } }
  $plan{$g ? "goes" : "stays"}{$top} += $e->[1];
}
my $list = sub { my ($h) = @_; [ map { { path => $_, kb => $kb->($h->{$_}) } } sort { $h->{$b} <=> $h->{$a} || $a cmp $b } keys %$h ] };
my $g = $list->($plan{goes} || {});
my %cn; $cn{ (split m{/}, $_)[-1] } = 1 for grep { $ccls{$_} eq "cache" } keys %ccls;
print JSON::PP->new->canonical->encode({
  kb => $kb->($total), newest => $newest, level => $level, markers => [sort @markers],
  goes => $g, stays => $list->($plan{stays} || {}), freesKB => do { my $s = 0; $s += $_->{kb} for @$g; $s },
  checkpoints => { n => ($t{n_ckpt} // 0), kb => $kb->($t{ckpt}), final => ($ckfinal && !$cklast ? JSON::PP::true : JSON::PP::false) },
  duplicates => { n => ($t{n_dup} // 0), kb => $kb->($t{dup}), of => $dupof },
  caches => { kb => $kb->($t{cache}), names => [sort keys %cn] },
  models => { n => ($t{n_model} // 0), kb => $kb->($t{model}) },
  linked => { n => ($t{n_linked} // 0), kb => $kb->($t{linked}) },
  bench => (defined $bench ? { doc => $bench, kb => $kb->($benchkb) } : undef),
  mediaKB => $kb->($t{mediaout}), dataKB => $kb->(defined $bench ? 0 : $t{data}),
  otherKB => $kb->(defined $bench ? 0 : ($t{media} // 0) + ($t{other} // 0)),
}), "\n";
'

# Why a folder's git repositories must stay: "<code>\t<repo, relative>\t<n>" per finding.
disk_idle_git() {  # disk_idle_git <folder>
  local u="$1" g r rel n
  { disk_find_limited 120 "$u" \( -name node_modules -o -name venv -o -name .venv \) -prune -o -name .git -print || { [ $? != 124 ] || echo "?"; }; } | while IFS= read -r g; do
    # Not all of it searched: a repository with open work may lie in the rest.
    [ "$g" != "?" ] || { printf 'unchecked\tgit repositories\t0\n'; continue; }
    r="${g%/.git}"; rel="${r#"$u"}"; rel="${rel#/}"; [ -n "$rel" ] || rel="."
    # A repository git cannot read may hold open work. A broken .git inside another checkout does not fail: git answers
    # for the outer one, told by a prefix.
    local st top
    top="$(git -C "$r" rev-parse --show-prefix 2>/dev/null)" && [ -z "$top" ] && st="$(git -C "$r" status --porcelain 2>/dev/null)" || { printf 'git-unreadable\t%s\t0\n' "$rel"; continue; }
    [ -z "$st" ] && ! git_hidden_changes "$r" || printf 'git-changes\t%s\t0\n' "$rel"   # lib/diskworktrees.sh
    ! git -C "$r" rev-parse -q --verify refs/stash >/dev/null 2>&1 || printf 'git-stash\t%s\t0\n' "$rel"
    # Commits git could not count may be on no remote.
    n="$(git -C "$r" rev-list --count --all --not --remotes 2>/dev/null)" || { printf 'unchecked\tunpushed commits in %s\t0\n' "$rel"; continue; }
    [ "${n:-0}" = 0 ] || printf 'git-unpushed\t%s\t%s\n' "$rel" "$n"
  done
}

# One folder as the list shows it: the walk, plus the red reasons the walk cannot see (git, references).
disk_idle_rate() {  # disk_idle_rate <folder> <index file> <refs file>
  local u="$1" walk git ref
  walk="$(disk_limit 3600 perl -e "$DISK_IDLE_PL" "$u" "$2" "${DISK_DIR:?}/idle-same.tsv")" || return 1
  git="$(disk_idle_git "$u")"
  ref="$(awk -F'\t' -v n="${u##*/}" '$1 == n { print $2; exit }' "$3" 2>/dev/null)"
  printf '%s\n' "$walk" | jq -c --arg path "$u" --arg git "$git" --arg ref "$ref" --arg home "$HOME" "$DISK_IDLE_JQ_TEXT"'
    def short: if startswith($home + "/") then "~" + .[($home | length):] else . end;
    ($git | split("\n") | map(select(length > 0) | split("\t") | {code:.[0], arg:.[1], n:(.[2] | tonumber)})) as $g |
    ([.markers[] | {code:"marker", arg:.}] + $g + (if $ref == "?" then [{code:"unchecked", arg:"code that names it"}] elif $ref != "" then [{code:"referenced", arg:($ref | short)}] else [] end)) as $red |
    . as $a |
    (if ($red | length) > 0 then {rating:"red", reasons:$red, goes:[], stays:[{path:".", kb:$a.kb}], freesKB:0}
     elif $a.level == "redmodel" then {rating:"red", reasons:[{code:"models", n:$a.models.n, kb:$a.models.kb}], goes:[], freesKB:0}
     else {rating:$a.level, reasons:(
       (if $a.checkpoints.n > 0 then [{code:"checkpoints", n:$a.checkpoints.n, kb:$a.checkpoints.kb, arg:(if $a.checkpoints.final then "final" else "last" end)}] else [] end) +
       (if $a.duplicates.n > 0 then [{code:"duplicates", n:$a.duplicates.n, kb:$a.duplicates.kb, arg:($a.duplicates.of | short)}] else [] end) +
       (if $a.caches.kb > 0 then [{code:"caches", kb:$a.caches.kb, arg:($a.caches.names | join(", "))}] else [] end) +
       (if $a.bench != null then [{code:"bench", kb:$a.bench.kb, arg:$a.bench.doc}] else [] end) +
       (if $a.models.n > 0 then [{code:"keeps-models", n:$a.models.n, kb:$a.models.kb}] else [] end) +
       (if $a.linked.n > 0 then [{code:"linked", n:$a.linked.n, kb:$a.linked.kb}] else [] end) +
       (if $a.level == "yellow" then
          (if $a.mediaKB > 0 then [{code:"media", kb:$a.mediaKB}] else [] end) +
          (if $a.dataKB > 0 then [{code:"data", kb:$a.dataKB}] else [] end) +
          (if $a.otherKB > 0 then [{code:"unmatched", kb:$a.otherKB}] else [] end) +
          (if ($a.goes | length) == 0 then [{code:"nothing"}] else [] end)
        else [] end))}
     end) as $r |
    {path:$path, name:($path | split("/") | last), kb:$a.kb, newest:$a.newest, rating:$r.rating,
     reasons:($r.reasons | map(. + {text:(disk_idle_text)})),
     goes:($r.goes // $a.goes), stays:($r.stays // $a.stays), freesKB:($r.freesKB // $a.freesKB)}' 2>/dev/null
}

# The English line of a reason (the app has its own, in English and German).
DISK_IDLE_JQ_TEXT='def gb: if . < 104858 then (. / 1024 | round | tostring) + " MB" else . / 1048576 * 10 | round / 10 | tostring + " GB" end;
def disk_idle_text: if .code == "marker" then "marker file \(.arg)"
  elif .code == "git-changes" then "git repository \(.arg) has uncommitted changes"
  elif .code == "git-unreadable" then "git repository \(.arg) cannot be read"
  elif .code == "git-stash" then "git repository \(.arg) has a stash"
  elif .code == "git-unpushed" then "git repository \(.arg) has \(.n) commits on no remote"
  elif .code == "referenced" then "named in \(.arg), changed lately"
  elif .code == "unchecked" then "the search for \(.arg) ran out of time"
  elif .code == "models" then "\(.n) trained weights (\(.kb | gb)) with no other copy"
  elif .code == "checkpoints" then "\(.n) intermediate checkpoints (\(.kb | gb)); \(if .arg == "final" then "the final file stays" else "the last step stays" end)"
  elif .code == "duplicates" then "\(.n) weights (\(.kb | gb)) byte-identical elsewhere, e.g. \(.arg)"
  elif .code == "caches" then "caches and build output (\(.kb | gb)): \(.arg)"
  elif .code == "bench" then "result written in \(.arg); its data (\(.kb | gb)) can go, docs and small scripts stay"
  elif .code == "keeps-models" then "\(.n) trained weights (\(.kb | gb)) with no other copy stay"
  elif .code == "linked" then "\(.n) weights (\(.kb | gb)) are hard links to files elsewhere: removing them would free nothing"
  elif .code == "media" then "finished media in out/ (\(.kb | gb)) stays"
  elif .code == "data" then "measurement data (\(.kb | gb))"
  elif .code == "unmatched" then "\(.kb | gb) no rule recognizes"
  elif .code == "nothing" then "nothing recognized to drop"
  else .code end;'

# All folders: "<json line>" each, into a list with totals.
disk_idle_measure() {  # disk_idle_measure <days>
  local days="$1" t u min
  min=$(( ${DEPLOYS_IDLE_MIN_MB:-100} * 1024 ))
  t="$(mktemp -d "$(tmp_base)/deploys.XXXXXXXX")" || return 1
  trap_fn exit_rmrf "$t"
  # Each search can take minutes: say which one runs (stderr, the JSON on stdout stays as it is).
  echo "idle: looking for idle folders" >&2
  disk_idle_scan "$days" > "$t/scan"
  grep "$(printf '^unit\t')" "$t/scan" | cut -f2 | sort -u > "$t/units"
  sed 's#.*/##' "$t/units" | sort -u > "$t/names"
  echo "idle: listing weight files for the duplicate check" >&2
  disk_idle_index > "$t/index"
  echo "idle: searching active projects for the folder names" >&2
  disk_idle_refs "$t/scan" "$t/names" > "$t/refs"
  local i=0 total; total="$(grep -c . "$t/units" || true)"
  # the kept answers of the duplicate check: the newest 5000 (a file changed since has a new key anyway)
  if [ -f "$DISK_DIR/idle-same.tsv" ]; then tail -n 5000 "$DISK_DIR/idle-same.tsv" > "$t/same" && mv -f "$t/same" "$DISK_DIR/idle-same.tsv"; fi
  while IFS= read -r u; do
    [ -n "$u" ] || continue
    i=$(( i + 1 )); echo "idle: rating $i of $total: ${u##*/}" >&2
    disk_idle_rate "$u" "$t/index" "$t/refs"
  done < "$t/units" | jq -sc --argjson time "$(disk_now)" --argjson days "$days" --argjson min "$min" '
    map(select(.kb > 0 and .kb >= $min)) |
    {time:$time, days:$days, minKB:$min,
     greenKB:(map(select(.rating == "green") | .freesKB) | add // 0),
     yellowKB:(map(select(.rating == "yellow") | .freesKB) | add // 0),
     folders:(sort_by(({"green":0, "yellow":1, "red":2}[.rating]), -.freesKB, -.kb))}'
}

disk_idle() {  # disk_idle <days> <refresh 0|1>
  local days="$1" f="$DISK_DIR/idle.json" age=999999 cached=true failed=false
  mkdir -p "$DISK_DIR"
  [ -f "$f" ] && age=$(( $(disk_now) - $(jq -r '.time // 0' "$f" 2>/dev/null || echo 0) ))
  if [ "$2" = 1 ] || [ "$age" -ge 21600 ] || [ "$(jq -r '.days // 0' "$f" 2>/dev/null)" != "$days" ]; then
    echo "$$" > "$DISK_DIR/idle.pid"
    if disk_idle_measure "$days" > "$f.$$" && jq -e .folders "$f.$$" >/dev/null 2>&1; then mv -f "$f.$$" "$f"; age=0; cached=false
    else
      # A failed search keeps the real age of the old list and says so (like disk_large): never shown as fresh.
      rm -f "$f.$$"; failed=true
      [ -f "$f" ] || { rm -f "$DISK_DIR/idle.pid"; die "Could not rate the idle folders."; }
      echo "The search for idle folders failed; this is the previous result." >&2
    fi
    rm -f "$DISK_DIR/idle.pid" "$f.$$"
  fi
  jq -c --argjson a "$age" --argjson c "$cached" --argjson x "$failed" '. + {cached:$c, ageSec:$a, searchFailed:$x}' "$f"
}

disk_idle_print() {
  jq -r --arg home "$HOME" '
    def gb: if . < 104858 then (. / 1024 | round | tostring) + " MB" else . / 1048576 * 10 | round / 10 | tostring + " GB" end;
    def short: if startswith($home + "/") then "~" + .[($home | length):] else . end;
    if (.folders | length) == 0 then "No idle folders under the clean roots (nothing unchanged for \(.days) days)."
    else
      "Idle folders (unchanged for \(.days) days): \(.folders | length). Green plans free \(.greenKB | gb), yellow ones \(.yellowKB | gb) more.",
      (.folders[] | "",
        "  \({"green":"[safe]     ", "yellow":"[your call]", "red":"[keep]     "}[.rating]) \(.path | short)  \(.kb | gb), last change \(.newest | strftime("%Y-%m-%d"))\(if .freesKB > 0 then ", frees " + (.freesKB | gb) else "" end)",
        (.reasons[] | "      - " + .text),
        (if (.goes | length) > 0 then "      goes:  " + ([.goes[:6][] | .path + " (" + (.kb | gb) + ")"] | join(", ")) + (if (.goes | length) > 6 then ", …" else "" end) else empty end),
        (if .rating != "red" and (.stays | length) > 0 then "      stays: " + ([.stays[:6][] | .path] | join(", ")) + (if (.stays | length) > 6 then ", …" else "" end) else empty end)),
      "",
      "Nothing was moved. deploys disk idle apply <folder> --yes moves a green plan to the Trash (yellow: --include-yellow)."
    end,
    (if .searchFailed then "(the search failed; this is the old list from \(.ageSec / 60 | floor) min ago)" elif .cached then "(searched \(.ageSec / 60 | floor) min ago; --refresh searches again)" else empty end)'
}

# Moves one path to the Trash under a name not taken there. Only on the same volume (a move, never a copy).
disk_idle_to_trash() {  # disk_idle_to_trash <path>
  local p="$1" tr n i=1 b
  tr="$(disk_idle_trash)"; mkdir -p "$tr" || return 1
  [ "$(perl -e 'print((lstat shift)[0])' "$p")" = "$(perl -e 'print((stat shift)[0])' "$tr")" ] || { echo "on another volume" >&2; return 1; }
  b="${p##*/}"; n="$b"
  while [ -e "$tr/$n" ] || [ -L "$tr/$n" ]; do i=$(( i + 1 )); n="$b $i"; done
  mv -- "$p" "$tr/$n" || return 1
  disk_trash_note "$p" "$tr/$n"
}

disk_idle_apply() {  # disk_idle_apply <folder> <yes> <yellow> <days>
  local want="$1" yes="$2" yellow="$3" days="$4" t u="" x rated rating goes cachedgoes moved=0 failed=0 kb=0 rel
  want="${want/#\~/$HOME}"; want="${want%/}"
  t="$(mktemp -d "$(tmp_base)/deploys.XXXXXXXX")" || return 1
  trap_fn exit_rmrf "$t"
  disk_idle_scan "$days" > "$t/scan"
  while IFS= read -r x; do
    case "$x" in "$want"|*/"$want") [ -z "$u" ] || die "More than one idle folder is called $1: give its whole path."; u="$x" ;; esac
  done < <(grep "$(printf '^unit\t')" "$t/scan" | cut -f2 | sort -u)
  [ -n "$u" ] || die "Not an idle folder under the clean roots (unchanged for $days days): $1"
  printf '%s\n' "${u##*/}" > "$t/names"
  disk_idle_index > "$t/index"
  disk_idle_refs "$t/scan" "$t/names" > "$t/refs"
  rated="$(disk_idle_rate "$u" "$t/index" "$t/refs")" || die "Could not rate $u."
  rating="$(printf '%s' "$rated" | jq -r .rating)"
  if [ "$rating" = red ]; then
    printf '%s' "$rated" | jq -r '"Refused: \(.path) is to keep.", (.reasons[] | "  - " + .text)' >&2; return 1
  fi
  if [ "$rating" = yellow ] && [ "$yellow" != 1 ]; then
    printf '%s' "$rated" | jq -r '"\(.path) is your call:", (.reasons[] | "  - " + .text), "Add --include-yellow to carry out its plan."' >&2; return 1
  fi
  goes="$(printf '%s' "$rated" | jq -c '[.goes[].path] | sort')"
  cachedgoes="$(jq -c --arg p "$u" '.folders[]? | select(.path == $p) | [.goes[].path] | sort' "$DISK_DIR/idle.json" 2>/dev/null)"
  if [ -n "$cachedgoes" ] && [ "$cachedgoes" != "$goes" ]; then
    die "$u changed since the list was made; its plan is different now. Run deploys disk idle --refresh and look again."
  fi
  # A dev server or a long run may work in a folder nobody has changed for weeks: nothing moves from under it.
  if [ "$yes" = 1 ]; then
    local real cwds procs
    real="$(cd "$u" && pwd -P)" || die "Could not open $u."
    cwds="$(disk_wt_cwds)" || die "The running processes could not be listed (lsof); nothing was moved."
    procs="$(ps -axwwo args= 2>/dev/null)" || true
    procs="$(grep -vF 'disk idle apply' <<<"$procs")" || true   # this run names the folder itself
    if disk_wt_used "$cwds" "$real" || grep -qF -e "$u/" -e "$real/" <<<"$procs"; then die "A process works in $u: nothing was moved."; fi
  fi
  if [ "$yes" != 1 ]; then
    if [ "${json:-0}" = 1 ]; then printf '%s' "$rated" | jq -c '. + {moved:false}'
    else printf '%s' "$rated" | jq -r --arg home "$HOME" 'def gb: if . < 104858 then (. / 1024 | round | tostring) + " MB" else . / 1048576 * 10 | round / 10 | tostring + " GB" end;
      "Plan for \(.path) (\(.rating)): frees \(.freesKB | gb)", (.goes[] | "  goes:  \(.path) (\(.kb | gb))"), (.stays[] | "  stays: \(.path)"), "Nothing was moved; add --yes to move what goes to the Trash."'; fi
    return 0
  fi
  while IFS=$'\t' read -r rel x; do
    [ -n "$rel" ] || continue
    case "/$rel/" in */../*|*/./*|//) failed=$(( failed + 1 )); continue ;; esac
    if [ -e "$u/$rel" ] || [ -L "$u/$rel" ]; then
      if disk_idle_to_trash "$u/$rel" 2>>"$t/err"; then moved=$(( moved + 1 )); kb=$(( kb + x )); else failed=$(( failed + 1 )); fi
    fi
  done < <(printf '%s' "$rated" | jq -r '.goes[] | "\(.path)\t\(.kb)"')
  if [ -f "$DISK_DIR/idle.json" ]; then
    jq -c --arg p "$u" '.folders |= map(select(.path != $p)) | .greenKB = ([.folders[] | select(.rating == "green") | .freesKB] | add // 0) | .yellowKB = ([.folders[] | select(.rating == "yellow") | .freesKB] | add // 0)' "$DISK_DIR/idle.json" | atomic_write "$DISK_DIR/idle.json"
  fi
  journal_add cli disk live "Idle folder ${u##*/}: $(disk_gb "$kb") GB moved to the Trash" 2>/dev/null || true
  if [ "${json:-0}" = 1 ]; then
    jq -nc --arg p "$u" --argjson m "$moved" --argjson f "$failed" --argjson k "$kb" '{moved:true, path:$p, count:$m, failed:$f, movedKB:$k}'
  else
    echo "Moved $moved paths ($(disk_gb "$kb") GB) of $u to the Trash$([ "$failed" = 0 ] || echo ", $failed failed: $(head -n 1 "$t/err")"). The space comes back when the Trash is emptied."
  fi
  [ "$failed" = 0 ]
}

disk_idle_main() {
  local days rf=0 yes=0 yellow=0 folder="" apply=0
  days="$(disk_idle_days)"
  [ "${1:-}" != apply ] || { apply=1; shift; }
  while [ $# -gt 0 ]; do
    case "$1" in
      --days) [[ "${2:-}" =~ ^[0-9]+$ ]] && [ "$2" -ge 1 ] || die_usage "--days needs a number of days (1 or more)"; days="$2"; shift 2 ;;
      --refresh) rf=1; shift ;;
      --yes) yes=1; shift ;;
      --include-yellow) yellow=1; shift ;;
      --json) shift ;;
      -*) die "Usage: deploys disk idle [--days 14] [--refresh] [--json] | disk idle apply <folder> [--yes] [--include-yellow]" ;;
      *) [ "$apply" = 1 ] && [ -z "$folder" ] || die "Usage: deploys disk idle apply <folder> [--yes] [--include-yellow]"; folder="$1"; shift ;;
    esac
  done
  declare -F clean_cfg >/dev/null || die "lib/clean.sh is missing next to deploys."
  if [ "$apply" = 1 ]; then
    [ -n "$folder" ] || die "Usage: deploys disk idle apply <folder> [--yes] [--include-yellow]"
    disk_idle_apply "$folder" "$yes" "$yellow" "$days"; return
  fi
  if [ "${json:-0}" = 1 ]; then disk_idle "$days" "$rf"; else disk_idle "$days" "$rf" | disk_idle_print; fi
}

# The perf agent: a fresh list once a day, at the lowest priority, not while the Mac is red. It never applies a plan.
disk_idle_due() {
  local lvl
  [ -n "$(clean_cfg '.roots[]?' 2>/dev/null)" ] || return 1
  ! disk_pid_runs "$DISK_DIR/idle.pid" || return 1
  lvl="$(jq -r '.level // ""' "${PERF_DIR:-$DISK_DIR/../perf}/status.json" 2>/dev/null)"
  [ "$lvl" != red ] || return 1
  [ $(( $(disk_now) - $(jq -r '.time // 0' "$DISK_DIR/idle.json" 2>/dev/null || echo 0) )) -ge 86400 ]
}
disk_idle_bg() { disk_detach "$DISK_DIR/idle.log" disk idle --refresh; }
