#!/usr/bin/env bash
# Collect OpenWrt Custom firmware, configs, pinned dependencies, and checksums.
set -euo pipefail

: "${GITHUB_WORKSPACE:?}"
: "${GITHUB_ENV:?}"
: "${GITHUB_RUN_ID:?}"
: "${GITHUB_RUN_ATTEMPT:?}"
: "${REPO_BRANCH:?}"
: "${TARGET:?}"
: "${SUBTARGET:?}"
: "${PROFILE:?}"
: "${ROOTFS_PARTSIZE:?}"

BUILD_DIR=${BUILD_DIR:-openwrt}
[[ "$GITHUB_RUN_ID" =~ ^[0-9]+$ && "$GITHUB_RUN_ATTEMPT" =~ ^[0-9]+$ ]] || exit 1
[[ "$TARGET" =~ ^[a-z0-9_-]+$ && "$SUBTARGET" =~ ^[a-z0-9_-]+$ && "$PROFILE" =~ ^[a-zA-Z0-9_-]+$ ]] || exit 1

build_dir=$(cd "$BUILD_DIR" && pwd)
output_dir="$build_dir/bin/targets/$TARGET/$SUBTARGET"
release_dir="$GITHUB_WORKSPACE/release_files"

version=$(printf '%s' "$REPO_BRANCH" | LC_ALL=C tr -cs 'A-Za-z0-9._-' '-' | cut -c1-48)
[[ -n "$version" ]] || { echo "Empty release version" >&2; exit 1; }
upstream_revision=$(git -C "$build_dir" rev-parse HEAD)
version="$version-${upstream_revision:0:12}"
release_tag="OpenWrt-R3S-Custom-$version-$GITHUB_RUN_ID.$GITHUB_RUN_ATTEMPT"

if [[ -d "$release_dir" && -n "$(find "$release_dir" -mindepth 1 -maxdepth 1 -print -quit)" ]]; then
    echo "Release directory is not empty: $release_dir" >&2
    exit 1
fi
mkdir -p "$release_dir"

shopt -s nullglob
images=("$output_dir/"*"$PROFILE"*.img.gz)
manifests=("$output_dir/"*.manifest)
(( ${#images[@]} > 0 )) || { echo "No firmware found for $PROFILE" >&2; exit 1; }
(( ${#manifests[@]} > 0 )) || { echo "No package manifest found for $TARGET/$SUBTARGET" >&2; exit 1; }
[[ -s "$output_dir/config.buildinfo" ]] || { echo "Missing config.buildinfo" >&2; exit 1; }
[[ -f "$build_dir/.config" ]] || { echo "Missing expanded .config" >&2; exit 1; }

for file in "${images[@]}"; do
    cp "$file" "$release_dir/$release_tag-$(basename "$file")"
done
for file in "${manifests[@]}" "$output_dir/"*.buildinfo "$output_dir/profiles.json"; do
    [[ ! -f "$file" ]] || cp "$file" "$release_dir/"
done
cp "$build_dir/.config" "$release_dir/final.config"
[[ ! -f "$build_dir/.config.requested" ]] || cp "$build_dir/.config.requested" "$release_dir/requested.config"
[[ ! -f "$build_dir/feeds.conf.default" ]] || cp "$build_dir/feeds.conf.default" "$release_dir/feeds.conf.default"
[[ ! -f "$build_dir/feeds.conf" ]] || cp "$build_dir/feeds.conf" "$release_dir/feeds.conf"
[[ ! -f "$build_dir/custom-dependencies.tsv" ]] || cp "$build_dir/custom-dependencies.tsv" "$release_dir/"

{
    printf 'release_tag=%s\nroute=OpenWrt-Custom\nrequested_version=%s\n' "$release_tag" "$REPO_BRANCH"
    printf 'upstream_revision=%s\ncustomization_revision=%s\n' "$upstream_revision" "${GITHUB_SHA:-unknown}"
    printf 'target=%s/%s\nprofile=%s\nrootfs_partsize_mib=%s\n' "$TARGET" "$SUBTARGET" "$PROFILE" "$ROOTFS_PARTSIZE"
    printf 'run_url=https://github.com/%s/actions/runs/%s\nrun_attempt=%s\n' "${GITHUB_REPOSITORY:-unknown}" "$GITHUB_RUN_ID" "$GITHUB_RUN_ATTEMPT"
    printf 'built_at_utc=%s\n' "$(date -u +'%Y-%m-%dT%H:%M:%SZ')"
} > "$release_dir/build-info.txt"

{
    printf 'path\tcommit\torigin\n'
    record_revision() {
        local path=$1 label=$2 origin revision
        revision=$(git -C "$path" rev-parse HEAD)
        origin=$(git -C "$path" remote get-url origin 2>/dev/null || true)
        origin=$(printf '%s' "$origin" | sed -E 's#(https?://)[^/@]+@#\1[redacted]@#')
        printf '%s\t%s\t%s\n' "$label" "$revision" "$origin"
    }
    record_revision "$GITHUB_WORKSPACE" customization
    record_revision "$build_dir" upstream
    for directory in "$build_dir/feeds" "$build_dir/package" "$build_dir/pinned-sources"; do
        [[ -d "$directory" ]] || continue
        while IFS= read -r -d '' dotgit; do
            repository=${dotgit%/.git}
            record_revision "$repository" "${repository#"$build_dir/"}"
        done < <(find "$directory" -name .git -prune -print0)
    done
} > "$release_dir/source-revisions.tsv"

(
    cd "$release_dir"
    sha256sum -- * > sha256sums.txt
)
printf 'RELEASE_TAG=%s\nRELEASE_TITLE=%s\n' "$release_tag" "OpenWrt Custom $version ($GITHUB_RUN_ID.$GITHUB_RUN_ATTEMPT)" >> "$GITHUB_ENV"
