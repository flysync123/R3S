#!/usr/bin/env bash
# Collect ImageBuilder firmware outputs, official buildinfo, and checksums.
set -euo pipefail

: "${GITHUB_WORKSPACE:?}"
: "${GITHUB_ENV:?}"
: "${GITHUB_RUN_ID:?}"
: "${GITHUB_RUN_ATTEMPT:?}"
: "${VERSION:?}"
: "${TARGET:?}"
: "${SUBTARGET:?}"
: "${PROFILE:?}"
: "${ROOTFS_PARTSIZE:?}"
: "${IB_URL:?}"
: "${PACKAGES:?}"

BUILD_DIR=${BUILD_DIR:-ib}
[[ "$GITHUB_RUN_ID" =~ ^[0-9]+$ && "$GITHUB_RUN_ATTEMPT" =~ ^[0-9]+$ ]] || exit 1
[[ "$TARGET" =~ ^[a-z0-9_-]+$ && "$SUBTARGET" =~ ^[a-z0-9_-]+$ && "$PROFILE" =~ ^[a-zA-Z0-9_-]+$ ]] || exit 1

build_dir=$(cd "$BUILD_DIR" && pwd)
output_dir="$build_dir/bin/targets/$TARGET/$SUBTARGET"
metadata_dir="$GITHUB_WORKSPACE/imagebuilder-buildinfo"
release_dir="$GITHUB_WORKSPACE/release_files"

version=$(printf '%s' "$VERSION" | LC_ALL=C tr -cs 'A-Za-z0-9._-' '-' | cut -c1-48)
[[ -n "$version" ]] || { echo "Empty release version" >&2; exit 1; }
release_tag="ImmortalWrt-R3S-ImageBuilder-$version-$GITHUB_RUN_ID.$GITHUB_RUN_ATTEMPT"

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
[[ -s "$metadata_dir/config.buildinfo" ]] || { echo "Missing config.buildinfo" >&2; exit 1; }
[[ -f "$build_dir/.config" ]] || { echo "Missing ImageBuilder .config" >&2; exit 1; }

for file in "${images[@]}"; do
    cp "$file" "$release_dir/$release_tag-$(basename "$file")"
done
for file in "${manifests[@]}" "$metadata_dir/"*.buildinfo "$output_dir/profiles.json"; do
    [[ ! -f "$file" ]] || cp "$file" "$release_dir/"
done
cp "$build_dir/.config" "$release_dir/imagebuilder.config"
cp "$GITHUB_WORKSPACE/imagebuilder.sha256" "$release_dir/"
cp "$metadata_dir/sha256sums" "$release_dir/imagebuilder-buildinfo.sha256"

customization_rev=$(git -C "$GITHUB_WORKSPACE" rev-parse HEAD)
customization_origin=$(git -C "$GITHUB_WORKSPACE" remote get-url origin 2>/dev/null || true)
customization_origin=$(printf '%s' "$customization_origin" | sed -E 's#(https?://)[^/@]+@#\1[redacted]@#')

{
    printf 'release_tag=%s\nroute=ImmortalWrt-ImageBuilder\nrequested_version=%s\n' "$release_tag" "$VERSION"
    printf 'upstream_revision=prebuilt\ncustomization_revision=%s\n' "${GITHUB_SHA:-$customization_rev}"
    printf 'target=%s/%s\nprofile=%s\nrootfs_partsize_mib=%s\n' "$TARGET" "$SUBTARGET" "$PROFILE" "$ROOTFS_PARTSIZE"
    printf 'run_url=https://github.com/%s/actions/runs/%s\nrun_attempt=%s\n' "${GITHUB_REPOSITORY:-unknown}" "$GITHUB_RUN_ID" "$GITHUB_RUN_ATTEMPT"
    printf 'built_at_utc=%s\n' "$(date -u +'%Y-%m-%dT%H:%M:%SZ')"
    printf 'imagebuilder_url=%s\npackages=%s\n' "$IB_URL" "$PACKAGES"
    printf 'buildinfo_origin=official ImageBuilder baseline; actual packages are recorded in the manifest\n'
} > "$release_dir/build-info.txt"

printf 'path\tcommit\torigin\ncustomization\t%s\t%s\n' "$customization_rev" "$customization_origin" > "$release_dir/source-revisions.tsv"

(
    cd "$release_dir"
    sha256sum -- * > sha256sums.txt
)
printf 'RELEASE_TAG=%s\nRELEASE_TITLE=%s\n' "$release_tag" "ImmortalWrt ImageBuilder $version ($GITHUB_RUN_ID.$GITHUB_RUN_ATTEMPT)" >> "$GITHUB_ENV"
