#!/bin/sh
# Steam and the other gaming apps from Flathub on a system of kits (decision 186): a kit carries the Flathub apps its
# package depends on (build/kits/ribbon-kits.sh, share/ribbon/flathub/PACKAGE.list), boot.sh has pending queue each
# one once (pending wants), and Game Mode starts Flathub's Steam when there is no other.
set -u
cd "$(dirname "$0")/../.." || exit 1
fail=0
ok() { echo "  ok   $*"; }
bad() { echo "  FAIL $*"; fail=1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
LIB=srcpkgs/ribbon-tools/files/lib

# ---- pending wants ------------------------------------------------------------------------------------------------
mkdir -p "$T/w" "$T/bin"
printf 'com.valvesoftware.Steam\norg.freedesktop.Platform.VulkanLayer.MangoHud\n' > "$T/w/ribbon-gaming.list"
# flatpak: MangoHud is installed already, nothing else is
cat > "$T/bin/flatpak" <<'EOF'
#!/bin/sh
[ "$1 $2" = "info --system" ] && [ "$3" = org.freedesktop.Platform.VulkanLayer.MangoHud ] && exit 0
exit 1
EOF
chmod +x "$T/bin/flatpak"
wants() {
	PATH="$T/bin:$PATH" RIBBON_LIB=$LIB RIBBON_FLATHUB_WANTS=$T/w RIBBON_FLATHUB_OFFERED=$T/var/offered \
		RIBBON_PENDING_DIR=$T/var/pending RIBBON_BOOTD=$T/boot.d bash srcpkgs/ribbon-tools/files/bin/pending wants
}
wants
[ "$(cat "$T/var/pending/flatpak" 2>/dev/null)" = com.valvesoftware.Steam ] && ok "a wanted app that is not installed is queued" ||
	bad "queue: $(cat "$T/var/pending/flatpak" 2>/dev/null)"
[ -L "$T/boot.d/ribbon-pending" ] && ok "  and the pending service is enabled to install it" || bad "the pending service is not enabled"
grep -qx org.freedesktop.Platform.VulkanLayer.MangoHud "$T/var/offered" 2>/dev/null && ! grep -q MangoHud "$T/var/pending/flatpak" &&
	ok "an installed one is not queued, and counts as offered" || bad "MangoHud: offered $(cat "$T/var/offered" 2>/dev/null)"
wants
[ "$(wc -l < "$T/var/pending/flatpak")" = 1 ] && ok "the next boot queues nothing again" || bad "queued twice: $(cat "$T/var/pending/flatpak")"
rm -f "$T/var/pending/flatpak"   # installed, then removed by the person
wants
[ ! -e "$T/var/pending/flatpak" ] && ok "an app the person removed is not brought back" || bad "re-queued: $(cat "$T/var/pending/flatpak")"
printf 'com.example.New\n' >> "$T/w/ribbon-gaming.list"
wants
[ "$(cat "$T/var/pending/flatpak" 2>/dev/null)" = com.example.New ] && ok "an app a new kit version wants is queued" ||
	bad "new app: $(cat "$T/var/pending/flatpak" 2>/dev/null)"
grep -q '/usr/lib/ribbon/pending wants' srcpkgs/ribbon-dinit/files/boot.sh && ok "boot.sh runs pending wants" || bad "boot.sh does not run pending wants"
grep -q 'share/ribbon/flathub/$p.list' build/kits/ribbon-kits.sh && ok "ribbon-kits.sh puts the list in the kit" || bad "ribbon-kits.sh writes no list"

# ---- Game Mode's Steam --------------------------------------------------------------------------------------------
S=srcpkgs/ribbon-gaming/files/ribbon-gamemode-session
mkdir -p "$T/gm" "$T/home"
printf '#!/bin/sh\necho "$@"\n' > "$T/gm/gamescope"
printf '#!/bin/sh\n[ "$1 $2" = "info com.valvesoftware.Steam" ]\n' > "$T/gm/flatpak"
chmod +x "$T/gm/gamescope" "$T/gm/flatpak"
# a PATH with the tools the script uses and no steam
mkdir -p "$T/sys"; for c in sh cat; do ln -s "$(command -v $c)" "$T/sys/$c"; done
out=$(HOME=$T/home PATH="$T/gm:$T/sys" sh "$S" 2>&1)
case $out in *"-- flatpak run com.valvesoftware.Steam -gamepadui -steamos3 -steampal") ok "no steam: Flathub's Steam runs in gamescope" ;;
	*) bad "no steam: $out" ;; esac
printf '#!/bin/sh\n' > "$T/gm/steam"; chmod +x "$T/gm/steam"
out=$(HOME=$T/home PATH="$T/gm:$T/sys" sh "$S" 2>&1)
case $out in *"-- steam -gamepadui -steamos3 -steampal") ok "a steam on PATH is the one" ;; *) bad "steam: $out" ;; esac
rm -f "$T/gm/steam" "$T/gm/flatpak"
HOME=$T/home PATH="$T/gm:$T/sys" sh "$S" >/dev/null 2>&1 && bad "no Steam at all, and the session went on" || ok "no Steam at all: the session ends with a reason"
exit $fail
