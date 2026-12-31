#!/bin/sh
# M2-1 spike (docs/CONTRACT.md 6.1): what stock macOS gives bootstrap.sh. Runs on a macOS arm64 CI runner, changes nothing outside $TMPDIR
# and one disk image it makes. Prints one "probe NAME: ok|no DETAIL" line per question and never stops early.
#   spike/probe.sh [FIXTURES]   FIXTURES defaults to spike/fixtures (a throwaway Ed25519 test key, a signed catalog, a tampered copy)
# Exit: 0 always (the lines are the result). Not shipped: the spike is deleted once bootstrap.sh exists (M2-5).

fx="${1:-$(dirname "$0")/fixtures}"
work="$(mktemp -d)"
trap 'cleanup' EXIT

# probe NAME RESULT DETAIL: one result line
probe() { printf 'probe %s: %s %s\n' "$1" "$2" "$3"; }

# cleanup: detach the test disk image (if any) and remove the work folder
cleanup() {
	[ -n "${dev:-}" ] && hdiutil detach "$dev" -force >/dev/null 2>&1
	rm -rf "$work"
}

# --- the Mac and its system
probe system ok "$(sw_vers -productVersion) $(uname -m) arm64=$(sysctl -n hw.optional.arm64 2>/dev/null)"
root_internal="$(diskutil info -plist / | plutil -extract Internal raw - 2>/dev/null)"
probe boot-disk-internal ok "Internal=$root_internal"
for tool in openssl shasum curl plutil diskutil hdiutil newfs_msdos caffeinate; do
	if command -v "$tool" >/dev/null 2>&1; then probe "tool-$tool" ok "$(command -v "$tool")"; else probe "tool-$tool" no "missing"; fi
done
probe openssl-version ok "$(openssl version 2>&1)"

# --- Ed25519 with macOS openssl: each variant bootstrap.sh could use
verify() { openssl pkeyutl -verify -pubin -inkey "$fx/test.pub" "$@" -sigfile "$fx/catalog.json.sig" >"$work/v.out" 2>&1; }
if verify -rawin -in "$fx/catalog.json"; then probe ed25519-rawin ok "$(head -1 "$work/v.out")"; else probe ed25519-rawin no "$(head -2 "$work/v.out" | tr '\n' ' ')"; fi
if verify -in "$fx/catalog.json"; then probe ed25519-plain ok "$(head -1 "$work/v.out")"; else probe ed25519-plain no "$(head -2 "$work/v.out" | tr '\n' ' ')"; fi
if openssl pkeyutl -verify -pubin -inkey "$fx/test.pub" -rawin -in "$fx/tampered.json" -sigfile "$fx/catalog.json.sig" >/dev/null 2>&1 \
	|| openssl pkeyutl -verify -pubin -inkey "$fx/test.pub" -in "$fx/tampered.json" -sigfile "$fx/catalog.json.sig" >/dev/null 2>&1; then
	probe ed25519-tampered no "a changed catalog was accepted"
else
	probe ed25519-tampered ok "a changed catalog is refused"
fi
openssl pkey -pubin -in "$fx/test.pub" -noout -text >"$work/k.out" 2>&1 && probe ed25519-key-read ok "$(head -1 "$work/k.out")" || probe ed25519-key-read no "$(head -1 "$work/k.out")"

# --- checksums
sum="$(shasum -a 256 "$fx/catalog.json" | cut -d' ' -f1)"
probe sha256 ok "$sum"

# --- resumed download: cut the pinned engine off at 1 MiB, then resume it and compare
url="https://cdn.asahilinux.org/installer/installer-v0.9.2.tar.gz"
want="484d999e53b4aef27d17c4478e49567e96842f8a6cb35c073a0df5bf0bbe8276"
curl -fsSL --range 0-1048575 -o "$work/engine.tar.gz" "$url" 2>"$work/c.out"
part="$(stat -f %z "$work/engine.tar.gz" 2>/dev/null)"
curl -fsSL -C - -o "$work/engine.tar.gz" "$url" 2>>"$work/c.out"
got="$(shasum -a 256 "$work/engine.tar.gz" | cut -d' ' -f1)"
if [ "$part" = 1048576 ] && [ "$got" = "$want" ]; then probe curl-resume ok "resumed from $part bytes, sha256 matches the pin"; else probe curl-resume no "part=$part sha256=$got $(tr '\n' ' ' <"$work/c.out")"; fi

