#!/usr/bin/env bash
# Imports upstream lists into lists/<id>.txt in one format: one lowercase
# domain per line, sorted and unique, with a short provenance header.
#
# This is the only step that talks to upstream curators. It is run by hand;
# review `git diff --stat lists/` before committing. Elektrine resolvers read
# only this repository, so an upstream outage or format change never reaches
# them, and a list that fails or shrinks sharply keeps its previous copy.
#
# Usage: ./import.sh [id ...]   (no ids: every list in sources.tsv)
set -uo pipefail
cd "$(dirname "$0")"

# A list that drops below this share of its current size is suspect (a
# truncated download, an error page, a format change) and is not replaced.
min_ratio_percent="${MIN_RATIO_PERCENT:-50}"
want=" $* "
status=0

normalize() {
  # Accepts hosts lines, Adblock "||domain^", "*.domain", and plain domains.
  tr -d '\r' |
    sed -E 's/[#!].*$//' |
    awk '{
      d = ($1 ~ /^(0\.0\.0\.0|127\.0\.0\.1|::1?)$/) ? $2 : $1
      sub(/^\|\|/, "", d); sub(/\^.*$/, "", d); sub(/^\*\./, "", d); sub(/^\./, "", d)
      d = tolower(d)
      # Same rule as the resolver (Elektrine.DNS.Filtering.Policy): RFC 1123
      # labels, at least two, at most 253 characters, and not an IPv4 address.
      if (length(d) > 253 || d ~ /^[0-9.]+$/ || d == "localhost.localdomain") next
      n = split(d, labels, ".")
      if (n < 2) next
      for (i = 1; i <= n; i++) if (labels[i] !~ /^[a-z0-9]([a-z0-9-]*[a-z0-9])?$/ || length(labels[i]) > 63) next
      print d
    }' |
    LC_ALL=C sort -u
}

while IFS=$'\t' read -r id url license attribution; do
  [[ -z "$id" || "$id" == \#* ]] && continue
  [[ "$want" != "  " && "$want" != *" $id "* ]] && continue

  dest="lists/$id.txt"
  tmp="$(mktemp)"
  if ! curl --fail --silent --show-error --location --proto '=https' --max-time 120 "$url" | normalize >"$tmp.body"; then
    echo "FAIL $id: download failed, keeping current copy" >&2
    rm -f "$tmp" "$tmp.body"; status=1; continue
  fi

  new=$(wc -l <"$tmp.body" | tr -d ' ')
  old=$(grep -vc '^#' "$dest" 2>/dev/null || echo 0)
  if [[ "$new" -eq 0 ]] || { [[ "$old" -gt 0 ]] && (( new * 100 < old * min_ratio_percent )); }; then
    echo "SKIP $id: $new domains vs $old now, keeping current copy" >&2
    rm -f "$tmp" "$tmp.body"; status=1; continue
  fi

  {
    echo "# $attribution"
    echo "# Source: $url"
    echo "# License: $license"
    echo "# Domains: $new"
    cat "$tmp.body"
  } >"$tmp"
  mv "$tmp" "$dest"; rm -f "$tmp.body"
  echo "ok   $id: $old -> $new"
done <sources.tsv

exit "$status"
