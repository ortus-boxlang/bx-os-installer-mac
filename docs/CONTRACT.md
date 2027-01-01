# BxOS on Apple Silicon Macs: the contract

Status: reviewed 2026-12-31 (section 10 holds the decisions). Nothing here is built. Each section ends with what is decided, what to prove in a spike, and the open questions for the owner.

## 1. What we are building

BxOS installs next to macOS on an Apple Silicon Mac, from macOS, with no USB stick. It rests on two upstream projects and adds our own pieces on top.

| Piece | Who makes it | License |
|---|---|---|
| The macOS side of the install: shrink APFS, the stub volume, Apple firmware, m1n1 stage 1, the Recovery step | Asahi Linux `asahi-installer`, pinned to a release tag (today v0.9.2) | MIT |
| The Linux boot stack and Apple drivers: `linux-asahi`, `m1n1`, `uboot-asahi`, Mesa, firmware tools | Asahi Linux packages through the Asahi Alarm repository | various open source |
| The BxOS disk image for Macs, first boot, encryption, recovery key, team policy, compliance | bx-os (this work) | ours |
| The terminal installer (`curl -fsSL https://bxos.ai/mac \| sh`) | bx-os-installer-mac (this repo) | ours |
| The Mac app "BxOS Installer" and its command line `bxos-mac` | bx-os-installer-mac (this repo) | ours |

Omarchy's installer (MIT) was studied for ideas only. We write our own code.

## 2. The flow a person sees

