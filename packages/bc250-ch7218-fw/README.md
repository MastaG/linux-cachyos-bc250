# bc250-ch7218-fw

Firmware images and a manual flash command for the **UGREEN DisplayPort to HDMI 2.1
adapter** (DP134 / 85564, DP135 / 85996), which is built on a Chrontel **CH7218A**.

Nothing in this package runs by itself. No service, no hook, no timer. You flash
the adapter by typing a command, and only an adapter on firmware `07.00.xx`
(`07.00.69` or an older build of that line) is accepted.

## Why

With stock firmware the adapter stops resending the HDMI scrambling setup a few
minutes after the picture starts. After that, anything that resets the TV or
receiver's HDMI state without dropping the link for long (an AV receiver input
switch, a TV standby and wake) leaves a black picture, while the DisplayPort side
still reports a healthy link. The source never learns, so nothing retrains. A
second watchdog, for the HDMI 2.1 link (FRL), has the same one-shot design.

The `tmds` image keeps the first watchdog running. On the author's board a
stock-firmware adapter went black after about six minutes; with `tmds` flashed it
survived a seven minute idle and a receiver input switch, and the author has not
had a no-signal since.

## The seven images

| name | file | what it is |
| --- | --- | --- |
| `original` | `CH7218A-IMG.G000.07.00.54.IMG` | UGREEN's 07.00.54, byte for byte as UGREEN published it. **Last version with VRR support.** |
| `tmds` | `...07.00.54.nowatchdog-tmds.IMG` | the original with the TMDS watchdog's countdown removed (one byte). Same as `tmds-69`, but on 07.00.54, so VRR works. We saw the black picture on both the TV and the AV receiver with the unmodified firmware. **In use on the author's board.** |
| `tmds-frl` | `...07.00.54.nowatchdog-tmds+frl.IMG` | `tmds` plus the same change to the FRL monitor (a second byte). Untested. |
| `ugreen-69` | `CH7218A-IMG.G000.07.00.69.IMG` | UGREEN's latest firmware (07.00.69), byte for byte, sent to the author after he reported the problem to them. **Latest firmware, without VRR support.** See below. |
| `tmds-69` | `...07.00.69.nowatchdog-tmds.IMG` | Latest firmware (07.00.69) with the watchdog timer fix, for people who get a black screen after the input has not been active for a while (TV or AV receiver off, or another input active). We saw this with this version on both the TV and our Denon receiver. No VRR support. |
| `humdrum-3` | `...07.00.03.humdrum725.IMG` | [humdrum725's release 3](https://github.com/humdrum725/bc250-ugreen-ch7218-firmware/releases/tag/v07.00.03): 07.00.54 with 19 patches for DSC, VRR, FRL and AV receivers. Reports itself as 07.00.03. Blocks Dolby Vision. **We have not flashed it yet**; its author has tested it on hardware. See below. |
| `humdrum-4` | `...07.00.04.humdrum725.IMG` | [humdrum725's release 4](https://github.com/humdrum725/bc250-ugreen-ch7218-firmware/releases/tag/v07.00.04): release 3, but Dolby Vision gets through, and with fixes for getting stuck at 1080p behind a receiver and for short black flashes at 4K120. Reports itself as 07.00.04. **We have not flashed it yet**; its author has tested it on hardware. See below. |

Exactly what differs from `original` (file offsets; the image is
`[length u16 LE][code][16-bit sum of the code, LE]`):

| offset | original | `tmds` | `tmds-frl` | meaning |
| --- | --- | --- | --- | --- |
| `0x1A4E` | `0x14` | `0x00` | `0x00` | `DEC A` becomes `NOP` in the TMDS watchdog |
| `0x27C0` | `0x14` | `0x14` | `0x00` | `DEC A` becomes `NOP` in the FRL monitor |
| `0x6DF2` | `EA` | `D6` | `C2` | low byte of the stored checksum |

Nothing else differs. The repository's tests rebuild these fixed images from their stock images
and compare them byte for byte.

### About `ugreen-69` and `tmds-69`

UGREEN sent 07.00.69 in reply to the author's technical report and did not say what
changed. It is a rebuild of the same code, not a patch of 07.00.54: most functions are
identical but sit at different addresses, so the offsets above do not apply to it.
The author compared the two images function by function (237 of 299 identical after
ignoring addresses). What the comparison showed:

- **The watchdog code looks the same.** The main loop calls the TMDS watchdog under the same
  condition, the watchdog has the same 40-round budget (`0x28`) and the same one-shot
  `DEC A`, and an HDMI hot-plug-high while the output is already up still only
  increments a counter: no EDID re-read, no scrambling rewrite, no retrain.
- **What changed:** the FRL monitor lost its exemption for one sink (quirk id 2) and got a
  new flag (`0x5078`) that, when set, skips a short register pulse (bit 6 of `0x2594`) on its retrain path, and the stream-loss
  paths now clear the FRL counter (and the new flag). The sink quirk table grew from 13 to
  19 entries, and the DSC/mode logic that uses it was reworked.
- **Hardware, 2026-10-10 (one board: adapter, then a Denon receiver, then an LG TV).**
  Each run started with a link retrain and a picture, with the kernel log checked for
  hot-plug events afterwards. Stock 07.00.54 goes black after about six minutes.
  - *Input switch after well over eight minutes, receiver input switched away and back:*
    **picture came back by itself**, no hot-plug in the log.
  - *The same after about 36 minutes:* **picture came back by itself**, no hot-plug.
  - *TV standby and wake (a few minutes off):* picture came back, but the log shows the
    adapter dropped the DisplayPort link and the board retrained on reconnect. That is
    the normal hot-plug path and works on 54 as well, so it says little about 69.
  - *Receiver and TV switched off for 10 minutes, then on again about 30 minutes later,
    with the receiver left on a different input than the board's:* **failed.** The link
    dropped and was re-formed while the board's input was not the one being watched.
    Switching to the board's input afterwards gave no picture, about 55 seconds after
    the link was re-formed, so this is not the six-minute watchdog. Switching inputs back
    and forth did not help; only a full DisplayPort retrain brought the picture back.
  - *The same failure, in an earlier trial:* the adapter was power-cycled while the
    board's input was not selected, and stayed that way for 30 minutes.
  - **Pattern:** `ugreen-69` passed when the link was formed while the board's input was
    the active one, and failed when it was formed while another input was active. It has
    not been checked whether 54, `tmds` or `original` fail the same way, so this may not
    be specific to 69.
- **`tmds-69`, same setup, adapter power-cycled before testing (2026-10-11):** all four
  passed, and the picture came back every time when switching to the board's input:
  - adapter plugged in while the TV was off, picture back after switching the TV on;
  - over 30 minutes of Netflix (the receiver switched to ARC);
  - over 30 minutes on another HDMI input (a satellite receiver);
  - TV and receiver both off for over 30 minutes, then switched back on.

  Both images were tested under the same conditions: the adapter was unplugged and
  replugged (power-cycled) while the receiver sat on another HDMI input, so the board's
  input was not active. The receiver always keeps one input active, even in standby, where
  it passes through the last one used, so with the satellite receiver active the board's
  input is never selected. `ugreen-69` lost the picture in that situation (twice: after the
  replug, and after the 30-minute off test); `tmds-69` kept it in all four tests. That
  points at the TMDS watchdog as the cause, even though 69's watchdog code is the same as
  54's. Also tested by the author with the adapter straight into the TV and the TV off
  overnight: both `tmds` (54) and `tmds-69` kept the picture. Not yet done: repeats of the
  receiver sequence on the 54 images.

One setup is not a verdict. On the author's setup `ugreen-69` survives idle input switches but not a link that was re-formed behind the receiver while another input was active; connected straight to the TV it passed the tests of up to 30 minutes, but then lost the picture after the TV had been off for a long time (2026-10-13): the link re-formed when the TV came on, on another input, and switching to the board's input gave no picture until a retrain.

**VRR:** 07.00.69 (`ugreen-69`, `tmds-69`) no longer reports Adaptive-Sync to the DisplayPort source (DPCD `0x2214` is `0x00`, `0x007` bit 6 is clear), so Linux offers no VRR range. On 07.00.54 the same adapter, TV and kernel give 40 to 120 Hz. Flash `original` (or `tmds`) if you need VRR, or keep 69 and boot the kernel with `amdgpu.bc250_ch7218_vrr=1`, which makes the driver assume the adapter supports Adaptive-Sync (VRR then works on `ugreen-69` straight into an LG OLED G5; one setup).

**Which one?** If you need VRR, use `original`. If you also get link or picture loss after equipment has been turned off, or while the adapter's input was inactive for a while, use `tmds`. If you want the latest firmware and have no use for VRR, use `ugreen-69`, or `tmds-69` if you get that picture loss.

`tmds-69` applies the same one-byte change as `tmds` to 07.00.69: `DEC A` becomes `NOP` in
the TMDS watchdog, so it keeps rewriting the scrambling setup instead of giving up. The
changes against `ugreen-69` are exactly:

| offset | `ugreen-69` | `tmds-69` | meaning |
| --- | --- | --- | --- |
| `0x1872` | `0x14` | `0x00` | `DEC A` becomes `NOP` in the TMDS watchdog |
| `0x6E66` | `E1` | `CD` | low byte of the stored checksum |

It passed all four tests above on the author's board. Another user runs `tmds-69` together with
`amdgpu.bc250_ch7218_vrr=1` and has had no problems so far (details not recorded). Going back from 69 to any 54 image is allowed by
the tool. `tmds` (on 07.00.54) remains the image with the longest track record.

The `tmds-frl` image is untested. The author left the FRL monitor alone at first
because a watchdog that never gives up could, in principle, keep retraining a link
to a sink that has gone to sleep. Treat it as an experiment, and go back to
`tmds` or `original` if the picture misbehaves.

### About `humdrum-3` and `humdrum-4`

[humdrum725](https://github.com/humdrum725/bc250-ugreen-ch7218-firmware) publishes a set of patches for
07.00.54 (licence MIT-0) and agreed to built images being shipped here. These are releases 3 and 4, unchanged.
Both contain the watchdog fix of `tmds`, and among other things:

- the DSC capability and PPS fixes, for DSC modes such as 4K120 (see the known problem below);
- VRR and FreeSync fixes, including VRR on displays with a maximum of 60 Hz;
- FRL training that starts again by itself after an AV receiver has switched back to this input, and a
  fix for a clock that stays stopped after a mode change behind a receiver;
- link counters and logs that the tools in the author's repository can read.

`humdrum-4` changes this from release 3:

- Dolby Vision and HDR10+ packets reach the TV. Releases 1 to 3 block Dolby Vision, and probably HDR10+ too. Dolby
  Vision also needs `amdgpu.dv_pcon=1` and a player that sends it, see
  [docs/HDMI.md](https://github.com/MastaG/linux-cachyos-bc250/blob/main/docs/HDMI.md);
- the picture no longer stays at 1080p after the TV behind a receiver was off;
- a quick change from 4K120 with DSC to 4K60 without it no longer leaves DSC pass-through on (a black screen);
- fewer short black flashes at 4K120, because the DSC decoder is only reset when there is an error;
- a lost link is noticed within a second, and VRR starts at the lowest rate the display reports.

If release 4 gives you trouble, `humdrum-3` is still here. The author's repository describes every patch, and has the
tools to read the logs.

**Status:** both built and simulated here, not flashed by us yet. The author reports them working on real adapters,
also behind a Denon receiver. Release 4 is new (27 December 2026) and has had few testers.

**Known problem: noise blocks with DSC (4K120).** One user (LG CX, 4K120 HDR with VRR) got rectangular noise
blocks on the first boot with release 3, and they stayed until the link was re-detected
([#40](https://github.com/MastaG/linux-cachyos-bc250/issues/40)). The stock 07.00.54 firmware can have the same
error, and the author confirms that neither release fixes it. **On that TV the error came far more often with
releases 3 and 4 than with `tmds`** (warm reboots, 4K120 HDR with VRR, counted by the same user, December 2026):

| firmware | boots with the DSC error |
| --- | --- |
| `tmds` | 0 of 20 |
| `humdrum-3` | 5 of 8 |
| `humdrum-4` | 3 of 4; on the fourth the TV showed "No signal" |

That is one TV, on different days and kernels, and it is still being checked that DSC was on with `tmds` (without it this
error cannot happen). Until the cause is found: **for 4K120, start with `tmds`**, and use a
`humdrum` image when you need something only it has (Dolby Vision, the receiver fixes). If you see blocks with one, go
back to `tmds` first. If they stay, use the kernel option
`amdgpu.cs_dsc_poll_ms=10000` (off by default): it checks for the error every 10 seconds and sets the display mode
again when it stays, which makes the screen black for about two seconds. Setting the mode again removed the blocks for
a user with a Hisense TV, but it does not always hold: on the LG CX 3 of 5 repairs lasted. Only use it if you see blocks that stay or keep flashing: the error can also be set while the picture is
fine, and the repair then makes the screen black for nothing. Kernels from 7.4.0-6 on also have
`amdgpu.cs_dsc_decoder_reset=1` (off by default), which first tries a shorter reset. Kernels built before 26 December 2026 also need `amdgpu.cs_relink_force_modeset=1`.

The images are reproducible. With `sdcc`, `python` and `binutils` installed:

```
git clone https://github.com/humdrum725/bc250-ugreen-ch7218-firmware && cd bc250-ugreen-ch7218-firmware
git checkout v07.00.04     # or v07.00.03, with --release 3 and r3 below
python3 build/build.py --stock /usr/share/bc250-ch7218-fw/firmware/CH7218A-IMG.G000.07.00.54.IMG --release 4 r4
sha256sum out/r4.IMG    # 432014a4bf608aa1f7aef2238878e12509c8f8f1bfdd586db84625f00f8187cb
                        # r3: 16ca51f5a0c7c5ef71769a573f7da65c752fa811a1bd6762e5d2078926fde039
sh sim/run-all.sh out/r4.bin
```

The numbers 07.00.03 and 07.00.04 are release numbers of the patch set, not older UGREEN firmware. To go back, flash
`original` or `tmds`.

## Where the files come from

- `ch7218_fwu` is UGREEN's own Linux updater for this adapter, unmodified
  (sha256 `79a87d9d0f4def58a3792661c1055de26d8f9cf29f0537ab316d31826bc42788`).
- `original` is the image from UGREEN's firmware-update instructions, unmodified.
- `ugreen-69` is the 07.00.69 image UGREEN e-mailed (a Mediafire link) on 2026-10-10, unmodified
  (sha256 `d9164ad45fc3219501828c422c7d1d62d8442459ea8066f805d2cb526483ed6d`).
- UGREEN distributes this firmware and updater to the end users of the adapter.
  This package mirrors them, plus the fixed images, so people with the same
  adapter can install them from one place. It is not endorsed by UGREEN or
  Chrontel. If either company asks for a file to be removed, it will be.

## Using it

```
bc250-ch7218-flash list                         # the seven images and their checksums
sudo bc250-ch7218-flash status                  # find the adapter, read its firmware version
sudo bc250-ch7218-flash flash tmds              # flash one of: original | tmds | tmds-frl | ugreen-69 | tmds-69 | humdrum-3 | humdrum-4
sudo bc250-ch7218-flash flash tmds --dry-run    # do every check, write nothing
```

Options for `flash`: `--aux N` picks the adapter when more than one is found
(use the number `status` shows), and `--yes` skips the "type flash" question.

Run it **from SSH, not from the screen the adapter drives**: the picture goes
away while it writes. The write takes a few seconds. Do not cut power until it
prints `Update Success`.

The new code only runs after the adapter is power-cycled: unplug its DisplayPort
end for five seconds, or power the whole board off and on.

### What it checks before writing anything

1. The image is exactly the one the package shipped (SHA-256) and passes the
   updater's own length and checksum rule.
2. Exactly one adapter is found, by the Chrontel identity it reports over
   DisplayPort (`2B 02 F0` and the name `CH7218`), or you named it with `--aux`.
3. The adapter reports firmware `07.00.xx` with `xx` no higher than 69. An older
   build on that line is updated to the image's own version, which is what UGREEN's
   own update does. A build newer than 69, another line such as `07.08.xx`, a
   USB-C variant, or another vendor's cable that uses this chip is refused, because
   these images are built from the 07.00.54 and 07.00.69 code. Going from 69 back to
   a 54 image is allowed and the tool says it is a downgrade. The firmware version is read from the chip
   with UGREEN's updater (`-v`).
4. You type `flash`, unless you passed `--yes`.

UGREEN's updater always opens `/dev/drm_dp_aux1`. The wrapper therefore runs it in
a private mount namespace in which `/dev/drm_dp_aux1` is the adapter you chose and
no other DisplayPort AUX node exists, so it cannot reach a different one. Nothing
outside that namespace changes.

### Going back, and when something goes wrong

Flash `original` at any time to return to UGREEN's firmware. The updater reads the
flash back and compares it, so `Update Success` means the data matched. `original`,
`tmds` and `tmds-frl` report the same version number, so `status` cannot tell those
three apart; it shows the last image this tool flashed. `ugreen-69` reports 07.00.69 and `humdrum-3` / `humdrum-4` report 07.00.03 / 07.00.04.

If a write is interrupted or reports an error, do not power the adapter off.
Run the same command again. Interrupting a flash can in principle leave the
adapter unable to start, which is why the checks above are strict. Flashing is at
your own risk.

## What it does not do

It does not touch any adapter that is not a CH7218 on `07.00.xx` (69 or older), it does not run
at boot or on upgrade, and it is not part of `linux-cachyos-bc250-meta`.
