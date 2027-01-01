#!/usr/bin/env bash
# Runs the real patcher against a pretend download site and a pretend client.
# usage: PWSH=/path/to/pwsh ./test_patcher.sh [patcher.ps1]   (run ./publish.sh first, to fill dist/)
P="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PWSH="${PWSH:-pwsh}"; SRC="${1:-$P/reimagined-patcher.ps1}"; PORT=18977
W=$(mktemp -d); SRV=""; trap 'kill $SRV 2>/dev/null; rm -rf "$W"' EXIT
mkdir -p "$W/site/rel/v1"
export POWERSHELL_TELEMETRY_OPTOUT=1
F=0; ok(){ if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; F=1; fi; }
sed -e "s#https://raw.githubusercontent.com/Zepheer/wow-reimagined-patch/main#http://127.0.0.1:$PORT#" \
    -e "s#https://github.com/Zepheer/wow-reimagined-patch/releases/download#http://127.0.0.1:$PORT/rel#" "$SRC" > "$W/p.ps1"
grep -q github.com "$W/p.ps1" && { echo "could not point the patcher at the pretend site"; exit 1; }
h(){ sha256sum "$1" | cut -d' ' -f1; }
V="$W/site/version.txt"; R="$W/site/rel/v1"; G=$(h "$P/dist/patch-4.MPQ")
cp "$P"/dist/{patch-4.MPQ,patch-5.MPQ,addons.zip} "$R/"; cp "$W/p.ps1" "$R/reimagined-patcher.ps1"
sed -e "s/^patcher_sha256=.*/patcher_sha256=$(h "$W/p.ps1")/" -e 's/^version=.*/version=1/' "$P/dist/version.txt" > "$V"
python3 -m http.server $PORT --bind 127.0.0.1 -d "$W/site" >/dev/null 2>&1 & SRV=$!; sleep 1
new(){ C="$W/$1"; A="$C/Interface/AddOns"; mkdir -p "$C/Data" "$C/Cache/WDB" "$A"/{BotPanel,DungeonClear,Talented,MyOwn}
 echo x > "$C/WoWPatcher.bat"; echo x > "$C/patcher.ps1"; echo old > "$A/Talented/stale.lua"; echo m > "$A/.patcher-addons.sha"
 echo old > "$C/Data/patch-4.MPQ"; cp "$W/p.ps1" "$C/reimagined-patcher.ps1"; }
run(){ "$PWSH" -NoProfile -File "$C/reimagined-patcher.ps1" > "$W/out" 2>&1; RC=$?; sed 's/^/     | /' "$W/out" | grep -v '| *$'; }
all(){ (cd "$C"; find . -type f | sort | xargs -d'\n' sha256sum; find . -type d | sort) | sha256sum; }

echo "-- wrong folder"; new "WoW"; B4=$(all); run
ok "refuses" '[ $RC = 1 ]'; ok "nothing touched" '[ "$B4" = "$(all)" ]'
echo "-- first run"; new "WoW Reimagined"; run
ok "exit 10" '[ $RC = 10 ]'; ok "patch in place" '[ $(h "$C/Data/patch-4.MPQ") = $G ]'; ok "real patch-5 in place" 'cmp -s "$C/Data/patch-5.MPQ" "$P/dist/patch-5.MPQ"'; ok "bars in place" '[ -f "$A/ReimaginedResources/Core.lua" ]'; ok "cache cleared" '[ ! -e "$C/Cache/WDB" ]'
ok "old patcher gone" '[ ! -e "$C/WoWPatcher.bat" ] && [ ! -e "$C/patcher.ps1" ] && [ ! -e "$A/.patcher-addons.sha" ]'
ok "bot addons gone" '[ ! -e "$A/BotPanel" ] && [ ! -e "$A/DungeonClear" ]'
ok "new Talented, stale file gone" '[ -f "$A/Talented/Reimagined.lua" ] && [ ! -e "$A/Talented/stale.lua" ]'
ok "player's own addon kept" '[ -d "$A/MyOwn" ]'
echo "-- second run"; mkdir -p "$C/Cache/WDB"; run
ok "exit 0" '[ $RC = 0 ]'; ok "cache left alone" '[ -d "$C/Cache/WDB" ]'
echo "-- updates itself, in a path with a space"; printf '\n# older copy\n' >> "$C/reimagined-patcher.ps1"; run
ok "exit 10" '[ $RC = 10 ]'; ok "replaced" 'cmp -s "$C/reimagined-patcher.ps1" "$W/p.ps1"'
ok "new one ran" 'grep -q "patch-4.MPQ is up to date" "$W/out"'
echo "-- damaged patch download"; echo old > "$C/Data/patch-4.MPQ"; echo bad > "$R/patch-4.MPQ"; run
ok "exit 3, old kept" '[ $RC = 3 ] && [ "$(cat "$C/Data/patch-4.MPQ")" = old ]'
ok "no leftovers" '[ $(ls "$C/Data" | wc -l) = 2 ]'; cp "$P/dist/patch-4.MPQ" "$R/"
echo "-- damaged addon download"; rm -f "$A/.reimagined-addons.sha"; echo bad > "$R/addons.zip"; run
ok "patch updated, addons kept, no error" '[ $RC = 10 ] && [ -f "$A/Talented/Reimagined.lua" ] && [ ! -e "$A/.reimagined-addons.sha" ]'
cp "$P/dist/addons.zip" "$R/"
echo "-- patch-5 changed"; run; echo five > "$R/patch-5.MPQ"
sed -i 's/^patches=.*/patches=patch-4.MPQ,patch-5.MPQ/; /^sha256_patch-5/d' "$V"; echo "sha256_patch-5.MPQ=$(h "$R/patch-5.MPQ")" >> "$V"; run
ok "patch-5 delivered" '[ $RC = 10 ] && [ "$(cat "$C/Data/patch-5.MPQ" 2>/dev/null)" = five ]'
echo "-- bad file name in the list"; sed -i 's#^patches=.*#patches=../evil.MPQ#' "$V"; run
ok "refused" '[ $RC = 1 ]'
echo "-- site down"; kill $SRV; wait $SRV 2>/dev/null; run
ok "game still starts" '[ $RC = 0 ]'
if [ $F = 0 ]; then echo "ALL PASS"; else echo "SOME FAILED"; exit 1; fi
