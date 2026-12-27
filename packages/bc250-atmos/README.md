# bc250-atmos

Height sound for every program on the BC-250: games, players and emulators get a 7.1.4 output, and your receiver plays the ceiling channels on your height speakers.

| Mode | Your receiver | You need |
|---|---|---|
| `atmos` | takes Dolby MAT (most Atmos receivers with eARC or HDMI 2.0 and later) | two files from your own copy of Dolby Access |
| `neuralx` | has DTS Neural:X | nothing |

The idea of the Atmos mode is the one of ndiswrapper, which once ran Windows Wi-Fi drivers on Linux: a small Linux program around Windows files that you bring yourself. Here the files run as a normal, sandboxed program, not in the kernel.

Early version. It was built and tested on one setup: BC-250, UGREEN CH7218 adapter, Denon AVR-S760H (5.1.2).

## Use

Run these as your normal user:

```
bc250-atmos status             # what your receiver can do
bc250-atmos on neuralx         # DTS Neural:X; choose Neural:X on the receiver
bc250-atmos setup              # Atmos, once: get and check your encoder files
bc250-atmos on                 # Dolby Atmos
bc250-atmos off                # back to the normal output
```

It stays on after a restart until you turn it off. Programs see an output called **Atmos 7.1.4**.

## Good to know

- **Games must send height sound themselves.** Many Windows games do when they see 12 channels. The others play in 5.1 or 7.1 as before.
- **The receiver always shows Dolby Atmos** in `atmos` mode, even for stereo, because everything goes out in one Atmos stream.
- **The sound comes about 0.15 s later.** Players that ask for the delay keep picture and sound together. For rhythm games, turn it off.
- **Kodi, Plex and others can't pass Dolby or DTS through** while `atmos` is on, because it keeps the HDMI output to itself. Turn it off for films with their own Atmos sound.
- **Receiver off?** The output goes away after two seconds and comes back with the receiver.
- Atmos sound is sent as 12 fixed channels, not as moving objects.

## How it works

`spatial-sink` is a PipeWire output with 12 channels. It hands blocks of 10 ms to the encoder and writes the result to HDMI bit for bit. HDMI sets the pace and PipeWire's resampler follows it. The encoder files are Windows files, so they run in the Proton that is already installed, without network, without access to your files and in a folder of their own (`~/.local/share/bc250-atmos`, about 50 MB).

`neuralx` mixes the ceiling channels into the front and back of the same side, in the way Neural:X looks for, and uses the normal 7.1 output.

## Uninstall

```
bc250-atmos off
sudo pacman -R bc250-atmos
rm -r ~/.local/share/bc250-atmos ~/.local/state/bc250-atmos
```

## License and trademarks

The code here is MIT. The encoder files are not part of it: they belong to Dolby, are not included, and are not covered by this license.

This is an unofficial hobby project. It is not made, approved or supported by Dolby, DTS/Xperi, Microsoft, Sony or any other company named here. Dolby, Dolby Atmos and Dolby Access are trademarks of Dolby Laboratories; DTS and Neural:X are trademarks of DTS, Inc. All other names belong to their owners.
