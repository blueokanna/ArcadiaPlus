#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 3 || $# -gt 4 ]]; then
  echo 'Usage: release_tag.sh verify <tag> <commit> | pin <tag> <commit> <default-branch>' >&2
  exit 2
fi
mode="$1"
tag="$2"
commit="$3"
branch="${4:-}"
if [[ ! "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+(\+[0-9]+)?$ || ! "$commit" =~ ^[0-9a-f]{40}$ ]] ||
  [[ "$mode" == verify && $# -ne 3 ]] ||
  [[ "$mode" == pin && -z "$branch" ]] ||
  [[ "$mode" != verify && "$mode" != pin ]]; then
  echo 'Expected a stable release tag and a full commit SHA' >&2
  exit 2
fi

ref="refs/tags/$tag"
remote_tag_commit() {
  local refs
  refs="$(git ls-remote --exit-code origin "$ref" "$ref^{}")" || return "$?"
  # Prefer the peeled commit when the remote tag is annotated.
  awk -v ref="$ref" '$2 == ref { tag = $1 } $2 == ref "^{}" { peeled = $1 }
    END { print (peeled != "" ? peeled : tag) }' <<< "$refs"
}

if actual="$(remote_tag_commit)"; then
  :
elif [[ $? -ne 2 ]]; then
  echo "Could not check remote release tag '$tag'" >&2
  exit 1
elif [[ "$mode" == verify ]]; then
  echo "Remote release tag '$tag' is missing" >&2
  exit 1
else
  head="$(git ls-remote --exit-code origin "refs/heads/$branch" | cut -f1)" || {
    echo "Could not read the head of the default branch '$branch'" >&2
    exit 1
  }
  if [[ "$head" != "$commit" ]]; then
    echo "The default branch moved since dispatch. Start a new release from '$branch' for its current commit." >&2
    exit 1
  fi
  # Push the exact SHA. Never force an existing release tag to move.
  if ! git push origin "$commit:$ref"; then
    echo "Could not create release tag '$tag'. Checking whether it was created concurrently." >&2
  fi
  actual="$(remote_tag_commit)" || {
    echo "Release tag '$tag' is unavailable. Check repository tag rules and the job's contents: write permission." >&2
    exit 1
  }
fi

if [[ "$actual" != "$commit" ]]; then
  echo "Release tag '$tag' already points to a different commit ($actual), expected $commit" >&2
  exit 1
fi
printf 'Verified remote release tag %s at %s\n' "$tag" "$commit"
