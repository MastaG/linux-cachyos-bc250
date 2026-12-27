#!/bin/bash
# make-prefix.sh PROTON_FILES_DIR TARGET : a small Wine folder (about 45 MB) from Proton's own template
set -e; S=$1/share/default_pfx; [ -d "$S" ] && [ ! -e "$2" ] || { echo "usage: make-prefix.sh PROTON_FILES_DIR NEW_FOLDER"; exit 1; }
cp -a "$S" "$2"
python3 - "$S" "$2" <<'P'
import os,sys
s,d=sys.argv[1:]
for r,ds,fs in os.walk(d):
    for f in fs+ds:
        p=os.path.join(r,f)
        if os.path.islink(p) and not os.readlink(p).startswith('/') and '/dosdevices' not in r:
            q=os.path.normpath(os.path.join(s,os.path.relpath(r,d),os.readlink(p))); os.unlink(p); os.symlink(q,p)
P
ln -sfn ../drive_c "$2/dosdevices/c:"; ln -sfn / "$2/dosdevices/z:"