# --- the engine's own Python runs here, and the bootstrap can read installer_data.json without it
mkdir -p "$work/engine" && tar xzf "$work/engine.tar.gz" -C "$work/engine" 2>/dev/null
py="$work/engine/Frameworks/Python.framework/Versions/3.13/bin/python3.13"
if [ -x "$py" ] && DYLD_FRAMEWORK_PATH="$work/engine/Frameworks" "$py" -c 'import ssl, zipfile, json' 2>"$work/p.out"; then probe engine-python ok "imports ssl, zipfile, json"; else probe engine-python no "$(head -2 "$work/p.out" | tr '\n' ' ')"; fi
printf '{"os_list":[{"name":"BxOS","partitions":[{"name":"EFI","volume_id":"0x2E5B1C47"}]}]}' >"$work/installer_data.json"
vid="$(plutil -extract os_list.0.partitions.0.volume_id raw "$work/installer_data.json" 2>&1)"
[ "$vid" = 0x2E5B1C47 ] && probe plutil-json ok "volume_id=$vid" || probe plutil-json no "$vid"

# --- the ESP by its FAT serial: a GPT disk image with one FAT32 partition made with that serial, then find it with diskutil alone
hdiutil create -size 64m -layout GPTSPUD -fs MS-DOS -volname SPIKE "$work/disk" >/dev/null 2>"$work/h.out" || probe esp-image no "$(head -1 "$work/h.out")"
dev="$(hdiutil attach -nomount "$work/disk.dmg" 2>/dev/null | awk 'NR==1 {print $1}')"
part="$(diskutil list -plist "$dev" | plutil -extract AllDisksAndPartitions.0.Partitions.0.DeviceIdentifier raw - 2>/dev/null)"
if [ -n "$part" ]; then
	newfs_msdos -F 32 -I 0x2E5B1C47 -v BXOSESP "/dev/r$part" >/dev/null 2>"$work/n.out" || probe esp-newfs no "$(head -1 "$work/n.out")"
	diskutil info -plist "$part" >"$work/info.plist"
	probe esp-info ok "$(plutil -convert json -o - "$work/info.plist" | tr ',' '\n' | grep -E '"(VolumeUUID|DiskUUID|VolumeName|FilesystemType|Content)"' | tr '\n' ' ')"
	# the serial as macOS shows it: FAT volumes have no real UUID, so find where 2E5B1C47 appears
	if plutil -convert json -o - "$work/info.plist" | grep -qi '2E5B1C47\|2E5B-1C47'; then probe esp-serial-visible ok "diskutil info shows the serial"; else probe esp-serial-visible no "the serial is not in diskutil info"; fi
	if diskutil mount "$part" >/dev/null 2>&1; then
		mp="$(diskutil info -plist "$part" | plutil -extract MountPoint raw - 2>/dev/null)"
		mkdir -p "$mp/bxos" 2>/dev/null && printf '{"v":1}\n' >"$mp/bxos/answers.json" 2>/dev/null && probe esp-write ok "mounted at $mp, wrote bxos/answers.json" || probe esp-write no "mounted at $mp but could not write"
		# the serial read back from the boot sector (offset 67, 4 bytes, little endian): the fallback when diskutil does not show it
		serial="$(dd if="/dev/r$part" bs=512 count=1 2>/dev/null | od -An -tx1 -j67 -N4 | awk '{print toupper($4 $3 $2 $1)}')"
		diskutil unmount "$part" >/dev/null 2>&1
		[ "$serial" = 2E5B1C47 ] && probe esp-serial-bootsector ok "0x$serial" || probe esp-serial-bootsector no "read 0x$serial"
	else
		probe esp-write no "diskutil mount failed"
	fi
else
	probe esp-image no "no partition found on $dev"
fi
exit 0
