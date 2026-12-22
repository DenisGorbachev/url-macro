#!/usr/bin/env bash
#MISE wait_for=["fix:name", "fix:cargo"]

set -euo pipefail

check=false
if [[ ${1:-} == --check ]]; then
  check=true
  shift
fi
if [[ $# -ne 0 ]]; then
  echo "usage: $0 [--check]" >&2
  exit 1
fi

project_root=${MISE_PROJECT_ROOT:-$(pwd)}
manifest_path="$project_root/Cargo.toml"
locked=$(taplo get --file-path "$project_root/Cargo.lock" --output-format json | jq --raw-output '.package[]? | select(.source == "registry+https://github.com/rust-lang/crates.io-index") | "\(.name)@\(.version)"' | sort -u)
allowed=$(taplo get --file-path "$manifest_path" --output-format json | jq --raw-output '.workspace.metadata.yanked.allow[]?' | sort -u)
yanked=

if [[ -n $locked ]]; then
  index_dir=$(mktemp -d)
  trap 'rm -rf -- "$index_dir"' EXIT
  # Query the remote index because Cargo's local index cache may predate the yank.
  jq --raw-input --raw-output --slurp --arg dir "$index_dir" '
    split("\n") | map(select(. != "") | split("@")[0] | ascii_downcase) | unique[]
    | (if length < 3 then "\(length)" elif length == 3 then "3/\(.[0:1])" else "\(.[0:2])/\(.[2:4])" end) as $prefix
    | "url = \"https://index.crates.io/\($prefix)/\(.)\"\noutput = \"\($dir)/\(.)\""
  ' <<<"$locked" | curl --config - --parallel --compressed --fail --silent --show-error --retry 3
  yanked=$(jq --raw-output 'select(.yanked) | "\(.name)@\(.vers)"' "$index_dir"/* | sort -u | comm -12 - <(echo "$locked") | comm -23 - <(echo "$allowed"))
fi

if [[ -z $yanked ]]; then
  exit 0
fi
if [[ $check == true ]]; then
  echo "Cargo.lock contains yanked packages; run \`mise run fix:deps\` or list them in workspace.metadata.yanked.allow in Cargo.toml:" >&2
  echo "$yanked" >&2
  exit 1
fi
xargs cargo update --manifest-path "$manifest_path" <<<"$yanked"