1. **Check.** Is this an Apple Silicon Mac BxOS supports (section 9), a macOS version Asahi's engine accepts (confirm in the spike), booted from the internal disk, enough free space, on power?
2. **Plan.** A disk bar: macOS, free, BxOS. Default 128 GB for BxOS, at least 40 GB; macOS keeps at least 40 GB. The download starts while the person decides.
3. **Approve.** Install unlocks only when the download is verified and the person ticks "I have a current backup". Then the macOS admin password.
4. **Install from macOS.** Asahi's engine shrinks APFS, makes the stub and the BxOS partitions, writes the BxOS image. Then our step: write the answers (section 6) onto the new boot partition.
5. **Recovery (Apple's rule, cannot be skipped).** Shut down, hold the power button, choose BxOS, type the macOS password. Asahi's step sets the boot policy for the BxOS volume only; macOS keeps Full Security.
6. **First boot of BxOS.** Set the account password and the disk passphrase. The disk is encrypted in place, the recovery key is shown as text and a QR code, and the person stores it (section 7). Then Setup runs, the team policy applies, and the compliance report is made.

## 3. Where each part lives

| Repo | Adds |
|---|---|
| bx-os | factory `EDITION=mac` (section 4, bx-os COMMAND-CONTRACT 13.98), Mac first boot (section 7), `security disk encrypt` made real, `security disk recovery-key`, docs, CI image build |
| bx-os-installer-mac | `bootstrap.sh` (the one-liner) and `install.bxs`, the pinned engine and its lock file, `bxos-mac` (command line), the app, the `.pkg` for MDM, signing and notarization, release |

## 4. The disk image (bx-os, factory `TARGET=image EDITION=mac`)

- **Base:** Arch Linux ARM plus the Asahi Alarm repository. Repository order in `pacman.conf`: `[asahi-alarm]` before `[core]` (Asahi Alarm's own order, so its kernel and boot packages win), then the Arch Linux ARM repositories, then `[bxos]` last, as on every BxOS. Asahi Alarm's key is pinned by fingerprint (bx-os COMMAND-CONTRACT 13.98). Kernel `linux-asahi`, boot chain m1n1 stage 2, then U-Boot, then **Limine** (as on every other BxOS). Asahi Alarm's own image uses GRUB; BxOS drops it.
- **Packages:** from Asahi Alarm `linux-asahi`, `m1n1`, `uboot-asahi`, `asahi-fwextract`, `speakersafetyd`, `asahi-audio`, `alsa-ucm-conf-asahi`, `asahi-alarm-keyring`, `asahi-meta` (it does not pull GRUB). From Arch Linux ARM `mesa`, `vulkan-asahi`, `limine`, `cryptsetup`, `btrfs-progs`, `snapper`. Exact versions are pinned per release in `PACKAGES`.
- **Limine on U-Boot:** Limine reads only FAT, so the kernels and initramfs live on the ESP. U-Boot keeps no EFI variables, so Limine sits only at the removable path `EFI/BOOT/BOOTAA64.EFI`, with no boot entries. A pacman hook copies `BOOTAA64.EFI` from the `limine` package to the ESP on every update. `limine.conf` sets no `dtb_path`: U-Boot hands Limine the device tree. `update-m1n1` still rebuilds `m1n1/boot.bin` (m1n1, the kernel's device trees, U-Boot) after kernel updates. The initramfs keeps the `asahi` mkinitcpio hook.
- **Layout:** ESP (FAT32, 4 GiB, our kernels, initramfs and snapshot entries, mounted at `/boot`, not `/boot/efi` as Asahi Alarm does), root btrfs with `@ @home @log @pkg @snapshots`, grown to the chosen size at first boot. Same layout as the Try image and the ISO installer.
- **Shipped plain.** Encryption happens at first boot (section 7), because a prebuilt image cannot hold a per-Mac key.
- **The package for Asahi's engine:** a zip with `esp/` (a tree) and `root.img`, plus an `installer_data.json` entry:

```json
{
  "os_list": [{
    "name": "BxOS",
    "default_os_name": "BxOS",
    "boot_object": "m1n1.bin",
    "next_object": "m1n1/boot.bin",
    "package": "bxos-mac-VERSION.zip",
    "icon": "bxos.icns",
    "supported_fw": ["13.5", "..."],
    "partitions": [
      { "name": "EFI", "type": "EFI", "format": "fat", "size": "4294967296B", "volume_id": "0x...", "copy_firmware": true, "copy_installer_data": true, "source": "esp" },
      { "name": "Root", "type": "Linux", "size": "21474836480B", "expand": true, "image": "root.img" }
    ]
  }]
}
```

- **Image record** next to the zip, as the Try image has: `IMAGE` (sha256 of each member), `PACKAGES` (name, version, repository), `BUILD` (commit, date, channel). The same identity goes into `/usr/share/bxos/image.json` in the image.
- **Checks before release (the build fails on any):** no secrets or lab keys; no `get-task-allow`-style debug leftovers; the kernel and m1n1 in the image match their packages; first boot rehearsed with no network.

Spike (MAC-1), 2026-12-31: package names and versions proven from the repositories; U-Boot then Limine then Linux proven in QEMU (`virt`, U-Boot for qemu_arm64, Limine 12.12, boots in 8 s). Still to prove on a real M1/M2: Limine on Asahi's U-Boot with the Apple device tree and `linux-asahi`; the root image size; `supported_fw` values.

## 5. Releases and the signed catalog

- **Where:** the BxOS bucket, `https://downloads.ortussolutions.com/ortussolutions/bxos/mac/` (the host the ISO and Try images already use):

| Path | Holds | Written by |
|---|---|---|
| `VERSION/` | `bxos-mac-VERSION.zip`, `installer_data.json`, `IMAGE`, `PACKAGES`, `BUILD` | bx-os CI, once per image |
| `engine/installer-vX.Y.Z.tar.gz` | Asahi's engine, copied from `cdn.asahilinux.org` after its sha256 matched the lock file | bx-os CI |
| `stable/` and `snapshot/` | `catalog.json` and `catalog.json.sig` | bx-os CI, signed |
| `latest.json` | the newest image per channel, for people and tools | bx-os CI |
| `installer/` | `X.Y.Z-snapshot/` and `X.Y.Z/` folders of the terminal installer, and `latest.json` (section 6.1) | installer-mac release |
| `bootstrap.sh` and `install.bxs` | the terminal installer `bxos.ai/mac` runs: copies of the newest stable release (section 6.1) | installer-mac release from `main` |

- **Channels:** `stable` (a release from `main`, the default) and `snapshot` (from `development`), the same names as the rest of BxOS.
- **Signature:** Ed25519, with the BxOS release key: the private key is the GitHub secret `BXOS_SIGNING_KEY`, the public key is bx-os `src/resources/keys/release.pub`, the one `install.sh` and `bxos update` already check. `install.bxs` and the app carry the public key. A catalog without a valid signature is refused; there is no unsigned mode.
- **Catalog:**

```json
{
  "v": 1, "channel": "stable", "sequence": 42, "published": "2027-01-15T10:00:00Z",
  "engine": { "version": "0.9.2", "url": ".../bxos/mac/engine/installer-v0.9.2.tar.gz", "sha256": "...", "bytes": 0 },
  "image": { "version": "1.1.0", "installer_data": ".../bxos/mac/1.1.0/installer_data.json", "package": ".../bxos/mac/1.1.0/bxos-mac-1.1.0.zip", "sha256": "...", "bytes": 0 },
  "models": [ { "board": "j293ap", "name": "MacBook Pro (13-inch, M1, 2020)", "chip": "t8103", "support": "full" } ],
  "minimum_app": "1.0.0"
}
```

- `sequence` only goes up per channel (CI reads the published catalog and adds 1). `install.bxs` and the app keep the highest one seen per channel in `~/Library/Application Support/BxOS Installer/sequence.json` and refuse an older catalog (no rollback attacks).
- `models` comes from bx-os `try/factory/mac-models.json`, kept by hand from Asahi's device list.
- The engine is pinned twice: its sha256 is written into `install.bxs` and must equal the catalog's, so a signed catalog alone cannot change the engine.
- Every download is checked by size and sha256 before use; a failed check deletes the file.

## 6. The terminal installer and `bxos-mac`

### 6.1 `curl -fsSL https://bxos.ai/mac | sh`

`https://bxos.ai/mac` is a three-line script on the website that downloads `bxos/mac/bootstrap.sh` from S3 and runs it with the arguments given, so a fix to `bootstrap.sh` needs no website release.

```
curl -fsSL https://bxos.ai/mac | sh -s -- [--channel=stable|snapshot] [--dry-run]
```

Exits as section 6.2: 0 done, 2 bad input, 4 a refused precondition (named), 6 a step failed (named). `--answers=FILE` comes with MAC-4 (section 6.3); until then it is refused (2) with a message that says so.

The installer is two files, released together by this repo. `bootstrap.sh` is the only shell: it gets MatchBox and hands over. `install.bxs` is BoxLang and does the install (see `AGENTS.md`).

| Path in this repo | What |
|---|---|
| `installer/bootstrap.sh` | POSIX sh, stock macOS, no Homebrew, about 25 lines |
| `installer/install.bxs` | the install, run by MatchBox; carries the engine pin and the BxOS release public key |
| `installer/VERSION` | the installer's version, `X.Y.Z` |
| `tests/*.bxs` | the tests, run with `matchbox tests/NAME.bxs` |
| `.github/workflows/ci.yml` | the tests on Ubuntu and on a macOS arm64 runner |
| `.github/workflows/release.yml` | the release to S3 (below) |

`bootstrap.sh`:
1. Refuses (4): not macOS, not arm64.
2. Gets MatchBox into `~/Library/Caches/BxOS Installer/matchbox/` and checks it:
   - **Now:** the MatchBox snapshot. It downloads `https://downloads.ortussolutions.com/ortussolutions/matchbox/snapshot/version.json` and `matchbox-macos-arm64` next to it, and checks the file's sha256 (`/usr/bin/shasum -a 256`) against the one `version.json` lists for it. The snapshot changes on every MatchBox push, so nothing can be pinned yet.
   - **After a MatchBox release that has the signature functions and BoxLang's `http()` (HTTP-1):** the release's own folder (`.../matchbox/VERSION/matchbox-macos-arm64`, which never changes), with its sha256 pinned in `bootstrap.sh`. Moving to a newer MatchBox is an installer-mac release.
3. Downloads `install.bxs` from the folder written into `bootstrap.sh` at release (below) and checks its sha256 against the value written next to it.
4. Runs `matchbox install.bxs` with the same arguments and exits with its exit code.

`install.bxs`:
1. Refuses (4): not macOS on arm64, a macOS older than Asahi's engine accepts, booted from an external disk.
2. Downloads the engine and checks its size and sha256 (`hash()`) against the values pinned in `install.bxs`.
3. Downloads `CHANNEL/catalog.json` and its `.sig` and checks, in order: the signature (`signatureVerify()` with the public key it carries); the sequence (section 5: an older catalog is refused, and the highest one seen is saved only after every check passed); that the catalog names the same engine as the pin; that this Mac's board is in `models` (the board read the way Asahi's engine reads it, checked against its `src/main.py` in M2-5).
4. `--dry-run` stops here, prints the plan (Mac, macOS, channel, image version and size, engine version) and exits 0.
5. Downloads the whole zip into `~/Library/Caches/BxOS Installer/` and checks its size and sha256. A zip already there with the right size and sha256 is used as it is. A failed download starts again from zero, up to 3 times; resuming a stopped download waits for a resume option in `http()` in BoxLang and MatchBox (a ticket). The engine is never given a URL: it streams the zip with no checksum.
6. Writes `installer_data.json` with `package` set to the file name, puts the zip in `os/` next to it, and runs the engine (`sudo ./install.sh`, with `systemExecute( inheritIO = true )` so it stays interactive) from that folder with `REPO_BASE` set to it (the engine opens `REPO_BASE/os/PACKAGE` from disk; checked in `src/osinstall.py`). Asahi's statistics report stays off (no `REPORT`).
7. Prints the Recovery steps.

Writing `bxos/answers.json` to the new ESP after the engine (found by its FAT serial, proven in the spike below) is MAC-4.

Downloads use MatchBox's `http()` with the same calls as BoxLang's (HTTP-1 in MatchBox), so `install.bxs` waits for that change to reach the MatchBox snapshot.

**Tests** need no Mac and no real network:
- A local server (`matchbox --serve`) serves a stand-in engine, a zip and a catalog signed with a throwaway key made by `generateKeyPair()` in the test.
- Stand-in `uname`, `sw_vers`, `diskutil` and `sudo` go first on `PATH`; the stand-in engine records how it was run.
- `install.bxs` reads these settings from the environment, so a test points it at the stand-ins: `BXOS_MAC_BASE_URL`, `BXOS_MAC_PUBLIC_KEY_FILE`, `BXOS_MAC_ENGINE_LOCK_FILE`, `BXOS_MAC_CACHE_DIRECTORY`, `BXOS_MAC_STATE_DIRECTORY`. Someone who can set a person's environment already runs code as that person, so these add no new way in.
- The macOS runner also proves: the downloaded MatchBox runs without a Gatekeeper prompt (a file `curl` writes has no quarantine flag, but Apple Silicon needs at least an ad hoc signature); `systemExecute( inheritIO = true )` keeps the engine's prompts working under `sudo`; `--dry-run` against the real snapshot catalog, once bx-os has published one.

**Releases**, the same flow as the rest of BxOS:

| From | S3, under `bxos/mac/` | GitHub |
|---|---|---|
| `development` | `installer/X.Y.Z-snapshot/` (`bootstrap.sh`, `install.bxs`), replaced by the next snapshot; the `snapshot` entry of `installer/latest.json` | the rolling release `snapshot` |
| `main` | `installer/X.Y.Z/`, never touched again; the `stable` entry of `installer/latest.json`; then copies at `bootstrap.sh` and `install.bxs`, which `bxos.ai/mac` runs | tag `vX.Y.Z` and a release; `development` moves to the next minor |

Each `bootstrap.sh` gets `install.bxs` from its own folder (the top-level copy from the top level): the release writes that folder's URL and `install.bxs`'s sha256 into it. A snapshot is tried with `curl -fsSL .../bxos/mac/installer/X.Y.Z-snapshot/bootstrap.sh | sh -s -- --channel=snapshot --dry-run`.

Spike (M2-1), 2026-12-31, on a GitHub macOS 15.8 arm64 runner with stock tools only (`spike/probe.sh`):
- **Signature:** macOS ships LibreSSL 3.3.6 as `/usr/bin/openssl`; it cannot load an Ed25519 public key, so it cannot check the catalog. The spike then checked it with the engine's own Python and its bundled OpenSSL 3 `libcrypto` (through `ctypes`): proven to accept the signed catalog and refuse a changed one. That workaround is replaced: `install.bxs` uses `signatureVerify()`, added to BoxLang (BL-2883) and MatchBox (BL-2884) for this, so no Python or OpenSSL is needed.
- **Downloads:** `curl -C -` resumes the engine download and the sha256 matches the pin.
- **JSON:** stock macOS has no `jq`; `plutil -extract` reads `installer_data.json`. `install.bxs` reads JSON with `deserializeJSON()`.
- **The ESP:** `diskutil info` does not show a FAT serial. The answers step (MAC-4) reads it from each FAT partition's boot sector (offset 67, 4 bytes, little endian), proven. macOS derives a FAT volume's `VolumeUUID` from its serial (the same serial on two disks gave the same UUID), so the serial is also a stable handle after mounting. The ESP mounts and takes `bxos/answers.json`.

### 6.2 `bxos-mac` (ships inside the app, also for scripts and MDM)

| Command | What it does | Exits |
|---|---|---|
| `bxos-mac check [--json]` | The Mac, macOS version, disk, power, FileVault, support level, refusals | 0, 4 |
| `bxos-mac plan [--size=GB] [--answers=FILE] [--json]` | The plan: partitions after, sizes, what is downloaded. Changes nothing | 0, 2, 4 |
| `bxos-mac download [--channel=NAME] [--json]` | Fetches and verifies the catalog, engine and image into the cache | 0, 4, 6 |
| `bxos-mac install --size=GB [--answers=FILE] --yes [--json]` | Runs the plan. Needs root (the app's helper, or sudo) | 0, 2, 4, 6 |
| `bxos-mac status [--json]` | Installed BxOS volumes found on this Mac, the step a half-done install stopped at | 0 |
| `bxos-mac remove --volume=NAME --confirm="remove bxos" --yes [--json]` | Removes a BxOS install and gives the space back to macOS (section 8) | 0, 2, 4, 6 |
| `bxos-mac log [--json]` | The last install's log | 0 |

Exits are BxOS's (section 3 of COMMAND-CONTRACT): 0 done, 2 bad input or no `--yes` (the plan is printed), 4 a refused precondition (named), 6 a step failed (named, with what was already changed). `--json` gives `{ ok, data, error }` as every bxos command.

Install steps, each written to a journal before and after (section 8): `check, download, verify, shrink, stub, partition, image, answers, recovery-handoff`.

### 6.3 The answers file for a Mac (v1)

The ISO installer's answers, minus what macOS decides (disk, partitions), plus the policy pieces. No secrets: the ESP is not encrypted.

```json
{
  "v": 1,
  "account": { "full_name": "Sam Demo", "username": "sam" },
  "locale": { "language": "en_US.UTF-8", "keyboard": "us", "timezone": "America/Chicago" },
  "hostname": "bxos-mac",
  "encryption": { "enabled": true, "recovery_key": true },
  "extras": { "security_profile": "office", "local_ai": null },
  "policy_url": "https://it.example.com/bxos/policy.json",
  "channel": "stable"
}
```

- Passwords are never in it: the person sets them at first boot (they are at the Mac anyway for Recovery).
- `policy_url` is fetched at first boot over https; automatic escrow settings come later (section 7).
- `encryption.enabled` defaults to true.

## 7. First boot on the Mac (bx-os)

`bxos first-boot` gains a Mac path when `/boot/bxos/answers.json` exists or the platform is `apple-silicon`:

1. Grow the root btrfs to the partition, leaving the last 32 MiB free for the LUKS2 header.
2. The first-boot screen asks only what the answers left out, then the account password and the disk passphrase (twice).
3. **Encrypt in place.** `bxos security disk encrypt --yes` becomes real here, in two steps:
   - At the next boot, the initramfs runs `cryptsetup reencrypt --encrypt --type luks2 --reduce-device-size 32M --init-only` (seconds), then opens the root and boots on it. Before that reboot, bxos adds `sd-encrypt` to the initramfs and the `rd.luks` line to `limine.conf`.
   - A systemd service runs `cryptsetup reencrypt --resume-only` while the person works. It is safe to run again: after a crash or power cut it picks up where it stopped.
   - The passphrase is in a root-only (0600) tmpfs file, removed when encryption starts. A journal records only the phase, never a key.
4. **Recovery key.** `systemd-cryptenroll --recovery-key`; bxos reads the key from its output and shows it as text and our own QR code (the same code as `installer recovery-key --qr`, moved to `security disk recovery-key [--qr=FILE]`). The screen will not go on until the person ticks "I saved it".
5. **Escrow (later, not v1).** v1 only shows the key and its QR code; the screen does not go on until the person confirms they stored it. Planned shape: policy key `escrow: { url, required }`, bxos POSTs `{ hostname, machine_id, luks_uuid, recovery_key, enrolled_at }` over https to `url` with the company code from the policy. With `required: true`, a failed escrow keeps the screen on "try again". The key is never logged.
6. **Policy and compliance.** `security policy apply URL --yes` from `policy_url`, then `security compliance report`, saved to `/var/lib/bxos/compliance/first-boot.json`. Setup then runs as on every BxOS.

Spike (MAC-1), 2026-12-31, in a QEMU aarch64 VM (cryptsetup 2.8.9, systemd 263, 4 GiB btrfs, 4971 files): offline encryption finished with all data intact; killed mid-way, `--resume-only` finished it with all data intact; `--init-only` then online `--resume-only` worked while files were written; the recovery key unlocks. Still to prove on a real M1/M2: time on the internal disk, resume after a real power cut, the init-only step from the initramfs.

## 8. Safety, journal, removal (borrowed approaches, our code)

- **Plan digest.** The plan is bound to a digest of the disk layout; `install` re-reads the disk and refuses (4) if it changed.
- **Journal.** `/var/db/bxos-mac/journal.jsonl`, root-only: one line before and after each step. A half-done step is never retried by itself: `status` names it and `install` refuses until the person runs `remove` or a future `repair`.
- **Logs.** `~/Library/Logs/BxOS Installer/`, no secrets, a "Copy details" button. No telemetry.
- **Removal.** Only volumes `status` recognises as BxOS (our marker file on the ESP plus the journal). Order: the stub container first, then the ESP and root by GUID, then the space back to macOS. The person types `remove bxos`.

## 9. Macs supported

From the signed catalog only; the app has no list of its own.

| Chip | Support |
|---|---|
| M1, M1 Pro, Max, Ultra | full |
| M2, M2 Pro, Max, Ultra | full |
| M3 and newer | refused until Asahi supports them; the Try app is offered instead |

Asahi's own device list decides "full". To check before release: Asahi's current status for each board.

## 10. Decisions and open questions

Decided with the owner (2026-12-31):

- **Base:** Asahi's packages and Asahi's installer, pinned (option A). No kernel of our own.
- **MDM:** yes for v1. A signed `.pkg` puts the app and `answers.json` on the Mac; a person still does the Recovery step.
- **Signing:** Ortus has an Apple Developer ID. Build signing and notarization as steps that run only when the secrets are set (hooks); the keys are added later.
- **App:** Tauri, sharing code with the Try app, plus a small root helper.
- **License:** Apache 2.0.
- **Next:** the MAC-1 spike first.

- **Channels and key (MAC-2):** `stable` and `snapshot` as the rest of BxOS; the catalog is signed with the BxOS release key; `bxos.ai/mac` runs `bootstrap.sh` from S3.
- **Terminal installer (M2-5), 2027-01-01:** a failed image download starts again from zero (up to 3 times) until `http()` can resume; MatchBox's `http()` first gets BoxLang's calls (HTTP-1), all of them, and the old struct form goes; `--answers` moves to MAC-4; installer releases follow the rest of BxOS (`X.Y.Z-snapshot` from `development`, `X.Y.Z` from `main`).
- **Escrow:** v1 has no automatic sending. The recovery key is shown as text and a QR code, and the person stores it (company password manager or IT). Automatic escrow comes later, with a company code in the team policy file sent with the key.

Nothing is open.

## 11. Tasks

| Id | Task | Repo |
|---|---|---|
| MAC-0 | This contract, reviewed | installer-mac |
| MAC-1 | Spike (done), then factory `EDITION=mac`: a full install, Limine under U-Boot, layout, the package for Asahi's engine, image checks. Encryption is MAC-4 | bx-os |
| MAC-2 | `bootstrap.sh`, signed catalog, S3 publish: | |
| M2-1 | Spike on a macOS arm64 runner: Ed25519 with macOS `openssl`, resumed downloads, ESP by FAT serial | installer-mac |
| M2-2 | This contract, sections 5 and 6.1 | installer-mac |
| M2-3 | `try/factory/mac-catalog.bxs` (builds and signs the catalog with `signatureCreate()`) and `mac-models.json`, with tests | bx-os |
| M2-4 | Publish job: image, engine copy, signed catalog to S3 | bx-os CI |
| HTTP-1 | `http()` with BoxLang's calls, all of them; the old struct form goes | matchbox |
| M2-5 | `bootstrap.sh` and `install.bxs` (after HTTP-1), `.bxs` tests with stand-in commands and a local server, CI on Ubuntu and macOS, releases to S3 | installer-mac |
| M2-6 | `bxos.ai/mac` and a docs page | bx-os |
| M2-7 | First real install on an M1 or M2 | both |
| MAC-3 | `bxos-mac` and the app: check, plan, download, install, Recovery screens | installer-mac |
| MAC-4 | Mac first boot, recovery key QR, policy and compliance (escrow later) | bx-os |
| MAC-5 | Removal, `.pkg` for MDM, signing, CI, a real M1/M2 test record | both |
