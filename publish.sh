#!/usr/bin/env bash
# Build, and only when told to, publish the WoW Reimagined client update.
#
#   ./publish.sh "notes"            build into dist/ and stop (nothing leaves this machine)
#   ./publish.sh --publish "notes"  build, then put it on GitHub for players
#
# Contents of a release:
#   patch-4.MPQ             the same file the current realm's players have
#   patch-5.MPQ             the new realm's own changes, once ../client-patch/patch-5.MPQ exists
#   addons.zip              the shared addons as last published for the current realm,
#                           plus this realm's own addons from ../addons
#   reimagined-patcher.ps1  the patcher, so it can update itself
#
# The current realm's patcher folder is only ever read.
# Commits version.txt only. Other changed files need their own commit.
set -euo pipefail

REPO="Zepheer/wow-reimagined-patch"
SHARED_ADDONS=(DungeonObjective ConversionTherapy FishingLog ReagentBankUI AIO_Client MythicPlusMedia)
OWN_ADDONS=(Talented ReimaginedResources)

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$HERE"
MAIN="$HERE/../../wow-patcher"
PATCH4="$HERE/../../WoW Client Patch/patch-4.MPQ"
PATCH5="$HERE/../client-patch/patch-5.MPQ"
DIST="$HERE/dist"

die() { echo "ERROR: $*" >&2; exit 1; }
sha() { sha256sum "$1" | cut -d' ' -f1; }
main_key() { sed -n "s/^$1=//p" "$MAIN/version.txt" | head -1; }

PUBLISH=0
if [[ "${1:-}" == "--publish" ]]; then PUBLISH=1; shift; fi
NOTES="${1:-}"
[[ "$NOTES" != *$'\n'* ]] || die "the notes must be one line"

[[ -f "$PATCH4" ]] || die "no patch at $PATCH4"
[[ "$(sha "$PATCH4")" == "$(main_key sha256)" ]] ||
    die "patch-4.MPQ differs from the one the current realm's players have. Publish it there first."
[[ "$(sha "$MAIN/addons.zip")" == "$(main_key addons_sha256)" ]] ||
    die "wow-patcher/addons.zip differs from the current realm's published one."

rm -rf "$DIST"
mkdir "$DIST"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT

cp "$PATCH4" "$DIST/patch-4.MPQ"
PATCHES="patch-4.MPQ"
if [[ -f "$PATCH5" ]]; then
    cp "$PATCH5" "$DIST/patch-5.MPQ"
    PATCHES+=",patch-5.MPQ"
fi
cp reimagined-patcher.ps1 "$DIST/"

for a in "${SHARED_ADDONS[@]}"; do
    unzip -qq "$MAIN/addons.zip" "$a/*" -d "$STAGE"
done
for a in "${OWN_ADDONS[@]}"; do
    [[ ! -e "$STAGE/$a" ]] || die "addon '$a' is in both lists"
    cp -r "$HERE/../addons/$a" "$STAGE/$a"
done
for a in "${SHARED_ADDONS[@]}" "${OWN_ADDONS[@]}"; do
    [[ -f "$STAGE/$a/$a.toc" ]] || die "addon '$a' has no $a.toc"
done

# Same content must give the same zip: fixed permissions, times and file order.
find "$STAGE" -type d -exec chmod 755 {} +
find "$STAGE" -type f -exec chmod 644 {} +
find "$STAGE" -exec env TZ=UTC touch -t 200001010000 {} +
( cd "$STAGE" && find . -type f | LC_ALL=C sort | TZ=UTC zip -q -X -@ "$DIST/addons.zip" )
unzip -tqq "$DIST/addons.zip"

contents() {
    echo "patches=$PATCHES"
    for p in ${PATCHES//,/ }; do echo "sha256_$p=$(sha "$DIST/$p")"; done
    echo "addons_sha256=$(sha "$DIST/addons.zip")"
    echo "addons_list=$(IFS=,; echo "${SHARED_ADDONS[*]},${OWN_ADDONS[*]}")"
    echo "patcher_sha256=$(sha "$DIST/reimagined-patcher.ps1")"
}
NEW_CONTENTS=$(contents)

# Compared with the last committed manifest, not the working copy, so a run that
# died halfway is not mistaken for a finished one.
IS_REPO=0
[[ "$(git rev-parse --show-toplevel 2>/dev/null || true)" == "$HERE" ]] && IS_REPO=1
OLD_MANIFEST=""
if [[ $IS_REPO == 1 ]]; then OLD_MANIFEST=$(git show HEAD:version.txt 2>/dev/null || true); fi
OLD=$(sed -n 's/^version=//p' <<<"$OLD_MANIFEST" | head -1)
NEW=$(( ${OLD:-0} + 1 ))
if [[ "$(grep -vE '^(#|version=|notes=)' <<<"$OLD_MANIFEST" || true)" == "$NEW_CONTENTS" ]]; then
    echo "Nothing changed since version $OLD."
    exit 0
fi

{
    echo "# Read by ReimaginedPatcher.bat. One key=value per line."
    echo "version=$NEW"
    echo "$NEW_CONTENTS"
    echo "notes=$NOTES"
} > "$DIST/version.txt"

cat "$DIST/version.txt"
echo
ls -l "$DIST"

if [[ $PUBLISH == 0 ]]; then
    echo
    echo "Built only. Nothing was published."
    exit 0
fi

[[ -n "$NOTES" ]] || die "publishing needs a notes line; players see it"
[[ $IS_REPO == 1 ]] || die "this folder is not its own git repository yet"
[[ "$(git remote get-url origin)" == "https://github.com/$REPO.git" ]] || die "origin is not $REPO"
[[ "$(git branch --show-current)" == "main" ]] || die "not on branch main"
git config user.email >/dev/null || die "no git identity set"
git diff --quiet HEAD -- reimagined-patcher.ps1 ReimaginedPatcher.bat README.md ||
    die "commit the changed patcher files first"

# Files first, manifest last: players only hear of a version once it is complete.
ASSETS=("$DIST/addons.zip" "$DIST/reimagined-patcher.ps1")
for p in ${PATCHES//,/ }; do ASSETS+=("$DIST/$p"); done
if gh release view "v$NEW" -R "$REPO" >/dev/null 2>&1; then
    gh release upload "v$NEW" "${ASSETS[@]}" --clobber -R "$REPO"
else
    gh release create "v$NEW" "${ASSETS[@]}" -R "$REPO" --target main --title "WoW Reimagined client v$NEW" --notes "$NOTES"
fi
cp "$DIST/version.txt" version.txt
git add version.txt
git commit -q -m "Client v$NEW" -- version.txt
git push -q origin main
echo "Published v$NEW."
