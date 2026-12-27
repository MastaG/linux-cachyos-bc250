# Getting the two encoder files

You need two files from Dolby Access, the free app from Dolby. They are not included here and they are not covered by this project's license. Get your own copies in one of two ways:

- `DolbyMatEnc.dll`
- `DolbyMatEngine.dll`

Both must be the 64-bit (x64) versions.

## Way 1 (recommended): from the app's package

No Windows PC needed: this works directly on the BC-250.

Run:

    bc250-atmos setup

It opens the download page and waits. The page doesn't allow scripts, so this part is yours:

1. Paste this address into the page and click the check mark: https://apps.microsoft.com/detail/9n0866fs04w8
2. Scroll to the bottom of the list. In the **File** column on the left, click the last Dolby Access link:
   `DolbyLaboratories.DolbyAccess_3.27.14800.0_neutral_~_rz1tebttyb220.msixbundle`
   - Not the `.BlockMap` file right above it. It has almost the same name.
   - Not the ads. "Click Here to Continue" is an ad.
3. Firefox blocks the download at first and shows **File not downloaded: Potential security risk.** in the download list (the arrow at the top right). Click that message, then **Allow download**. The blue button, **Remove file**, is the wrong one.

When the download is finished, the script takes out both files, checks them and puts them in `~/.local/share/bc250-atmos`. You can delete the package then.

**Why the warning?** Microsoft's server offers these files over plain `http`, so Firefox can't rule out that the file was changed on the way. The script compares both files with known checksums and installs nothing if they don't match.

**The download still doesn't start?** Right-click the file, copy the link and paste it into the script's window; the script then downloads it from Microsoft. The links expire after a while; search again on the page then.

The page (https://store.rg-adguard.net/) is not run by Microsoft. It lists Microsoft's download links for Store apps. If version 3.27.14800.0 is gone, a newer one with `neutral` and `.msixbundle` in its name may work, but the script only accepts the versions listed below.

**Without the helper:** download the file the same way, then run `/usr/lib/bc250-atmos/extract-dolby-dlls.sh`. It takes the package from `~/Downloads` and puts the files in the folder `dolby-mat-dlls`. Then run `bc250-atmos setup dolby-mat-dlls`.

## Way 2: from Dolby Access on your own Windows PC

You need a PC with 64-bit Windows (x64). Install Dolby Access from the Store and start it once. The files are then in

    C:\Program Files\WindowsApps\DolbyLaboratories.DolbyAccess_<version>_x64__rz1tebttyb220\DLLs\x64\

Windows protects `WindowsApps` (it belongs to TrustedInstaller), so you can't just open it in Explorer. **Don't change its owner or its permissions:** that can break your Store apps. Copy the files with PowerShell instead:

```powershell
$p = Get-AppxPackage -Name 'DolbyLaboratories.DolbyAccess'
$to = "$env:USERPROFILE\Desktop\dolby-files"
New-Item -ItemType Directory -Force $to | Out-Null
Copy-Item "$($p.InstallLocation)\DLLs\x64\DolbyMatEn*.dll" $to
Get-FileHash "$to\*.dll"
```

A normal PowerShell window is enough; this was tested with Dolby Access 3.27.14810.0. If it says access is denied on your PC, use way 1.

Then copy the folder `dolby-files` to the BC-250 and run there:

    bc250-atmos setup path/to/dolby-files

## Versions known to work

| Dolby Access | File | SHA-256 |
|---|---|---|
| both | DolbyMatEnc.dll | `963697fb61ee302699b294b1b6cb59ab42e5eae3a555f6674ed54fc3a3cfacea` |
| 3.27.14800.0 | DolbyMatEngine.dll (3.1.7) | `09dd48b672360b009995808c0f8994d61fb029ef66f57e1f934d2befcdd7e2e8` |
| 3.27.14810.0 | DolbyMatEngine.dll (3.1.8) | `342cbc58a19afa2b5b58cef408ef91dcc06c68829520286acabb7178eda7f569` |

Other versions are not tested. The script does not install them.

Dolby, Dolby Atmos and Dolby Access are trademarks of Dolby Laboratories. This project is unofficial and not connected with Dolby or Microsoft.
